import Foundation

/// Raw counters read by the helper. The app works out rates by comparing two of these.
struct StatsSnapshot: Codable {
    struct Process: Codable {
        var pid: Int32
        /// The app macOS holds responsible for this process, such as Chrome for its helpers.
        var owner: Int32
        var name: String
        var cpuSeconds: Double
        var memory: UInt64
        var energy: UInt64 // nanojoules used by the processor
        var gpuSeconds = 0.0
    }

    var time: Double
    var cpuTicks: [UInt32] // user, system, idle, nice
    var memoryUsed: UInt64
    var memoryTotal: UInt64
    var systemWatts: Double?
    var processes: [Process]
    /// Graphics time used by every process, including macOS's own.
    var gpuSeconds = 0.0
    var gpuJoules: Double?
    /// Phones and tablets charging from this Mac.
    var devices: [String] = []
}
