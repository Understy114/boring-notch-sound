import Foundation

enum BatteryBridge {
    static func read() -> BatterySnapshot {
        func load<T: Decodable>(_ path: String) -> T? {
            FileManager.default.contents(atPath: path).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
        }
        return BatterySnapshot(reading: reading(), status: load(BatteryFiles.status), config: load(BatteryFiles.config))
    }

    static func reading() -> BatteryReading? { BatteryReader.read().map(live) }

    /// Swaps in live watts, so the Battery tab and the per-app figures describe the same moment.
    private static func live(_ report: BatteryReading) -> BatteryReading {
        guard let mac = PowerSensors.mac(), mac > 0 else { return report }
        var reading = report
        // While charging, the report is the only source that keeps the battery's share apart.
        guard !(report.pluggedIn && report.charging) else { return report }
        reading.macWatts = mac
        reading.adapterWatts = report.pluggedIn ? min(PowerSensors.adapter() ?? report.adapterWatts, mac) : 0
        reading.batteryWatts = reading.adapterWatts - mac
        return reading
    }

    /// Runs the bundled installer. macOS shows its own password window, so the app never sees the password.
    static func install() -> String? {
        let contents = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
        let script = contents.appendingPathComponent("Resources/BatteryHelper/install.sh").path
        guard FileManager.default.fileExists(atPath: script) else { return "This copy of the app doesn't include the battery helper" }
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", "on run argv", "-e", installCommand + " with prompt \"Boring Notch Sound wants to install its battery helper, which controls charging.\" with administrator privileges",
                             "-e", "end run", "\(getuid())", script]
        process.standardOutput = output
        process.standardError = output
        guard (try? process.run()) != nil else { return "Couldn't start the setup" }
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        if text.contains("RESULT: INSTALLED") { return nil }
        if text.contains("-128") { return "Setup was canceled" }
        if text.contains("AlDente is still open") { return "Quit AlDente first, then try again" }
        return "Setup didn't finish"
    }

    static let installCommand = "do shell script \"SUDO_UID=\" & item 1 of argv & \" /bin/bash \" & quoted form of item 2 of argv & \" 2>&1\""

    static func write(_ data: Data) -> Bool {
        guard let config = try? PropertyListDecoder().decode(BatteryConfig.self, from: data),
              let json = try? JSONEncoder().encode(config.sanitized) else { return false }
        return (try? json.write(to: URL(fileURLWithPath: BatteryFiles.config), options: .atomic)) != nil
    }
}
