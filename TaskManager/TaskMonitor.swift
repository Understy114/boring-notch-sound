import AppKit

/// Takes readings only while a page that shows them is open, and none while the notch is closed.
@MainActor
final class TaskMonitor: ObservableObject {
    static let shared = TaskMonitor()
    private static let interval = 3.0

    @Published private(set) var rows: [TaskRow] = []
    @Published private(set) var totals: SystemTotals?
    @Published private(set) var failed = false

    private var loop: Task<Void, Never>?
    /// Switching between two pages that use this can start the new one before the old one stops.
    private var viewers = 0
    private var icons: [Int32: NSImage] = [:]

    func start() {
        viewers += 1
        guard loop == nil else { return }
        loop = Task { [weak self] in
            var last: StatsSnapshot?
            while !Task.isCancelled {
                let snapshot = await XPCHelperClient.shared.readStats()
                guard !Task.isCancelled, let self else { return }
                self.failed = snapshot == nil
                if let last, let snapshot { self.update(from: last, to: snapshot) }
                // The second reading comes quickly so numbers show up soon after opening.
                try? await Task.sleep(for: .seconds(last == nil ? 0.7 : Self.interval))
                last = snapshot
            }
        }
    }

    func stop() {
        viewers = max(viewers - 1, 0)
        guard viewers == 0 else { return }
        loop?.cancel()
        loop = nil
    }

    func icon(for pid: Int32) -> NSImage? {
        if let icon = icons[pid] { return icon }
        let icon = NSRunningApplication(processIdentifier: pid)?.icon
        icons[pid] = icon
        return icon
    }

    static func runningApps() -> [Int32: String] {
        let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy != .prohibited }
        return Dictionary(running.map { ($0.processIdentifier, $0.localizedName ?? "Unknown") }, uniquingKeysWith: { first, _ in first })
    }

    private func update(from old: StatsSnapshot, to new: StatsSnapshot) {
        let apps = Self.runningApps()
        icons = icons.filter { apps[$0.key] != nil }
        rows = TaskStats.rows(from: old, to: new, apps: apps)
        totals = TaskStats.totals(from: old, to: new)
    }
}
