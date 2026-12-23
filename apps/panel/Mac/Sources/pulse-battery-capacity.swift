import Foundation

// vx-bot/NOTE: IOPS reports charge and its scale. Only the power report gives
// the calibrated maximum capacity shown in Battery Health on this Mac.
enum PulseBatteryCapacity {
  private static let report = PulseSystemReport<Int>(.power, interval: .seconds(3600), parse: parse)
  static func current() -> Int? { report.current() }

  static func parse(_ data: Data) -> Int? {
    struct Entry: Decodable {
      struct Health: Decodable {
        let capacity: String?
        enum CodingKeys: String, CodingKey {
          case capacity = "sppower_battery_health_maximum_capacity"
        }
      }
      let health: Health?
      enum CodingKeys: String, CodingKey {
        case health = "sppower_battery_health_info"
      }
    }
    guard let report = try? JSONDecoder().decode([String: [Entry]].self, from: data),
      let percent = report["SPPowerDataType"]?.compactMap({ $0.health?.capacity }).first,
      percent.wholeMatch(of: /[0-9]{1,3}%/) != nil,
      let value = Int(percent.dropLast()), (1...100).contains(value)
    else { return nil }
    return value
  }
}
