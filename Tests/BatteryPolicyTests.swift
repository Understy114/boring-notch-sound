import Foundation

func batteryPolicyTests() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    let start = calendar.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 6, minute: 59))! // a Friday
    func battery(_ level: Int, plugged: Bool = true, charging: Bool = false, temp: Double = 30) -> BatteryReading {
        var reading = BatteryReading()
        reading.level = level; reading.pluggedIn = plugged; reading.charging = charging; reading.temperature = temp
        return reading
    }
    var config = BatteryConfig(), state = BatteryState()
    func limit(_ reading: BatteryReading, after minutes: Double = 0) -> Int {
        BatteryPolicy.decide(reading, config, &state, now: start + minutes * 60, calendar: calendar).limit
    }
    func reset(_ change: (inout BatteryConfig) -> Void = { _ in }) { config = BatteryConfig(); state = BatteryState(); change(&config) }

    reset { $0.limit = 60 }
    check(limit(battery(40, charging: true)) == 60, "charges to the limit")
    check(limit(battery(75)) == 75, "above the limit it holds instead of draining")
    check(limit(battery(77, charging: true)) == 75, "a hold doesn't follow the level up while macOS catches up")
    check(limit(battery(74)) == 74 && limit(battery(90, plugged: false)) == 60 && limit(battery(90)) == 90, "a hold starts fresh after unplugging")
    config.drainToLimit = true
    check(limit(battery(75)) == 60, "automatic drain goes down to the limit")

    reset { $0.sailing = true }
    check(limit(battery(70, charging: true)) == 80, "sailing first charges to the limit")
    check(limit(battery(80)) == 80 && limit(battery(76)) == 76, "sailing drifts down without charging")
    check(limit(battery(75, plugged: false)) == 75 && limit(battery(75)) == 75, "sailing carries on after unplugging")
    check(limit(battery(70)) == 80 && limit(battery(74, charging: true)) == 80, "sailing recharges at the bottom, all the way up")
    reset { $0.sailing = true }
    check(limit(battery(79)) == 79, "stopping one point short counts as reached")

    reset { $0.heatProtection = true }
    check(limit(battery(50, charging: true, temp: 41)) == 50, "too hot pauses charging")
    check(limit(battery(52, charging: true, temp: 41)) == 50, "a heat pause doesn't follow the level up")
    check(limit(battery(50, temp: 39)) == 50 && limit(battery(50, temp: 38)) == 80, "charging resumes two degrees cooler")
    check(limit(battery(15, temp: 45)) == 80, "a nearly empty battery charges even when hot")

    reset { $0.command = .init(action: .topUp) }
    check(limit(battery(80)) == 100 && limit(battery(100)) == 100, "top up stays full while plugged in")
    check(limit(battery(99, plugged: false)) == 80 && state.mode == .normal, "top up ends when unplugged")
    check(limit(battery(70)) == 80, "the same command doesn't run twice")

    reset { $0.limit = 50; $0.command = .init(action: .discharge) }
    check(limit(battery(80)) == 50 && limit(battery(50)) == 50 && state.mode == .normal, "discharge stops at the limit")

    reset { $0.command = .init(action: .calibrate) }
    check(limit(battery(80)) == 100 && limit(battery(100)) == 15, "calibration fills, then drains")
    check(limit(battery(15)) == 100 && limit(battery(60, charging: true)) == 100, "calibration refills")
    check(limit(battery(100)) == 100 && limit(battery(100), after: 59) == 100, "calibration rests for an hour")
    check(limit(battery(100), after: 61) == 100 && state.mode == .normal && state.lastCalibration != nil, "calibration finishes")
    reset { $0.command = .init(action: .calibrate) }
    _ = limit(battery(100)); config.command = .init(action: .cancel)
    check(limit(battery(60)) == 80, "calibration can be cancelled")
    reset { $0.calibrateEveryDays = 30 }
    check(limit(battery(80)) == 80 && limit(battery(80), after: 31 * 1440) == 100, "calibration repeats on time, not at once")

    reset { $0.schedules = [.init(action: .limit, value: 95, minute: 420, weekdays: [6])] }
    check(limit(battery(80)) == 80 && limit(battery(80), after: 1) == 95, "a schedule runs at its time")
    config.limit = 70
    check(limit(battery(60), after: 2) == 70, "setting a limit by hand replaces the scheduled one")
    reset { $0.schedules = [.init(action: .limit, value: 90, minute: 420, weekdays: [6])] }
    _ = limit(battery(80)); _ = limit(battery(80), after: 1); config.limitSet = UUID()
    check(limit(battery(80), after: 2) == 80, "setting the same limit again also replaces the scheduled one")
    reset { $0.schedules = [.init(action: .limit, value: 90, minute: 420, weekdays: [6])] }
    _ = limit(battery(80)); _ = limit(battery(80), after: 1); config.command = .init(action: .cancel)
    check(limit(battery(80), after: 2) == 80, "stopping also ends a scheduled limit")
    reset { $0.schedules = [.init(action: .topUp, minute: 420, weekdays: [6])] }
    _ = limit(battery(80))
    check(limit(battery(80), after: 45) == 100, "a schedule missed while asleep runs on waking")
    reset { $0.schedules = [.init(action: .topUp, minute: 420, weekdays: [7])] }
    _ = limit(battery(80))
    check(limit(battery(80), after: 5) == 80, "a schedule only runs on its days")

    reset { $0.limit = -5; $0.sailingDrop = 900; $0.maxTemperature = 0 }
    check(limit(battery(10)) == 20, "bad settings are pulled into range")
    reset { $0.light = .status }
    check(BatteryPolicy.decide(battery(50, charging: true), config, &state).light == 4 && BatteryPolicy.decide(battery(80), config, &state).light == 3, "light is orange while charging, green when done")
}
