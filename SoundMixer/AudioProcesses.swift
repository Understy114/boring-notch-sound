import AppKit
import CoreAudio

/// An app with audio open, including any helper processes that make sound for it.
struct AudioApp {
    let id: String
    let name: String
    let icon: NSImage?
    var processes: [AudioObjectID]
    var isPlaying: Bool
}

@MainActor
final class AudioProcesses {
    private struct Owner { let pid: pid_t; let id: String; let name: String; let icon: NSImage? }
    private var owners: [AudioObjectID: Owner] = [:]

    func current() -> [String: AudioApp] {
        let objects = AudioObjectID.system.readIDs(kAudioHardwarePropertyProcessObjectList)
        owners = owners.filter { objects.contains($0.key) }

        var apps: [String: AudioApp] = [:]
        for object in objects.sorted() {
            guard let pid = object.read(kAudioProcessPropertyPID, pid_t(-1)), pid > 0, pid != getpid(),
                  let owner = owner(of: object, pid: pid) else { continue }
            let playing = object.read(kAudioProcessPropertyIsRunningOutput, UInt32(0)) == 1
            var app = apps[owner.id] ?? AudioApp(id: owner.id, name: owner.name, icon: owner.icon, processes: [], isPlaying: false)
            app.processes.append(object)
            app.isPlaying = app.isPlaying || playing
            apps[owner.id] = app
        }
        return apps
    }

    private func owner(of object: AudioObjectID, pid: pid_t) -> Owner? {
        if let known = owners[object], known.pid == pid { return known }
        guard let app = Self.app(for: pid, bundleID: object.readString(kAudioProcessPropertyBundleID)),
              let id = app.bundleIdentifier, app.processIdentifier != getpid() else { return nil }
        let owner = Owner(pid: pid, id: id, name: app.localizedName ?? id, icon: app.icon)
        owners[object] = owner
        return owner
    }

    /// Chrome and Safari play sound from helper processes, so look for the app behind them.
    private static func app(for pid: pid_t, bundleID: String?) -> NSRunningApplication? {
        let own = NSRunningApplication(processIdentifier: pid)
        if let own, own.activationPolicy == .regular { return own }
        if let parent = responsiblePID(pid), parent != pid,
           let app = NSRunningApplication(processIdentifier: parent), app.bundleIdentifier != nil { return app }
        if let bundleID {
            let parents = NSWorkspace.shared.runningApplications.filter {
                guard $0.activationPolicy == .regular, let id = $0.bundleIdentifier else { return false }
                return bundleID.hasPrefix(id + ".")
            }
            if let app = parents.max(by: { $0.bundleIdentifier!.count < $1.bundleIdentifier!.count }) { return app }
        }
        return own?.activationPolicy == .accessory ? own : nil
    }

    private static func responsiblePID(_ pid: pid_t) -> pid_t? {
        typealias Lookup = @convention(c) (pid_t) -> pid_t
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid") else { return nil }
        let result = unsafeBitCast(symbol, to: Lookup.self)(pid)
        return result > 0 ? result : nil
    }
}
