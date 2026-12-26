import AppKit
import CoreAudio

/// Connects the rules, the running apps and the taps. The Sound tab talks only to this.
@MainActor
final class SoundMixer: ObservableObject {
    static let shared = SoundMixer()
    private static let saveKey = "soundMixerSettings"

    @Published private(set) var apps: [AudioApp] = []
    @Published private(set) var model = MixerModel.decode(UserDefaults.standard.data(forKey: saveKey))
    @Published private(set) var access = AudioAccess.status
    @Published private(set) var problem: String?

    private let processes = AudioProcesses()
    private let engine = TapEngine()
    private var running: [String: AudioApp] = [:]
    private var list = AppList()
    private var watched: Set<AudioObjectID> = []
    private var timer: Timer?
    private var undoTimer: Timer?
    private var dragging: String?
    private var asking = false

    func start() {
        guard timer == nil else { return }
        watch(.system, kAudioHardwarePropertyProcessObjectList)
        watch(.system, kAudioHardwarePropertyDefaultOutputDevice)
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.applyTaps(rebuild: true) }
        }
        setVisible(false)
        // Saved levels can't apply until audio access is granted, so ask now if there are any.
        if model.settings.contains(where: { !$0.value.isDefault }) { askForAccess() }
    }

    /// Listeners report changes right away. This timer catches anything they miss and removes
    /// apps that have gone quiet, so it can run slowly while the Sound tab is closed.
    func setVisible(_ visible: Bool) {
        timer?.invalidate()
        let interval: TimeInterval = visible ? 2 : 20
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in Task { @MainActor in self?.refresh() } }
        timer.tolerance = interval / 4
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        refresh()
    }

    var visibleIDs: [String] { apps.map(\.id) }
    var syncLevel: Double? { model.syncLevel(for: visibleIDs) }

    func setLevel(_ level: Double, for id: String) { change { $0.setLevel(level, for: id) } }
    func toggleMute(_ id: String) { change { $0.toggleMute(id) } }

    func syncAll() {
        let ids = visibleIDs
        change { $0.syncAll(ids) }
        undoTimer?.invalidate()
        undoTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.model.expireUndo() }
        }
    }

    func undoSync() {
        undoTimer?.invalidate()
        change { $0.undoSync() }
    }

    func setDragging(_ id: String?) {
        dragging = id
        applyTaps()
    }

    func openPrivacySettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture")!)
    }

    func refresh() {
        running = processes.current()
        for app in running.values { for object in app.processes where !watched.contains(object) { watch(object, kAudioProcessPropertyIsRunningOutput) } }
        watched.formIntersection(running.values.flatMap(\.processes))

        list.update(playing: Set(running.values.filter(\.isPlaying).map(\.id)), running: Set(running.keys), now: Date())
        let updated = list.ids.compactMap { running[$0] }
        if updated.map(\.id) != apps.map(\.id) || updated.map(\.isPlaying) != apps.map(\.isPlaying) { apps = updated }

        let status = AudioAccess.status
        if status != access { access = status }
        applyTaps()
    }

    private func change(_ edit: (inout MixerModel) -> Void) {
        edit(&model)
        UserDefaults.standard.set(model.encoded(), forKey: Self.saveKey)
        askForAccess()
        applyTaps()
    }

    private func askForAccess() {
        guard access == .unknown, !asking else { return }
        asking = true
        AudioAccess.request { [weak self] in
            self?.asking = false
            self?.refresh()
        }
    }

    private func applyTaps(rebuild: Bool = false) {
        var requests: [String: TapEngine.Request] = [:]
        // Without permission a tap would only deliver silence, so leave every app alone.
        if access == .allowed {
            for app in running.values {
                let setting = model.setting(for: app.id)
                // A slider being dragged keeps its tap at 100% so the sound doesn't skip.
                guard !setting.isDefault || dragging == app.id else { continue }
                requests[app.id] = .init(processes: app.processes, gain: setting.gain, playing: app.isPlaying || list.ids.contains(app.id))
            }
        }
        engine.apply(requests, outputUID: AudioObjectID.defaultOutputUID, rebuild: rebuild) { [weak self] failure in
            let text = failure.map { "macOS wouldn't change an app's volume (\($0.step), \($0.status))." }
            if self?.problem != text { self?.problem = text }
        }
    }

    private func watch(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) {
        var address = AudioObjectID.address(selector)
        AudioObjectAddPropertyListenerBlock(object, &address, .main) { [weak self] _, _ in
            Task { @MainActor in self?.refresh() }
        }
        if object != .system { watched.insert(object) }
    }
}
