import Foundation
import IOKit

enum BatteryReader {
    static func read() -> BatteryReading? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var properties: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &properties, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let info = properties?.takeRetainedValue() as? [String: Any], let level = number(info["CurrentCapacity"]) else { return nil }
        let adapter = info["AdapterDetails"] as? [String: Any], telemetry = info["PowerTelemetryData"] as? [String: Any]
        var reading = BatteryReading()
        reading.level = Int(level)
        reading.pluggedIn = info["ExternalConnected"] as? Bool ?? false
        reading.charging = info["IsCharging"] as? Bool ?? false
        // This is in tenths of a kelvin, not hundredths of a degree as often claimed.
        if let raw = number(info["Temperature"]) { reading.temperature = raw / 10 - 273.15 }
        let design = number(info["DesignCapacity"]) ?? 0, full = number(info["AppleRawMaxCapacity"]) ?? 0
        if full > 0 { reading.truePercent = (number(info["AppleRawCurrentCapacity"]) ?? 0) / full * 100 }
        if design > 0 { reading.health = (number(info["NominalChargeCapacity"]) ?? full) / design * 100 }
        reading.cycles = Int(number(info["CycleCount"]) ?? 0)
        reading.adapterMaxWatts = reading.pluggedIn ? Int(number(adapter?["Watts"]) ?? 0) : 0
        reading.batteryWatts = (number(info["InstantAmperage"]) ?? number(info["Amperage"]) ?? 0) * (number(info["Voltage"]) ?? 0) / 1_000_000
        reading.macWatts = (number(telemetry?["SystemLoad"]) ?? 0) / 1000
        reading.adapterWatts = reading.pluggedIn ? (number(telemetry?["SystemPowerIn"]) ?? 0) / 1000 : 0
        if let minutes = number(info["TimeRemaining"]), minutes > 0, minutes < 6000 { reading.minutesLeft = Int(minutes) }
        return reading
    }

    /// Currents are signed, but can arrive as huge unsigned numbers.
    private static func number(_ value: Any?) -> Double? { (value as? NSNumber).map { Double($0.int64Value) } }
}

enum BatteryFiles {
    static let folder = "/Library/Application Support/BoringNotchBattery"
    static let status = folder + "/status.json"
    static let settings = folder + "/settings"
    static let config = settings + "/config.json"
}
