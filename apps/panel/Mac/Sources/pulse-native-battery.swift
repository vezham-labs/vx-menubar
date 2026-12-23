import Foundation
import IOKit
import IOKit.ps

struct PulseNativeBattery: Sendable {
  let info: PulseSnapshot.Battery
  let temperature: Double?
  let flow: PulseBatteryFlow

  static func sample(value: (String) -> Any?, telemetry: [String: Any]?) -> Self? {
    guard let details = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
      let sources = IOPSCopyPowerSourcesList(details)?.takeRetainedValue() as? [CFTypeRef]
    else { return nil }
    for source in sources {
      guard
        let keys = IOPSGetPowerSourceDescription(details, source)?.takeUnretainedValue()
          as? [String: Any], keys[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
        keys[kIOPSIsPresentKey] as? Bool != false
      else { continue }
      let data = value("BatteryData") as? [String: Any]
      let temperature = centidegrees(
        direct: value("Temperature") as? Double, battery: data, pack: packData())
      let report = PulseBatteryCapacity.current()
      return Self(
        keys: keys, data: data,
        cycles: value("CycleCount") as? Int, centidegrees: temperature,
        reportedCapacity: report?.capacity, reportedCondition: report?.condition,
        telemetry: telemetry)
    }
    return nil
  }

  // vx-bot/NOTE: Some Macs publish live temperature only on the battery pack.
  // Do not substitute its lifetime average or temperature at last shutdown.
  private static func packData() -> [String: Any]? {
    let pack = IOServiceGetMatchingService(
      kIOMainPortDefault, IOServiceMatching("AppleSmartBatteryPack"))
    guard pack != IO_OBJECT_NULL else { return nil }
    defer { IOObjectRelease(pack) }
    return IORegistryEntryCreateCFProperty(pack, "BatteryData" as CFString, kCFAllocatorDefault, 0)?
      .takeRetainedValue() as? [String: Any]
  }

  static func centidegrees(
    direct: Double?, battery: [String: Any]?, pack: @autoclosure () -> [String: Any]?
  ) -> Double? {
    func valid(_ value: Double?) -> Double? {
      value.flatMap { (100...10000).contains($0) ? $0 : nil }
    }
    return valid(direct) ?? valid(battery?["Temperature"] as? Double)
      ?? valid(pack()?["Temperature"] as? Double)
  }

  init?(
    keys: [String: Any], data: [String: Any]?, cycles: Int?, centidegrees: Double?,
    reportedCapacity: Int? = nil, reportedCondition: String? = nil, telemetry: [String: Any]? = nil
  ) {
    guard let current = keys[kIOPSCurrentCapacityKey] as? Double,
      let maximum = keys[kIOPSMaxCapacityKey] as? Double, maximum > 0,
      (0...maximum).contains(current)
    else { return nil }
    let charging = keys[kIOPSIsChargingKey] as? Bool == true
    let discharging = keys[kIOPSPowerSourceStateKey] as? String == kIOPSBatteryPowerValue
    let status: String?
    if charging {
      status = "charging"
    } else if discharging {
      status = "discharging"
    } else if keys[kIOPSIsChargedKey] as? Bool == true {
      status = "charged"
    } else if keys[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue {
      status = "ac"
    } else {
      status = nil
    }

    var estimate: String?
    if charging || discharging,
      let minutes = keys[charging ? kIOPSTimeToFullChargeKey : kIOPSTimeToEmptyKey] as? Int,
      (1..<6000).contains(minutes)
    {
      estimate = String(format: "%d:%02d", minutes / 60, minutes % 60)
    }

    // vx-bot/NOTE: Estimate battery wear from nominal versus design capacity.
    // IOPS Max Capacity is the scale of the current charge, not battery health.
    var capacity = reportedCapacity
    if capacity == nil, let design = data?["DesignCapacity"] as? Double,
      let nominal = data?["NominalChargeCapacity"] as? Double,
      design > 0, nominal > 0, design.isFinite, nominal.isFinite
    {
      capacity = Int(min(100, 100 * nominal / design).rounded())
    }
    flow = PulseBatteryFlow(
      telemetry: telemetry, onAC: keys[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue)
    let condition =
      PulseBatteryCapacity.condition(keys[kIOPSBatteryHealthConditionKey] as? String)
      ?? reportedCondition ?? PulseBatteryCapacity.condition(keys[kIOPSBatteryHealthKey] as? String)
    info = .init(
      percent: current * 100 / maximum, status: status,
      timeLeft: estimate, cycleCount: cycles.flatMap { $0 >= 0 ? $0 : nil },
      capacity: capacity, health: condition,
      capacityIsEstimate: reportedCapacity == nil && capacity != nil)
    temperature = centidegrees.flatMap { (100...10000).contains($0) ? $0 / 100 : nil }
  }
}
