import Foundation

struct SmartAlert: Equatable, Identifiable {
    enum Kind: Equatable { case heat, charger, app(String), session(needsYou: Bool, link: String?) }
    var kind: Kind
    var title: String
    var detail: String
    var id: String { title + detail }
}

/// Decides when something is worth interrupting for. It gets one sample a minute.
struct AlertPolicy {
    struct App: Equatable { var id: String, name: String, watts: Double }
    struct Sample {
        var time: TimeInterval
        var battery: BatteryReading?
        /// The battery is meant to be filling up, so draining on purpose never counts as a weak charger.
        var shouldCharge = false
        var apps: [App] = []
        var devices: [String] = []
    }

    static let hot = 40.0, cooled = 37.0
    static let weakWatts = 2.0, weakMinutes = 3
    static let appWatts = 4.0, appJump = 3.0, appHistory = 10, warmUp = 3

    private var isHot = false
    private var weakCount = 0
    private var samples = 0
    private var history: [String: [Double]] = [:]
    private var lastTold: [String: TimeInterval] = [:]

    mutating func check(_ sample: Sample) -> SmartAlert? {
        // Everything is updated on every sample, even when only the most urgent alert is shown.
        let app = appAlert(sample), charger = chargerAlert(sample), heat = heatAlert(sample)
        if let heat { return tell(heat, "heat", every: 1800, sample.time) }
        if let charger { return tell(charger, "charger", every: 7200, sample.time) }
        if let app { return tell(app.alert, "app " + app.id, every: 3600, sample.time) }
        return nil
    }

    private mutating func tell(_ alert: SmartAlert, _ key: String, every seconds: TimeInterval, _ now: TimeInterval) -> SmartAlert? {
        if let last = lastTold[key], now - last < seconds { return nil }
        lastTold[key] = now
        return alert
    }

    private mutating func heatAlert(_ sample: Sample) -> SmartAlert? {
        guard let degrees = sample.battery?.temperature else { return nil }
        if degrees <= Self.cooled { isHot = false }
        guard degrees.rounded() >= Self.hot, !isHot else { return nil }
        isHot = true
        return .init(kind: .heat, title: "Battery is hot", detail: "\(Int(degrees.rounded()))°, over 40° wears it out faster")
    }

    private mutating func chargerAlert(_ sample: Sample) -> SmartAlert? {
        guard let battery = sample.battery, battery.pluggedIn, sample.shouldCharge, battery.batteryWatts <= -Self.weakWatts else { weakCount = 0; return nil }
        weakCount += 1
        guard weakCount >= Self.weakMinutes else { return nil }
        let loss = "Losing \(Int((-battery.batteryWatts).rounded())) W while plugged in"
        return .init(kind: .charger, title: "Charger can't keep up", detail: sample.devices.first.map { "\(loss), \($0) is charging too" } ?? loss)
    }

    private mutating func appAlert(_ sample: Sample) -> (id: String, alert: SmartAlert)? {
        samples += 1
        var worst: (app: App, usual: Double)?
        for app in sample.apps {
            let past = history[app.id] ?? []
            // Two minutes in a row, so a short burst isn't worth a pop-up.
            if samples > Self.warmUp, app.watts >= Self.appWatts, let last = past.last, last >= Self.appWatts {
                let before = past.dropLast(), usual = before.isEmpty ? 0 : before.reduce(0, +) / Double(before.count)
                if app.watts >= usual * Self.appJump, app.watts > worst?.app.watts ?? 0 { worst = (app, usual) }
            }
        }
        history = Dictionary(sample.apps.map { ($0.id, Array(((history[$0.id] ?? []) + [$0.watts]).suffix(Self.appHistory))) }, uniquingKeysWith: { first, _ in first })
        guard let worst else { return nil }
        let now = String(format: "%.1f W", worst.app.watts)
        return (worst.app.id, .init(kind: .app(worst.app.id), title: "\(worst.app.name) is using a lot of power",
                                    detail: worst.usual >= 0.1 ? now + String(format: ", up from %.1f W", worst.usual) : now))
    }
}
