import Foundation
import SwiftUI

/// Shows live battery numbers while the Battery tab is open, and saves the user's settings for the background helper.
@MainActor
final class BatteryManager: ObservableObject {
    static let shared = BatteryManager()

    @Published private(set) var reading: BatteryReading?
    @Published private(set) var status: BatteryStatus?
    @Published private(set) var config = BatteryConfig()
    @Published private(set) var loaded = false
    @Published private(set) var saveFailed = false

    @Published private(set) var settingUp = false
    @Published private(set) var setupProblem: String?

    /// Older versions of macOS have no charge limit for the helper to set.
    static let supported = ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26

    func setUp() {
        guard !settingUp else { return }
        settingUp = true
        setupProblem = nil
        Task {
            setupProblem = await XPCHelperClient.shared.installBatteryHelper()
            await refresh()
            settingUp = false
        }
    }

    private var loop: Task<Void, Never>?
    private var saving: Task<Void, Never>?

    /// The helper reports at least once a minute.
    var helperRunning: Bool { status.map { $0.time.timeIntervalSinceNow > -180 } ?? false }

    func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    func stop() {
        loop?.cancel()
        loop = nil
    }

    func refresh() async {
        guard let snapshot = await XPCHelperClient.shared.readBattery() else { loaded = true; return }
        reading = snapshot.reading
        status = snapshot.status
        // Don't overwrite a change that is still being saved.
        if saving == nil, let saved = snapshot.config, saved != config { config = saved }
        loaded = true
    }

    func update(_ change: (inout BatteryConfig) -> Void) {
        change(&config)
        saving?.cancel()
        saving = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            await self?.save()
        }
    }

    /// The limit in force, which a schedule may have changed.
    var limit: Int { status?.scheduledLimit ?? config.limit }

    func setLimit(_ limit: Int) { update { $0.limit = limit; $0.limitSet = UUID() } }

    func run(_ action: BatteryConfig.Action, value: Int? = nil) { update { $0.command = .init(action: action, value: value) } }

    /// For Shortcuts, which need to know whether it worked.
    func updateNow(_ change: (inout BatteryConfig) -> Void) async -> Bool {
        await refresh()
        guard helperRunning else { return false }
        change(&config)
        await save()
        return !saveFailed
    }

    private func save() async {
        saveFailed = await !XPCHelperClient.shared.writeBatteryConfig(config)
        saving = nil
    }
}
