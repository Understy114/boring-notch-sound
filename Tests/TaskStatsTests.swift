import Foundation

func taskStatsTests() {
    func process(_ pid: Int32, _ owner: Int32, _ name: String, _ cpu: Double, _ mb: UInt64, _ joules: UInt64) -> StatsSnapshot.Process {
        .init(pid: pid, owner: owner, name: name, cpuSeconds: cpu, memory: mb * 1_048_576, energy: joules * 1_000_000_000)
    }
    func snapshot(_ time: Double, _ ticks: [UInt32], _ processes: [StatsSnapshot.Process]) -> StatsSnapshot {
        .init(time: time, cpuTicks: ticks, memoryUsed: 8, memoryTotal: 16, systemWatts: nil, processes: processes)
    }
    let old = snapshot(10, [100, 0, 100, 0], [process(1, 1, "Chrome", 5, 100, 1), process(2, 1, "Helper", 1, 50, 0), process(9, 9, "reused", 50, 1, 9)])
    let new = snapshot(12, [150, 0, 250, 0], [process(1, 1, "Chrome", 6, 100, 5), process(2, 1, "Helper", 2, 60, 2), process(9, 9, "reused", 1, 1, 0), process(7, 7, "daemon", 3, 5, 3)])
    let rows = TaskStats.rows(from: old, to: new, apps: [1: "Google Chrome"])
    let chrome = rows.first { $0.name == "Google Chrome" }
    check(rows.count == 3 && chrome?.memory == 160 * 1_048_576, "helpers are added to their app")
    check(chrome?.cpu == 100 && chrome?.watts == 3, "CPU and power are rates over the interval")
    check(rows.first { $0.name == "reused" }?.cpu == 0, "a reused process ID shows no false spike")
    check(rows.first { $0.name == "daemon" }?.cpu == 0, "a new process starts at zero")
    check(TaskStats.totals(from: old, to: new).cpu == 25, "whole-Mac CPU leaves out idle time")
    check(TaskStats.totals(from: snapshot(1, [.max, 0, 0, 0], []), to: snapshot(2, [0, 0, 1, 0], [])).cpu == 50, "tick counter wrapping is handled")
    check(TaskStats.rows(from: old, to: old, apps: [:]).isEmpty, "no time passed gives no rows")

    var before = old, after = new
    before.gpuJoules = 10; after.gpuJoules = 18; before.gpuSeconds = 1; after.gpuSeconds = 2
    before.processes[1].gpuSeconds = 0.5; after.processes[1].gpuSeconds = 1
    check(TaskStats.rows(from: before, to: after, apps: [1: "Google Chrome"]).first { $0.appPID == 1 }?.watts == 5, "graphics power is shared out by time used")
    after.gpuJoules = 2
    check(TaskStats.rows(from: before, to: after, apps: [1: "Google Chrome"]).first { $0.appPID == 1 }?.watts == 3, "a restarted graphics counter is ignored")

    let list = [TaskRow(id: "a", name: "beta", appPID: nil, cpu: 5, memory: 30, watts: 1), TaskRow(id: "b", name: "Alpha", appPID: nil, cpu: 5, memory: 10, watts: 3), TaskRow(id: "c", name: "gamma", appPID: nil, cpu: 9, memory: 20, watts: 2)]
    func order(_ sort: TaskSort) -> String { sort.apply(list).map(\.id).joined() }
    var sort = TaskSort()
    check(order(sort) == "cba", "CPU sorts high to low, ties by name")
    sort.select(.cpu); check(order(sort) == "bac", "clicking again flips the order")
    sort.select(.memory); check(order(sort) == "acb", "RAM starts high to low")
    sort.select(.power); check(order(sort) == "bca", "power starts high to low")
    sort.select(.name); check(order(sort) == "bac", "name starts A to Z")
    sort.select(.name); check(order(sort) == "cab", "name flips to Z to A")
    check(TaskStats.memory(1_610_612_736) == "1.5 GB" && TaskStats.memory(52_428_800) == "50 MB", "memory units")
}
