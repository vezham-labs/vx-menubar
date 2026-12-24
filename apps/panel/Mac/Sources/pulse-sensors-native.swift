import Foundation
import IOKit
import IOKit.hidsystem

// vx-bot/NOTE: macOS exposes neither die temperatures nor performance-state
// counters in the public SDK. Keep all optional, read-only entry points here.
private func symbol<T>(
  _ name: String, as type: T.Type,
  in handle: UnsafeMutableRawPointer? = UnsafeMutableRawPointer(bitPattern: -2)
) -> T? {
  guard let handle, let address = dlsym(handle, name) else { return nil }
  return unsafeBitCast(address, to: type)
}

struct PulseThermometer {
  private static let create = symbol(
    "IOHIDEventSystemClientCreate",
    as: (@convention(c) (CFAllocator?) -> Unmanaged<IOHIDEventSystemClient>?).self)
  private static let match = symbol(
    "IOHIDEventSystemClientSetMatching",
    as: (@convention(c) (IOHIDEventSystemClient, CFDictionary) -> Void).self)
  private static let event = symbol(
    "IOHIDServiceClientCopyEvent",
    as: (@convention(c) (IOHIDServiceClient, UInt32, CFTypeRef?, UInt32) -> Unmanaged<CFTypeRef>?)
      .self)
  private static let value = symbol(
    "IOHIDEventGetFloatValue",
    as: (@convention(c) (CFTypeRef, UInt32) -> Double).self)

  private let client: IOHIDEventSystemClient
  private let sensors: [IOHIDServiceClient]
  private let gpuSensors: [IOHIDServiceClient]
  private let dieSensors: [IOHIDServiceClient]

  static func isDieSensor(_ name: String) -> Bool {
    name.wholeMatch(of: /PMU2? tdie[0-9]+/) != nil
  }

  init?() {
    guard let client = Self.create?(kCFAllocatorDefault)?.takeRetainedValue(),
      let match = Self.match
    else { return nil }
    match(client, ["PrimaryUsagePage": 0xff00, "PrimaryUsage": 5] as CFDictionary)
    guard let services = IOHIDEventSystemClientCopyServices(client) as? [IOHIDServiceClient] else {
      return nil
    }
    self.client = client
    var cpu = [IOHIDServiceClient]()
    var gpu = [IOHIDServiceClient]()
    var die = [IOHIDServiceClient]()
    for service in services {
      guard let name = IOHIDServiceClientCopyProperty(service, "Product" as CFString) as? String
      else { continue }
      if name.hasPrefix("eACC MTR Temp Sensor") || name.hasPrefix("pACC MTR Temp Sensor") {
        cpu.append(service)
      } else if name.hasPrefix("GPU MTR Temp Sensor") {
        gpu.append(service)
      } else if Self.isDieSensor(name) {
        die.append(service)
      }
    }
    sensors = cpu
    gpuSensors = gpu
    dieSensors = die
  }

  func read() -> Double? { average(sensors) }
  func readGPU() -> Double? { average(gpuSensors) }

  private func average(_ sensors: [IOHIDServiceClient]) -> Double? {
    let degrees = readings(sensors)
    return degrees.isEmpty ? nil : degrees.reduce(0, +) / Double(degrees.count)
  }

  // vx-bot/NOTE: Keep the PMU die reading separate from the CPU core mean
  // that feeds health scoring. Ignore calibration and device channels.
  func readDie() -> Double? { readings(dieSensors).max() }

  private func readings(_ sensors: [IOHIDServiceClient]) -> [Double] {
    guard let event = Self.event, let value = Self.value else { return [] }
    let temperature: UInt32 = 15
    return sensors.compactMap { sensor -> Double? in
      guard let sample = event(sensor, temperature, nil, 0)?.takeRetainedValue() else { return nil }
      let celsius = value(sample, temperature << 16)
      return (1...130).contains(celsius) ? celsius : nil
    }
  }
}

struct PulseEnergyReport {
  private typealias Label = @convention(c) (CFDictionary) -> Unmanaged<CFString>?
  private typealias Counter = @convention(c) (CFDictionary, Int32) -> Int64
  private typealias Channels =
    @convention(c) (CFString, CFString?, UInt64, UInt64, UInt64) -> Unmanaged<CFMutableDictionary>?
  private typealias Subscribe =
    @convention(c) (
      CFTypeRef?, CFMutableDictionary, UnsafeMutablePointer<Unmanaged<CFMutableDictionary>?>?,
      UInt64, CFTypeRef?
    ) -> Unmanaged<CFTypeRef>?
  private typealias Samples =
    @convention(c) (CFTypeRef, CFMutableDictionary, CFTypeRef?) -> Unmanaged<CFDictionary>?

  // vx-bot/NOTE: This immutable library handle must outlive the resolved C functions.
  nonisolated(unsafe) private static let library = dlopen(
    "/usr/lib/libIOReport.dylib", RTLD_LAZY | RTLD_LOCAL)
  private static let channels = symbol(
    "IOReportCopyChannelsInGroup", as: Channels.self, in: library)
  private static let subscribe = symbol(
    "IOReportCreateSubscription", as: Subscribe.self, in: library)
  private static let samples = symbol("IOReportCreateSamples", as: Samples.self, in: library)
  private static let name = symbol("IOReportChannelGetChannelName", as: Label.self, in: library)
  private static let unit = symbol("IOReportChannelGetUnitLabel", as: Label.self, in: library)
  private static let energy = symbol("IOReportSimpleGetIntegerValue", as: Counter.self, in: library)
  private static let count = symbol(
    "IOReportStateGetCount", as: (@convention(c) (CFDictionary) -> Int32).self, in: library)
  private static let state = symbol(
    "IOReportStateGetNameForIndex",
    as: (@convention(c) (CFDictionary, Int32) -> Unmanaged<CFString>?).self, in: library)
  private static let ticks = symbol("IOReportStateGetResidency", as: Counter.self, in: library)

  private struct Subscription {
    let handle: CFTypeRef
    let channels: CFMutableDictionary

    init?(_ group: String, _ subgroup: String? = nil) {
      guard
        let requested = PulseEnergyReport.channels?(
          group as CFString, subgroup as CFString?, 0, 0, 0)?.takeRetainedValue()
      else { return nil }
      var selected: Unmanaged<CFMutableDictionary>?
      let handle = PulseEnergyReport.subscribe?(nil, requested, &selected, 0, nil)?
        .takeRetainedValue()
      channels = selected?.takeRetainedValue() ?? requested
      guard let handle else { return nil }
      self.handle = handle
    }

    func read() -> [CFDictionary] {
      guard let snapshot = PulseEnergyReport.samples?(handle, channels, nil)?.takeRetainedValue()
      else { return [] }
      return (snapshot as NSDictionary)["IOReportChannels"] as? [CFDictionary] ?? []
    }
  }

  private let cpu = Subscription("CPU Stats", "CPU Core Performance States")
  private let gpu = Subscription("Energy Model")
  private let chip = Subscription("PMP", "Energy Counters")
  private let gpuStates = Subscription("GPU Stats", "GPU Performance States")
  private let graphics: [Double]
  private let efficiency: [Double]
  private let performance: [Double]

  init() {
    let manager = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceNameMatching("pmgr"))
    defer { if manager != IO_OBJECT_NULL { IOObjectRelease(manager) } }
    func clocks(_ key: String, graphics: Bool = false) -> [Double] {
      guard manager != IO_OBJECT_NULL,
        let data = IORegistryEntryCreateCFProperty(
          manager, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Data
      else { return [] }
      return graphics ? Self.graphicsFrequencies(data) : Self.frequencies(data)
    }
    efficiency = clocks("voltage-states1-sram")
    performance = clocks("voltage-states5-sram")
    graphics = clocks("voltage-states9", graphics: true)
  }

  static func graphicsFrequencies(_ table: Data) -> [Double] {
    // vx-bot/NOTE: The first GPU record is OFF. Every active P-state must have a clock.
    guard table.count >= 16, table.prefix(4).allSatisfy({ $0 == 0 }) else { return [] }
    return frequencies(Data(table.dropFirst(8)))
  }

  static func frequencies(_ table: Data) -> [Double] {
    // vx-bot/NOTE: Apple Silicon voltage states contain alternating frequency and voltage words.
    guard table.count.isMultiple(of: 8), table.count <= 512 else { return [] }
    var clocks = [Double]()
    for offset in stride(from: 0, to: table.count, by: 8) {
      let raw = table.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self) }
      let value = Double(UInt32(littleEndian: raw))
      let ghz = value / (value < 10_000_000 ? 1e6 : 1e9)
      guard (0.1...10).contains(ghz), ghz > (clocks.last ?? 0) else { return [] }
      clocks.append(ghz)
    }
    return clocks
  }

  func read() -> PulseCounters {
    var result = PulseCounters()
    guard let name = Self.name else { return result }
    for item in cpu?.read() ?? [] {
      guard let core = name(item)?.takeUnretainedValue() as String? else { continue }
      if core.hasPrefix("ECPU") {
        Self.add(item, clocks: efficiency, to: &result.efficiency)
      } else if core.hasPrefix("PCPU") {
        Self.add(item, clocks: performance, to: &result.performance)
      }
    }
    for item in gpuStates?.read() ?? [] {
      guard name(item)?.takeUnretainedValue() as String? == "GPUPH",
        let count = Self.count?(item), (2...64).contains(count),
        let state = Self.state, let ticks = Self.ticks,
        state(item, 0)?.takeUnretainedValue() as String? == "OFF"
      else { continue }
      let states = (1..<count).map { index -> Int64 in
        guard state(item, index)?.takeUnretainedValue() as String? == "P\(index)" else { return -1 }
        return ticks(item, index)
      }
      result.graphics = Self.graphicsResidency(clocks: graphics, states: states)
      break
    }
    // vx-bot/NOTE: Use the aggregate counters only. Per-frequency channels overlap these totals.
    func reading(_ label: String, in channels: [CFDictionary]) -> Double? {
      var match: CFDictionary?
      for item in channels where name(item)?.takeUnretainedValue() as String? == label {
        guard match == nil else { return nil }
        match = item
      }
      guard let match, let unit = Self.unit?(match)?.takeUnretainedValue() as String?,
        let energy = Self.energy?(match, 0)
      else { return nil }
      return Self.joules(energy, unit: unit)
    }
    result.gpuJoules = reading("GPU Energy", in: gpu?.read() ?? [])
    let counters = chip?.read() ?? []
    result.aneJoules = reading("ANE", in: counters)
    result.dramJoules = reading("DRAM", in: counters)
    return result
  }

  static func graphicsResidency(clocks: [Double], states: [Int64]) -> [Double: Double] {
    // vx-bot/NOTE: GPUPH can reserve additional P-states with zero residency.
    guard !clocks.isEmpty, states.count >= clocks.count, states.allSatisfy({ $0 >= 0 }),
      states.dropFirst(clocks.count).allSatisfy({ $0 == 0 })
    else { return [:] }
    return Dictionary(uniqueKeysWithValues: zip(clocks, states.map(Double.init)))
  }

  static func joules(_ energy: Int64, unit: String) -> Double? {
    guard energy >= 0 else { return nil }
    switch unit {
    case "nJ": return Double(energy) / 1e9
    case "uJ", "µJ", "μJ": return Double(energy) / 1e6
    case "mJ": return Double(energy) / 1e3
    case "J": return Double(energy)
    default: return nil
    }
  }

  private static func add(_ item: CFDictionary, clocks: [Double], to ticks: inout [Double: Double])
  {
    guard !clocks.isEmpty, let count = count?(item), count == clocks.count + 1,
      let state, let residency = Self.ticks
    else { return }
    // vx-bot/NOTE: State zero is idle. V0, V1, … index the SoC's voltage table.
    var values = [Double]()
    for index in 1..<count {
      guard let label = state(item, index)?.takeUnretainedValue() as String?,
        label.hasPrefix("V\(index - 1)P")
      else { return }
      let value = residency(item, index)
      guard value >= 0 else { return }
      values.append(Double(value))
    }
    for (clock, value) in zip(clocks, values) {
      ticks[clock, default: 0] += value
    }
  }
}
