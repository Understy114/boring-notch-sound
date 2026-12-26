import Foundation

enum AITaskState: Int {
    case waiting, working, idle

    init(_ raw: String) {
        switch raw {
        case "busy", "running", "working", "active": self = .working
        case "idle", "done", "completed": self = .idle
        default: self = raw.contains("wait") || raw.contains("input") || raw.contains("permission") ? .waiting : .idle
        }
    }
}

enum AIStats {
    struct Day: Identifiable, Equatable {
        let id: String
        let letter: String
        let name: String
        let tokens: Int
    }

    struct Project: Identifiable, Equatable {
        let id: String
        let name: String
        let tasks: [AISnapshot.Item]
        static func == (a: Self, b: Self) -> Bool { a.id == b.id && a.tasks.map(\.id) == b.tasks.map(\.id) }
    }

    /// Groups sessions by project. The one used last comes first, in the list and in its group.
    static func projects(_ tasks: [AISnapshot.Item]) -> [Project] {
        let newestFirst = tasks.sorted { $0.since == $1.since ? $0.id < $1.id : $0.since > $1.since }
        var order: [String] = [], groups: [String: [AISnapshot.Item]] = [:]
        for task in newestFirst {
            let key = task.project ?? ""
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(task)
        }
        return order.map { Project(id: $0, name: $0.isEmpty ? "No project" : $0, tasks: groups[$0]!) }
    }

    /// The last seven days, oldest first, with zeros for days without use.
    static func week(_ days: [String: Int], now: Date = Date(), calendar: Calendar = .current) -> [Day] {
        let key = DateFormatter()
        key.locale = Locale(identifier: "en_US_POSIX")
        key.calendar = calendar
        key.timeZone = calendar.timeZone
        key.dateFormat = "yyyy-MM-dd"
        return (0..<7).reversed().map { back in
            let date = calendar.date(byAdding: .day, value: -back, to: now)!
            let weekday = calendar.component(.weekday, from: date) - 1
            let id = key.string(from: date)
            return Day(id: id, letter: calendar.veryShortWeekdaySymbols[weekday],
                       name: back == 0 ? "Today" : calendar.weekdaySymbols[weekday], tokens: days[id] ?? 0)
        }
    }

    static func tokens(_ count: Int) -> String {
        switch count {
        case ..<1000: return "\(count)"
        case ..<999_500: return "\(Int((Double(count) / 1000).rounded()))K"
        default: return String(format: "%.1fM", Double(count) / 1_000_000)
        }
    }

    static func age(_ since: Date, now: Date = Date()) -> String {
        let minutes = Int(max(0, now.timeIntervalSince(since)) / 60)
        if minutes < 1 { return "now" }
        if minutes < 60 { return "\(minutes)m" }
        return minutes < 1440 ? "\(minutes / 60)h" : "\(minutes / 1440)d"
    }
}
