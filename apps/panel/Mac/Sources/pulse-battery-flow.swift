import Foundation

// vx-bot/NOTE: The power controller samples battery flow separately from the
// pack's instantaneous voltage and current. Adapter rating is a limit, not input.
struct PulseBatteryFlow: Sendable {
  let batteryWatts: Double?
  let adapterWatts: Double?

  init(telemetry: [String: Any]?, onAC: Bool) {
    func reading(_ key: String) -> Double? {
      guard let number = telemetry?[key] as? NSNumber,
        CFGetTypeID(number) != CFBooleanGetTypeID()
      else { return nil }
      // Discharge can arrive as unsigned, two's-complement milliwatts.
      guard
        let value = Int64(exactly: number) ?? UInt64(exactly: number).map(Int64.init(bitPattern:)),
        (-1_000_000...1_000_000).contains(value)
      else { return nil }
      return Double(value) / 1000
    }

    batteryWatts = reading("BatteryPower")
    guard onAC else {
      adapterWatts = nil
      return
    }
    if let watts = reading("SystemPowerIn"), watts > 0 {
      adapterWatts = watts
    } else if let volts = reading("SystemVoltageIn"), let amps = reading("SystemCurrentIn"),
      volts > 0, volts < 100, amps > 0, amps < 100, volts * amps <= 1000
    {
      adapterWatts = volts * amps
    } else {
      adapterWatts = nil
    }
  }
}

// vx-bot/NOTE: The graph follows the measured supply. Never plot a rated
// adapter capacity or connect two different power sources with a line.
struct PulseSupplyPower: Sendable {
  enum Source: String, Sendable {
    case adapter = "from adapter"
    case battery = "from battery"
    case system = "system load"
  }

  let source: Source
  let watts: Double
  var label: String { String(format: "%.1f W ", watts) + source.rawValue }

  init?(status: String?, input: Double?, pack: Double?, system: Double?) {
    switch status?.lowercased() {
    case "discharging":
      guard let pack, pack.isFinite, pack >= 0 else { return nil }
      source = .battery
      watts = pack
    case "ac", "ac attached", "charging", "charged":
      if let input, input.isFinite, input > 0 {
        source = .adapter
        watts = input
      } else if let system, system.isFinite, system > 0 {
        source = .system
        watts = system
      } else {
        return nil
      }
    default: return nil
    }
  }
}
