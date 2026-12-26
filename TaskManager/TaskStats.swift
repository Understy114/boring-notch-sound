import Foundation

struct TaskRow: Identifiable, Equatable {
    let id: String
    let name: String
    /// The process to take the icon from, when this row is an app.
    let appPID: Int32?
    var cpu: Double // percent of one core, like Activity Monitor
    var memory: UInt64
    var watts: Double
}

struct SystemTotals: Equatable {
    var cpu: Double // percent of the whole processor
    var memoryUsed: UInt64
    var memoryTotal: UInt64
    var watts: Double?
    /// Phones and tablets charging from this Mac, which no app accounts for.
    var devices: [String] = []
}

enum TaskColumn: String, CaseIterable { case name, cpu, memory, power }

struct TaskSort: Equatable {
    var column = TaskColumn.cpu
    var descending = true

    /// Clicking the current column flips it. A new column starts with its most useful order.
    mutating func select(_ new: TaskColumn) {
        if new == column { descending.toggle() } else { self = TaskSort(column: new, descending: new != .name) }
    }

    func apply(_ rows: [TaskRow]) -> [TaskRow] {
        rows.sorted { a, b in
            switch column {
            case .cpu where a.cpu != b.cpu: return (a.cpu > b.cpu) == descending
            case .memory where a.memory != b.memory: return (a.memory > b.memory) == descending
            case .power where a.watts != b.watts: return (a.watts > b.watts) == descending
            default:
                let order = a.name.localizedCaseInsensitiveCompare(b.name)
                if order == .orderedSame { return a.id < b.id }
                return (order == .orderedAscending) != (column == .name && descending)
            }
        }
    }
}

enum TaskStats {
    /// Merges helpers into their app and turns two readings into rates.
    static func rows(from old: StatsSnapshot, to new: StatsSnapshot, apps: [Int32: String]) -> [TaskRow] {
        let seconds = new.time - old.time
        guard seconds > 0 else { return [] }
        let before = Dictionary(old.processes.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        // Graphics power is only known for the whole chip, so each process gets its share of the time.
        let gpuTime = new.gpuSeconds - old.gpuSeconds, gpuJoules = (new.gpuJoules ?? 0) - (old.gpuJoules ?? 0)
        let gpuWatts = gpuTime > 0 && gpuJoules > 0 && old.gpuJoules != nil ? gpuJoules / seconds : 0
        var rows: [String: TaskRow] = [:]
        for process in new.processes {
            let appPID = apps[process.pid] != nil ? process.pid : (apps[process.owner] != nil ? process.owner : nil)
            let id = appPID.map { "app-\($0)" } ?? process.name
            var row = rows[id] ?? TaskRow(id: id, name: appPID.flatMap { apps[$0] } ?? process.name, appPID: appPID, cpu: 0, memory: 0, watts: 0)
            row.memory += process.memory
            // Counters that went backwards mean the ID was reused by a new process.
            if let past = before[process.pid], process.cpuSeconds >= past.cpuSeconds, process.energy >= past.energy {
                row.cpu += (process.cpuSeconds - past.cpuSeconds) / seconds * 100
                row.watts += Double(process.energy - past.energy) / 1e9 / seconds
                if gpuWatts > 0 { row.watts += gpuWatts * min(max(process.gpuSeconds - past.gpuSeconds, 0) / gpuTime, 1) }
            }
            rows[id] = row
        }
        return Array(rows.values)
    }

    static func totals(from old: StatsSnapshot, to new: StatsSnapshot) -> SystemTotals {
        var cpu = 0.0
        if old.cpuTicks.count == 4, new.cpuTicks.count == 4 {
            let used = zip(new.cpuTicks, old.cpuTicks).map { Double($0 &- $1) }
            let total = used.reduce(0, +)
            if total > 0 { cpu = (total - used[2]) / total * 100 }
        }
        return SystemTotals(cpu: cpu, memoryUsed: new.memoryUsed, memoryTotal: new.memoryTotal, watts: new.systemWatts, devices: new.devices)
    }

    static func percent(_ value: Double) -> String { value < 9.95 ? String(format: "%.1f%%", value) : "\(Int(value.rounded()))%" }

    static func memory(_ bytes: UInt64) -> String {
        let megabytes = Double(bytes) / 1_048_576
        return megabytes < 999.5 ? "\(Int(megabytes.rounded())) MB" : String(format: "%.1f GB", megabytes / 1024)
    }

    static func watts(_ value: Double) -> String { value < 9.995 ? String(format: "%.2f W", value) : String(format: "%.1f W", value) }
}
