import Foundation
import IOKit.ps

// vx-bot/NOTE: Read the calibrated maximum capacity and service condition together.
// The charge scale and estimated wear alone cannot identify a service condition.
enum PulseBatteryCapacity {
  struct Reading: Sendable {
    let capacity: Int?
    let condition: String?
  }

  private static let report = PulseSystemReport<Reading>(
    .power, interval: .seconds(3600), parse: parse)
  static func current() -> Reading? { report.current() }

  static func condition(_ label: String?) -> String? {
    switch label {
    case kIOPSCheckBatteryValue, "Service Recommended": return "service recommended"
    case kIOPSPermanentFailureValue: return "permanent battery failure"
    case kIOPSGoodValue, "Normal": return "normal"
    case kIOPSFairValue: return "fair"
    case kIOPSPoorValue: return "poor"
    default: return nil
    }
  }

  static func parse(_ data: Data) -> Reading? {
    struct Entry: Decodable {
      struct Health: Decodable {
        let capacity: String?
        let condition: String?
        enum CodingKeys: String, CodingKey {
          case capacity = "sppower_battery_health_maximum_capacity"
          case condition = "sppower_battery_health"
        }
      }
      let health: Health?
      enum CodingKeys: String, CodingKey {
        case health = "sppower_battery_health_info"
      }
    }
    guard let report = try? JSONDecoder().decode([String: [Entry]].self, from: data),
      let health = report["SPPowerDataType"]?.compactMap(\.health).first
    else { return nil }
    var capacity: Int?
    if let percent = health.capacity,
      percent.wholeMatch(of: /[0-9]{1,3}%/) != nil,
      let value = Int(percent.dropLast()), (1...100).contains(value)
    {
      capacity = value
    }
    let condition = condition(health.condition)
    guard capacity != nil || condition != nil else { return nil }
    return Reading(capacity: capacity, condition: condition)
  }
}
