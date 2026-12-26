import AppIntents

private struct BatteryHelperMissing: Error, CustomLocalizedStringResourceConvertible {
    var localizedStringResource: LocalizedStringResource { "The battery helper isn't running." }
}

struct SetChargeLimitIntent: AppIntent {
    static var title: LocalizedStringResource = "Set Charge Limit"
    static var description = IntentDescription("Sets the level your Mac charges to.")
    @Parameter(title: "Limit", default: 80, inclusiveRange: (20, 100)) var limit: Int

    func perform() async throws -> some IntentResult {
        guard await BatteryManager.shared.updateNow({ $0.limit = limit; $0.limitSet = UUID() }) else { throw BatteryHelperMissing() }
        return .result()
    }
}

struct TopUpIntent: AppIntent {
    static var title: LocalizedStringResource = "Top Up Battery"
    static var description = IntentDescription("Charges to 100% once.")

    func perform() async throws -> some IntentResult {
        guard await BatteryManager.shared.updateNow({ $0.command = .init(action: .topUp) }) else { throw BatteryHelperMissing() }
        return .result()
    }
}

struct DrainBatteryIntent: AppIntent {
    static var title: LocalizedStringResource = "Drain Battery to Limit"
    static var description = IntentDescription("Runs your Mac from the battery until it reaches the charge limit.")

    func perform() async throws -> some IntentResult {
        guard await BatteryManager.shared.updateNow({ $0.command = .init(action: .discharge) }) else { throw BatteryHelperMissing() }
        return .result()
    }
}

struct CalibrateBatteryIntent: AppIntent {
    static var title: LocalizedStringResource = "Calibrate Battery"
    static var description = IntentDescription("Charges fully, drains, then charges fully again.")

    func perform() async throws -> some IntentResult {
        guard await BatteryManager.shared.updateNow({ $0.command = .init(action: .calibrate) }) else { throw BatteryHelperMissing() }
        return .result()
    }
}
