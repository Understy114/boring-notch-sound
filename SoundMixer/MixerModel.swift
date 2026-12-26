import Foundation

struct MixerSetting: Codable, Equatable {
    var level: Double = 1
    var muted = false

    var isDefault: Bool { level >= 1 && !muted }

    /// Squared so that equal slider steps sound like roughly equal steps in loudness.
    var gain: Float { muted ? 0 : Float(level * level) }
}

/// The mixer's rules, kept free of audio and UI so they can be tested alone.
struct MixerModel {
    private(set) var settings: [String: MixerSetting]
    private(set) var lastMoved: String?
    private(set) var undoLevels: [String: Double] = [:]

    init(settings: [String: MixerSetting] = [:]) { self.settings = settings }

    var canUndo: Bool { !undoLevels.isEmpty }

    func setting(for id: String) -> MixerSetting { settings[id] ?? MixerSetting() }

    mutating func setLevel(_ level: Double, for id: String) {
        guard level.isFinite else { return }
        settings[id] = MixerSetting(level: min(max(level, 0), 1), muted: false)
        lastMoved = id
    }

    mutating func toggleMute(_ id: String) {
        var setting = setting(for: id)
        setting.muted.toggle()
        settings[id] = setting
    }

    /// The level "Sync all" would apply to these apps.
    func syncLevel(for ids: [String]) -> Double? {
        guard let first = ids.first else { return nil }
        return setting(for: lastMoved ?? first).level
    }

    /// Muted apps stay muted, so syncing never makes a silenced app start playing.
    mutating func syncAll(_ ids: [String]) {
        guard let level = syncLevel(for: ids) else { return }
        undoLevels = [:]
        for id in ids {
            var setting = setting(for: id)
            undoLevels[id] = setting.level
            setting.level = level
            settings[id] = setting
        }
    }

    mutating func undoSync() {
        for (id, level) in undoLevels {
            var setting = setting(for: id)
            setting.level = level
            settings[id] = setting
        }
        undoLevels = [:]
    }

    mutating func expireUndo() { undoLevels = [:] }

    func encoded() -> Data? { try? JSONEncoder().encode(settings.filter { !$0.value.isDefault }) }

    static func decode(_ data: Data?) -> MixerModel {
        MixerModel(settings: data.flatMap { try? JSONDecoder().decode([String: MixerSetting].self, from: $0) } ?? [:])
    }
}

/// Keeps apps listed in a stable order for a while after they go quiet.
struct AppList {
    static let linger: TimeInterval = 30
    private(set) var ids: [String] = []
    private var lastHeard: [String: Date] = [:]

    /// `running` is every app that still has audio open; an app that quits leaves at once.
    mutating func update(playing: Set<String>, running: Set<String>, now: Date) {
        for id in playing { lastHeard[id] = now }
        lastHeard = lastHeard.filter { running.contains($0.key) && now.timeIntervalSince($0.value) < Self.linger }
        ids.removeAll { lastHeard[$0] == nil }
        ids += lastHeard.keys.filter { !ids.contains($0) }.sorted()
    }
}
