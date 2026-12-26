import Foundation

/// What the user chose in the Battery tab. The app writes it and the background helper reads it.
struct BatteryConfig: Codable, Equatable {
    enum Light: String, Codable, CaseIterable { case system, status, off }
    enum Action: String, Codable, CaseIterable { case limit, topUp, discharge, calibrate, cancel }

    struct Command: Codable, Equatable {
        var id = UUID()
        var action: Action
        var value: Int?
    }

    struct Schedule: Codable, Equatable, Identifiable {
        var id = UUID()
        var action = Action.topUp
        var value = 80
        var minute = 7 * 60 // minutes after midnight
        var weekdays: Set<Int> = [2, 3, 4, 5, 6] // 1 is Sunday
        var enabled = true
    }

    var limit = 80
    /// Changes whenever the user sets the limit, even to the same number, so it can replace a scheduled one.
    var limitSet: UUID?
    var sailing = false
    var sailingDrop = 10
    var heatProtection = false
    var maxTemperature = 40
    var drainToLimit = false
    var pauseInSleep = false
    var stayAwake = false
    var calibrateEveryDays = 0
    var light = Light.system
    var schedules: [Schedule] = []
    var command: Command?

    /// Never trust the file: anything out of range is pulled back in.
    var sanitized: BatteryConfig {
        var copy = self
        copy.limit = min(max(limit, 20), 100)
        copy.sailingDrop = min(max(sailingDrop, 2), 40)
        copy.maxTemperature = min(max(maxTemperature, 30), 50)
        copy.calibrateEveryDays = min(max(calibrateEveryDays, 0), 365)
        copy.schedules = Array(schedules.prefix(20))
        return copy
    }
}

struct BatteryReading: Codable, Equatable {
    var level = 0
    var pluggedIn = false
    var charging = false
    var temperature = 0.0
    var truePercent = 0.0
    var health = 0.0
    var cycles = 0
    var adapterMaxWatts = 0
    var adapterWatts = 0.0
    var macWatts = 0.0
    /// Positive while charging, negative while the battery is being used.
    var batteryWatts = 0.0
    var minutesLeft: Int?
}

/// What the background helper is doing, for the app to show.
struct BatteryStatus: Codable, Equatable {
    var version = 1
    var time = Date()
    var limit = 100
    var accepted = true
    var mode = "normal"
    var activity = ""
    var lastCalibration: Date?
    /// The limit a schedule put in place of the user's own.
    var scheduledLimit: Int?
}

struct BatteryState: Codable, Equatable {
    enum Mode: Codable, Equatable {
        case normal
        case topUp(seenPluggedIn: Bool)
        case discharge
        case calibrate(Stage)
    }
    enum Stage: Codable, Equatable { case fill, drain, refill, rest(until: Date) }

    var mode = Mode.normal
    var holding = false
    var tooHot = false
    /// Where a hold or heat pause began. macOS can keep charging for minutes, and the hold must not follow it up.
    var heldAt: Int?
    var hotAt: Int?
    var scheduledLimit: Int?
    var lastLimit: Int?
    var lastLimitSet: UUID?
    var lastCommand: UUID?
    var lastCalibration: Date?
    var lastCheck: Date?
}

struct BatteryDecision: Equatable {
    /// macOS charges up to this level. Above it, macOS runs the Mac from the battery.
    var limit: Int
    var keepAwake = false
    var light: UInt8 = 0
    var mode = "normal"
    var activity: String
}

enum BatteryPolicy {
    static let calibrationFloor = 15
    static let calibrationRest: TimeInterval = 3600

    static func decide(_ battery: BatteryReading, _ raw: BatteryConfig, _ state: inout BatteryState,
                       now: Date = Date(), calendar: Calendar = .current) -> BatteryDecision {
        let config = raw.sanitized
        // Changing the limit by hand replaces one set by a schedule.
        if state.lastLimit != config.limit || state.lastLimitSet != config.limitSet {
            state.scheduledLimit = nil
            state.holding = false
            state.lastLimit = config.limit
            state.lastLimitSet = config.limitSet
        }
        runDueSchedules(config, &state, now, calendar)
        if let command = config.command, command.id != state.lastCommand {
            state.lastCommand = command.id
            start(command.action, command.value, &state)
        }
        if config.calibrateEveryDays > 0, state.mode == .normal, battery.pluggedIn {
            // The first one comes a full period after switching this on.
            let last = state.lastCalibration ?? now
            state.lastCalibration = last
            if now.timeIntervalSince(last) >= Double(config.calibrateEveryDays) * 86_400 { state.mode = .calibrate(.fill) }
        }
        updateHeat(battery, config, &state)

        var decision = switch state.mode {
        case .normal: normal(battery, config, &state)
        case .topUp, .discharge, .calibrate: special(battery, config, &state, now)
        }
        if state.mode != .normal || !battery.pluggedIn { state.heldAt = nil }
        if !state.tooHot || !battery.pluggedIn { state.hotAt = nil }
        // Too hot: stop where it is, unless the battery is nearly empty.
        if state.tooHot, battery.pluggedIn, battery.level >= 20, decision.limit > battery.level {
            let hold = min(state.hotAt ?? battery.level, battery.level)
            state.hotAt = hold
            decision.limit = hold
            decision.keepAwake = false
            decision.activity = "Paused, battery is \(Int(battery.temperature.rounded()))°"
        }
        decision.limit = min(max(decision.limit, calibrationFloor), 100)
        switch config.light {
        case .system: decision.light = 0
        case .off: decision.light = 1
        case .status: decision.light = battery.level < decision.limit ? 4 : 3 // orange, green
        }
        return decision
    }

    private static func normal(_ battery: BatteryReading, _ config: BatteryConfig, _ state: inout BatteryState) -> BatteryDecision {
        let limit = state.scheduledLimit ?? config.limit
        let level = battery.level
        if !battery.pluggedIn {
            if config.sailing, level > max(20, limit - config.sailingDrop), level >= limit { state.holding = true }
            if level <= max(20, limit - config.sailingDrop) { state.holding = false }
            // Ready for the charger: a held battery must not start charging when it's plugged in.
            return .init(limit: config.sailing && state.holding ? min(level, limit) : limit, activity: "On battery")
        }
        if level > limit {
            state.holding = true
            let hold = max(limit, min(state.heldAt ?? level, level))
            state.heldAt = config.drainToLimit ? nil : hold
            return config.drainToLimit ? .init(limit: limit, activity: "Draining to \(limit)%")
                : .init(limit: hold, activity: "Holding above the limit")
        }
        state.heldAt = nil
        if config.sailing {
            let low = max(20, limit - config.sailingDrop)
            // macOS can stop one point short of the limit.
            if level >= limit || (level == limit - 1 && !battery.charging) { state.holding = true }
            if level <= low { state.holding = false }
            if state.holding, low < limit { return .init(limit: level, activity: "Sailing down to \(low)%") }
        } else {
            state.holding = false
        }
        if level >= limit || (level == limit - 1 && !battery.charging) { return .init(limit: limit, activity: "Holding at \(limit)%") }
        return .init(limit: limit, keepAwake: config.stayAwake, activity: "Charging to \(limit)%")
    }

    private static func special(_ battery: BatteryReading, _ config: BatteryConfig, _ state: inout BatteryState, _ now: Date) -> BatteryDecision {
        let limit = state.scheduledLimit ?? config.limit, level = battery.level
        switch state.mode {
        case .normal: break
        case .topUp(let seen):
            // Stays full until it's unplugged, so it isn't drained again before the user leaves.
            if seen, !battery.pluggedIn { break }
            state.mode = .topUp(seenPluggedIn: seen || battery.pluggedIn)
            let text = !battery.pluggedIn ? "Will top up when plugged in" : level >= 100 ? "Full, ready to unplug" : "Topping up to 100%"
            return .init(limit: 100, keepAwake: config.stayAwake && battery.pluggedIn && level < 100, mode: "topUp", activity: text)
        case .discharge:
            if level <= limit { break }
            return .init(limit: limit, keepAwake: battery.pluggedIn, mode: "discharge", activity: "Draining to \(limit)%")
        case .calibrate(let stage):
            if let decision = calibrate(stage, battery, &state, now) { return decision }
        }
        state.mode = .normal
        return normal(battery, config, &state)
    }

    private static func calibrate(_ stage: BatteryState.Stage, _ battery: BatteryReading, _ state: inout BatteryState, _ now: Date) -> BatteryDecision? {
        var stage = stage
        if stage == .fill, battery.level >= 100 { stage = .drain }
        if stage == .drain, battery.level <= calibrationFloor { stage = .refill }
        if stage == .refill, battery.level >= 100 { stage = .rest(until: now + calibrationRest) }
        if case .rest(let until) = stage, now >= until {
            state.lastCalibration = now
            return nil
        }
        state.mode = .calibrate(stage)
        let awake = battery.pluggedIn
        switch stage {
        case .fill: return .init(limit: 100, keepAwake: awake, mode: "calibrate", activity: "Calibrating: charging to 100%")
        case .drain: return .init(limit: calibrationFloor, keepAwake: awake, mode: "calibrate", activity: "Calibrating: draining to \(calibrationFloor)%")
        case .refill: return .init(limit: 100, keepAwake: awake, mode: "calibrate", activity: "Calibrating: charging back up")
        case .rest: return .init(limit: 100, keepAwake: awake, mode: "calibrate", activity: "Calibrating: resting at 100%")
        }
    }

    private static func start(_ action: BatteryConfig.Action, _ value: Int?, _ state: inout BatteryState) {
        switch action {
        case .limit: state.scheduledLimit = value.map { min(max($0, 20), 100) }; state.holding = false; state.mode = .normal
        case .topUp: state.mode = .topUp(seenPluggedIn: false)
        case .discharge: state.mode = .discharge
        case .calibrate: state.mode = .calibrate(.fill)
        case .cancel: state.mode = .normal; state.scheduledLimit = nil
        }
    }

    private static func updateHeat(_ battery: BatteryReading, _ config: BatteryConfig, _ state: inout BatteryState) {
        guard config.heatProtection, battery.temperature > 0 else { state.tooHot = false; return }
        if battery.temperature >= Double(config.maxTemperature) { state.tooHot = true }
        // Cooling by two degrees first stops it switching on and off.
        if battery.temperature <= Double(config.maxTemperature - 2) { state.tooHot = false }
    }

    /// Runs anything due since the last check, up to an hour late in case the Mac was asleep.
    private static func runDueSchedules(_ config: BatteryConfig, _ state: inout BatteryState, _ now: Date, _ calendar: Calendar) {
        let since = max(state.lastCheck ?? now, now - 3600)
        state.lastCheck = now
        let midnight = calendar.startOfDay(for: now)
        for item in config.schedules where item.enabled {
            for day in [calendar.date(byAdding: .day, value: -1, to: midnight)!, midnight] {
                guard item.weekdays.contains(calendar.component(.weekday, from: day)),
                      let due = calendar.date(bySettingHour: item.minute / 60 % 24, minute: item.minute % 60, second: 0, of: day),
                      due > since, due <= now else { continue }
                start(item.action, item.value, &state)
            }
        }
    }
}
