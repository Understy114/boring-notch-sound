import Foundation

struct BatterySnapshot: Codable {
    var reading: BatteryReading?
    var status: BatteryStatus?
    var config: BatteryConfig?
}
