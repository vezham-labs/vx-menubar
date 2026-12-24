import Foundation
import IOKit
import IOKit.ps
import Synchronization

struct PulseSensors: Sendable {
  var cpuTemperature: Double?
  var dieTemperature: Double?
  var gpuTemperature: Double?
  var battery: PulseNativeBattery?
  var efficiencyGHz: Double?
  var performanceGHz: Double?
  var gpuWatts: Double?
  var aneWatts: Double?
  var dramWatts: Double?
  var gpuGHz: Double?
  var memory: PulseMemoryUsage?
  var batteryVolts: Double?
  var batteryAmps: Double?
  var systemWatts: Double?
  var adapterWatts: Int?
  var chargeLimit: Int?

  static func systemPower() -> Double? {
    let service = IOServiceGetMatchingService(
      kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
    guard service != IO_OBJECT_NULL else { return PulseSMC.systemPower() }
    defer { IOObjectRelease(service) }
    let telemetry =
      IORegistryEntryCreateCFProperty(
        service, "PowerTelemetryData" as CFString, kCFAllocatorDefault, 0
      )?.takeRetainedValue() as? [String: Any]
    return systemPower(milliwatts: telemetry?["SystemLoad"] as? NSNumber) ?? PulseSMC.systemPower()
  }

  static func systemPower(milliwatts: NSNumber?) -> Double? {
    milliwatts.map { $0.doubleValue / 1000 }.flatMap {
      (0...1000).contains($0) ? $0 : nil
    }
  }

  mutating func updateBattery(millivolts: NSNumber?, milliamps: NSNumber?, milliwatts: NSNumber?) {
    // vx-bot/NOTE: On discharge the registry can wrap negative mA as an unsigned integer.
    batteryVolts = millivolts.map { $0.doubleValue / 1000 }.flatMap {
      $0 > 0 && $0 < 100 ? $0 : nil
    }
    batteryAmps = milliamps.map { Double($0.int32Value) / 1000 }.flatMap {
      abs($0) < 100 ? $0 : nil
    }
    systemWatts = Self.systemPower(milliwatts: milliwatts)
  }
}

struct PulseSensorReader: Sendable {
  private var source: Source?
  private var previous: PulseCounters?

  mutating func sample() -> PulseSensors {
    // vx-bot/NOTE: Open the sensor clients on the sampling actor, never at view creation.
    if source == nil { source = Source() }
    var result = PulseSensors(memory: PulseMemoryUsage.sample())
    if let source {
      let current = source.read(&result)
      if let previous { current.apply(since: previous, to: &result) }
      previous = current
    }
    let battery = IOServiceGetMatchingService(
      kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
    guard battery != IO_OBJECT_NULL else {
      result.systemWatts = PulseSMC.systemPower()
      return result
    }
    defer { IOObjectRelease(battery) }
    func value(_ name: String) -> Any? {
      IORegistryEntryCreateCFProperty(battery, name as CFString, kCFAllocatorDefault, 0)?
        .takeRetainedValue()
    }
    if let adapter = IOPSCopyExternalPowerAdapterDetails()?.takeRetainedValue() as? [String: Any],
      let watts = adapter[kIOPSPowerAdapterWattsKey] as? Int, (1...1000).contains(watts)
    {
      result.adapterWatts = watts
    }
    result.chargeLimit = PulseChargeLimit.read()
    let telemetry = value("PowerTelemetryData") as? [String: Any]
    result.battery = PulseNativeBattery.sample(value: value, telemetry: telemetry)
    result.updateBattery(
      millivolts: value("Voltage") as? NSNumber,
      milliamps: (value("InstantAmperage") ?? value("Amperage")) as? NSNumber,
      milliwatts: telemetry?["SystemLoad"] as? NSNumber)
    if result.systemWatts == nil { result.systemWatts = PulseSMC.systemPower() }
    return result
  }

  private final class Source: Sendable {
    private let clients = Mutex((PulseThermometer(), PulseEnergyReport()))

    func read(_ result: inout PulseSensors) -> PulseCounters {
      clients.withLock { pair in
        result.cpuTemperature = pair.0?.read()
        result.dieTemperature = pair.0?.readDie()
        result.gpuTemperature = pair.0?.readGPU()
        return pair.1.read()
      }
    }
  }
}

struct PulseCounters: Sendable {
  var time: ContinuousClock.Instant = .now
  var efficiency = [Double: Double]()
  var performance = [Double: Double]()
  var gpuJoules: Double?
  var aneJoules: Double?
  var dramJoules: Double?
  var graphics = [Double: Double]()

  func apply(since old: Self, to result: inout PulseSensors) {
    let elapsed = old.time.duration(to: time)
    guard elapsed > .zero, elapsed <= .seconds(6) else { return }
    result.efficiencyGHz = Self.average(efficiency, since: old.efficiency)
    result.performanceGHz = Self.average(performance, since: old.performance)
    result.gpuGHz = Self.average(graphics, since: old.graphics)
    func watts(_ current: Double?, _ previous: Double?) -> Double? {
      guard let current, let previous, current.isFinite, previous >= 0, current >= previous else {
        return nil
      }
      return (current - previous) / (elapsed / .seconds(1))
    }
    result.gpuWatts = watts(gpuJoules, old.gpuJoules)
    result.aneWatts = watts(aneJoules, old.aneJoules)
    result.dramWatts = watts(dramJoules, old.dramJoules)
  }

  // vx-bot/NOTE: Weight each active clock by residency across all cores in that tier.
  private static func average(_ ticks: [Double: Double], since old: [Double: Double]) -> Double? {
    guard ticks.count == old.count else { return nil }
    var total = 0.0
    var weighted = 0.0
    for (ghz, count) in ticks {
      guard let start = old[ghz], count >= start else { return nil }
      total += count - start
      weighted += (count - start) * ghz
    }
    return total > 0 ? weighted / total : nil
  }
}
