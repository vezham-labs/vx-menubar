import Darwin
import Foundation
import IOKit
import IOKit.ps

// vx-bot/NOTE: One sampler lives on the menu bar worker. Never open thermal
// services or poll a device unless the corresponding reading is selected.
struct PulseMenuSampler {
  private let fields: Set<PulseMetric>
  let interval: Int
  private var last: (Double, Double)?
  private var sample = PulseMenuSample()
  private lazy var thermometer = PulseThermometer()

  init(metrics: [PulseMetric] = [], animateIcon: Bool = false) {
    var selected = Set(PulseMetric.selected(metrics))
    if animateIcon { selected.insert(.processor) }
    fields = selected
    interval = selected.map(\.interval).min() ?? 1
  }

  func due(_ field: PulseMetric, at tick: Int) -> Bool {
    fields.contains(field) && tick.isMultiple(of: field.interval)
  }

  mutating func sample(at tick: Int) -> PulseMenuSample {
    if due(.processor, at: tick) { sample.cpu = cpuLoad() }
    if due(.memory, at: tick) { sample.memory = Self.memoryUsed() }
    if due(.swap, at: tick) { sample.swap = Self.read("vm.swapusage", into: xsw_usage())?.xsu_used }
    if due(.pressure, at: tick) {
      sample.pressure = Self.read("kern.memorystatus_vm_pressure_level", into: Int32())
    }
    if due(.gpu, at: tick) { sample.gpu = PulseSampler.gpuUsage() }
    if due(.temperature, at: tick) {
      sample.temperature = thermometer?.readDie() ?? thermometer?.read()
    }
    if due(.fanSpeed, at: tick) { sample.fanRPM = PulseSMC.fastestFan() }
    if due(.systemPower, at: tick) { sample.systemWatts = PulseSensors.systemPower() }
    if due(.disk, at: tick) || due(.usedDisk, at: tick) {
      let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [
        .volumeAvailableCapacityKey, .volumeTotalCapacityKey,
      ])
      sample.disk = values?.volumeAvailableCapacity.flatMap { UInt64(exactly: $0) }
      sample.usedDisk = Self.usedSpace(
        total: values?.volumeTotalCapacity, free: values?.volumeAvailableCapacity)
    }
    if due(.batteryTime, at: tick) { sample.batteryTime = Self.batteryTime() }
    if due(.accessory, at: tick) {
      sample.accessory = PulseAlertReader.batteryLevels()?.values.min()
    }
    if due(.battery, at: tick) || due(.watts, at: tick) || due(.charging, at: tick)
      || due(.chargingPower, at: tick)
    {
      updateBattery()
    }
    return sample
  }

  static func usedSpace(total: Int?, free: Int?) -> UInt64? {
    guard let total, total > 0, let free, (0...total).contains(free) else { return nil }
    return UInt64(total - free)
  }

  static func batteryTime() -> String? {
    guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
      let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
    else { return nil }
    for source in list {
      guard
        let keys = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue()
          as? [String: Any],
        keys[kIOPSTypeKey] as? String == kIOPSInternalBatteryType
      else { continue }
      return batteryTime(in: keys)
    }
    return nil
  }

  static func batteryTime(in keys: [String: Any]) -> String? {
    guard let charging = keys[kIOPSIsChargingKey] as? Bool,
      charging || keys[kIOPSPowerSourceStateKey] as? String == kIOPSBatteryPowerValue,
      let minutes = keys[charging ? kIOPSTimeToFullChargeKey : kIOPSTimeToEmptyKey] as? Int,
      (1..<6000).contains(minutes)
    else { return nil }
    let estimate = String(format: "%d:%02d", minutes / 60, minutes % 60)
    return charging ? "Full in " + estimate : estimate + " left"
  }

  static func read<T: BitwiseCopyable>(_ name: String, into value: T) -> T? {
    var value = value
    var bytes = MemoryLayout<T>.size
    guard sysctlbyname(name, &value, &bytes, nil, 0) == 0, bytes == MemoryLayout<T>.size else {
      return nil
    }
    return value
  }

  private mutating func updateBattery() {
    sample.battery = nil
    sample.watts = nil
    sample.chargingPower = nil
    sample.charging = nil
    let service = IOServiceGetMatchingService(
      kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
    guard service != IO_OBJECT_NULL else { return }
    defer { IOObjectRelease(service) }
    func value(_ key: String) -> NSNumber? {
      IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?
        .takeRetainedValue() as? NSNumber
    }
    if fields.contains(.battery), let level = value("CurrentCapacity")?.intValue,
      (0...100).contains(level)
    {
      sample.battery = level
    }
    if fields.contains(.watts) || fields.contains(.chargingPower) {
      var sensors = PulseSensors()
      sensors.updateBattery(
        millivolts: value("Voltage"), milliamps: value("InstantAmperage") ?? value("Amperage"),
        milliwatts: nil)
      if let v = sensors.batteryVolts, let a = sensors.batteryAmps {
        sample.watts = abs(v * a)
        if fields.contains(.chargingPower), let charging = value("IsCharging")?.boolValue {
          sample.chargingPower = charging ? max(0, v * a) : 0
        }
      }
    }
    if fields.contains(.charging), let plugged = value("ExternalConnected")?.boolValue,
      let charging = value("IsCharging")?.boolValue
    {
      sample.charging = charging ? "Charging" : plugged ? "Plugged in" : "On battery"
    }
  }

  private mutating func cpuLoad() -> Double? {
    let host = mach_host_self()
    defer { mach_port_deallocate(mach_task_self_, host) }
    var cpu = host_cpu_load_info()
    var size = mach_msg_type_number_t(
      MemoryLayout.size(ofValue: cpu) / MemoryLayout<integer_t>.size)
    let capacity = Int(size)
    let ok = withUnsafeMutablePointer(to: &cpu) {
      $0.withMemoryRebound(to: integer_t.self, capacity: capacity) {
        host_statistics(host, HOST_CPU_LOAD_INFO, $0, &size)
      }
    }
    var load: Double?
    if ok == KERN_SUCCESS {
      let ticks = cpu.cpu_ticks
      load = update(
        busy: Double(ticks.0) + Double(ticks.1) + Double(ticks.3), idle: Double(ticks.2))
    }
    return load
  }

  private static func memoryUsed() -> Double? {
    let host = mach_host_self()
    defer { mach_port_deallocate(mach_task_self_, host) }
    var memory = vm_statistics64()
    var length = mach_msg_type_number_t(
      MemoryLayout.size(ofValue: memory) / MemoryLayout<integer_t>.size)
    let count = Int(length)
    let result = withUnsafeMutablePointer(to: &memory) {
      $0.withMemoryRebound(to: integer_t.self, capacity: count) {
        host_statistics64(host, HOST_VM_INFO64, $0, &length)
      }
    }
    let used =
      Double(memory.active_count) + Double(memory.wire_count) + Double(memory.compressor_page_count)
    let percent =
      used * Double(getpagesize()) * 100 / Double(ProcessInfo.processInfo.physicalMemory)
    return result == KERN_SUCCESS ? min(percent, 100) : nil
  }

  mutating func update(busy: Double, idle: Double) -> Double? {
    defer { last = (busy, idle) }
    guard let (b, i) = last, busy >= b, idle >= i else { return nil }
    let total = busy - b + idle - i
    guard total > 0 else { return nil }
    return 100 * (busy - b) / total
  }
}
