// Runs in the background as root, because only root can set a charge limit below 80%.
// It reads the settings file, decides on a limit once a minute and hands that limit to macOS, which enforces it.
import Foundation
import IOKit.ps
import IOKit.pwr_mgt

func log(_ text: String) { FileHandle.standardError.write(Data("\(Date()) \(text)\n".utf8)) }

/// macOS's own charge limit. System Settings only offers 80% and up, but the setting takes any level.
enum ChargeLimit {
    private static let domain = "com.apple.smartcharging.topoffprotection" as CFString

    static func saved() -> [String: Int] {
        var values: [String: Int] = [:]
        for key in ["mclLimitValue", "MCLFeatureState"] {
            values[key] = (CFPreferencesCopyValue(key as CFString, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? NSNumber)?.intValue
        }
        return values
    }

    static func set(_ limit: Int, state: Int = 1) {
        CFPreferencesSetValue("mclLimitValue" as CFString, limit as CFNumber, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        CFPreferencesSetValue("MCLFeatureState" as CFString, state as CFNumber, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFNotificationName("com.apple.smartcharging.defaultschanged" as CFString), nil, nil, true)
    }

    /// The limits macOS reports as active right now.
    static func active() -> [Int] {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = ["-g", "battlimit"]
        process.standardOutput = pipe
        guard (try? process.run()) != nil else { return [] }
        let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return text.components(separatedBy: "}").compactMap { entry in
            guard entry.contains("manualChargeLimit"), !entry.contains("Terminated = 1"),
                  let range = entry.range(of: #"chargeSocLimitSoc = \d+"#, options: .regularExpression) else { return nil }
            return Int(entry[range].drop { !$0.isNumber })
        }
    }

    static func isActive(_ limit: Int) -> Bool {
        let limits = active()
        return limits.contains(limit) || (limit == 100 && limits.isEmpty)
    }
}

/// The MagSafe light, the only thing here that talks to the Mac's power controller directly.
enum MagSafeLight {
    private struct Version { var a: UInt8 = 0, b: UInt8 = 0, c: UInt8 = 0, d: UInt8 = 0, e: UInt16 = 0 }
    private struct Limits { var a: UInt16 = 0, b: UInt16 = 0, c: UInt32 = 0, d: UInt32 = 0, e: UInt32 = 0 }
    private struct Info { var size: UInt32 = 0, type: UInt32 = 0, attributes: UInt8 = 0, pad: (UInt8, UInt8, UInt8) = (0, 0, 0) }
    private struct Message {
        var key: UInt32 = 0, version = Version(), limits = Limits(), info = Info()
        var result: UInt8 = 0, status: UInt8 = 0, command: UInt8 = 0, data: UInt32 = 0
        var bytes: (UInt64, UInt64, UInt64, UInt64) = (0, 0, 0, 0)
    }

    static func set(_ value: UInt8) -> Bool {
        guard [0, 1, 3, 4].contains(value), MemoryLayout<Message>.stride == 80 else { return false }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return false }
        defer { IOObjectRelease(service) }
        var connection: io_connect_t = 0
        guard IOServiceOpen(service, mach_task_self_, 0, &connection) == KERN_SUCCESS else { return false }
        defer { IOServiceClose(connection) }
        var message = Message(), reply = Message(), size = 80
        message.key = 0x41434C43 // ACLC
        message.info.size = 1
        message.command = 6 // write
        message.bytes.0 = UInt64(value)
        return IOConnectCallStructMethod(connection, 2, &message, 80, &reply, &size) == KERN_SUCCESS && reply.result == 0
    }
}

final class Controller {
    private struct Saved: Codable { var original: [String: Int]; var state = BatteryState() }

    private let statePath = BatteryFiles.folder + "/state.json"
    private var saved: Saved
    private var config = BatteryConfig()
    private var applied: Int?
    private var appliedAt = Date.distantPast
    private var accepted = true
    private var light: UInt8 = 0
    private var assertion: IOPMAssertionID = 0
    private var asleep = false
    private var folderWatch: DispatchSourceFileSystemObject?
    private var timer: DispatchSourceTimer?
    private var signals: [DispatchSourceSignal] = []
    private var powerPort: io_connect_t = 0

    init() {
        if let data = FileManager.default.contents(atPath: statePath), let old = try? JSONDecoder().decode(Saved.self, from: data) {
            saved = old
        } else {
            saved = Saved(original: ChargeLimit.saved())
        }
    }

    func run() {
        readConfig()
        step()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 60, repeating: 60, leeway: .seconds(5))
        timer.setEventHandler { [weak self] in self?.step() }
        timer.resume()
        self.timer = timer
        watchSettings()
        watchPower()
        for number in [SIGTERM, SIGINT] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { [weak self] in self?.stop() }
            source.resume()
            signals.append(source)
        }
        CFRunLoopRun()
    }

    /// Leaves the user's plain limit in place, never one left over from a drain or calibration.
    private func stop() {
        ChargeLimit.set(config.sanitized.limit)
        _ = MagSafeLight.set(0)
        exit(0)
    }

    /// Puts back whatever limit the Mac had before this was installed.
    func restoreOriginal() {
        ChargeLimit.set(saved.original["mclLimitValue"] ?? 100, state: saved.original["MCLFeatureState"] ?? 1)
        _ = MagSafeLight.set(0)
    }

    private func step() {
        guard !asleep, let battery = BatteryReader.read() else { return }
        let before = saved
        let decision = BatteryPolicy.decide(battery, config, &saved.state)
        // macOS can take a few minutes to lower a limit. Ask again if it takes too long, or if something else changed it.
        if decision.limit == applied, !accepted || Date().timeIntervalSince(appliedAt) > 300 {
            accepted = ChargeLimit.isActive(decision.limit)
            if !accepted, Date().timeIntervalSince(appliedAt) > 300 { log("limit \(decision.limit) isn't active, asking again"); applied = nil }
            if accepted { appliedAt = Date() }
        }
        if decision.limit != applied { apply(decision.limit) }
        if decision.light != light, MagSafeLight.set(decision.light) { light = decision.light }
        keepAwake(decision.keepAwake)
        if saved.state != before.state || !FileManager.default.fileExists(atPath: statePath) { write(saved, to: statePath) }
        write(BatteryStatus(limit: decision.limit, accepted: accepted, mode: decision.mode, activity: decision.activity,
                            lastCalibration: saved.state.lastCalibration, scheduledLimit: saved.state.scheduledLimit), to: BatteryFiles.status)
    }

    private func apply(_ limit: Int) {
        log("limit \(applied.map(String.init) ?? "-") -> \(limit)")
        ChargeLimit.set(limit)
        applied = limit
        appliedAt = Date()
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
            guard let self, self.applied == limit else { return }
            let now = ChargeLimit.isActive(limit)
            if now != self.accepted { self.accepted = now; log("accepted: \(now)"); self.step() }
        }
    }

    private func keepAwake(_ wanted: Bool) {
        if wanted, assertion == 0 {
            IOPMAssertionCreateWithName(kIOPMAssertPreventUserIdleSystemSleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), "Battery is charging or draining" as CFString, &assertion)
        } else if !wanted, assertion != 0 {
            IOPMAssertionRelease(assertion)
            assertion = 0
        }
    }

    private func write<T: Encodable>(_ value: T, to path: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        try? data.write(to: URL(fileURLWithPath: path), options: .atomic)
        chmod(path, 0o644)
    }

    /// The user can write this file, so read it carefully: no links, only a small regular file.
    private func readConfig() {
        let file = open(BatteryFiles.config, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard file >= 0 else { return }
        defer { close(file) }
        var info = stat()
        guard fstat(file, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size < 65_536 else { return }
        let data = FileHandle(fileDescriptor: file, closeOnDealloc: false).readDataToEndOfFile()
        if let new = try? JSONDecoder().decode(BatteryConfig.self, from: data) { config = new.sanitized }
    }

    private func watchSettings() {
        let folder = open(BatteryFiles.settings, O_EVTONLY | O_NOFOLLOW)
        guard folder >= 0 else { return log("no settings folder") }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: folder, eventMask: .write, queue: .main)
        source.setEventHandler { [weak self] in self?.readConfig(); self?.step() }
        source.resume()
        folderWatch = source
    }

    private func watchPower() {
        let me = Unmanaged.passUnretained(self).toOpaque()
        if let source = IOPSNotificationCreateRunLoopSource({ Unmanaged<Controller>.fromOpaque($0!).takeUnretainedValue().step() }, me)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
        }
        var port: IONotificationPortRef?
        var notifier: io_object_t = 0
        powerPort = IORegisterForSystemPower(me, &port, { context, _, message, argument in
            Unmanaged<Controller>.fromOpaque(context!).takeUnretainedValue().powerChanged(message, argument)
        }, &notifier)
        if let port { CFRunLoopAddSource(CFRunLoopGetMain(), IONotificationPortGetRunLoopSource(port).takeUnretainedValue(), .defaultMode) }
    }

    private func powerChanged(_ message: UInt32, _ argument: UnsafeMutableRawPointer?) {
        switch message {
        case 0xE000_0270: // can sleep
            IOAllowPowerChange(powerPort, Int(bitPattern: argument))
        case 0xE000_0280: // will sleep
            if config.pauseInSleep, let battery = BatteryReader.read(), battery.pluggedIn, battery.level >= 20, battery.level < applied ?? 100 {
                ChargeLimit.set(battery.level)
                applied = battery.level
                usleep(2_000_000) // give macOS time to pass it on before sleeping
            }
            asleep = true
            IOAllowPowerChange(powerPort, Int(bitPattern: argument))
        case 0xE000_0300: // woke up
            asleep = false
            step()
        default: break
        }
    }
}

guard geteuid() == 0 else { print("This has to run as root."); exit(1) }
if CommandLine.arguments.contains("--restore") {
    Controller().restoreOriginal()
} else {
    Controller().run()
}
