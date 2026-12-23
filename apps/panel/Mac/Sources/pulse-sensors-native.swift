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

  init?() {
    guard let client = Self.create?(kCFAllocatorDefault)?.takeRetainedValue(),
      let match = Self.match
    else { return nil }
    match(client, ["PrimaryUsagePage": 0xff00, "PrimaryUsage": 5] as CFDictionary)
    guard let services = IOHIDEventSystemClientCopyServices(client) as? [IOHIDServiceClient] else {
      return nil
    }
    self.client = client
    sensors = services.filter {
      guard let name = IOHIDServiceClientCopyProperty($0, "Product" as CFString) as? String else {
        return false
      }
      return name.hasPrefix("eACC MTR Temp Sensor") || name.hasPrefix("pACC MTR Temp Sensor")
    }
  }

  func read() -> Double? {
    guard let event = Self.event, let value = Self.value else { return nil }
    let temperature: UInt32 = 15
    let degrees = sensors.compactMap { sensor -> Double? in
      guard let sample = event(sensor, temperature, nil, 0)?.takeRetainedValue() else { return nil }
      let celsius = value(sample, temperature << 16)
      return (1...130).contains(celsius) ? celsius : nil
    }
    return degrees.isEmpty ? nil : degrees.reduce(0, +) / Double(degrees.count)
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
  private let efficiency: [Double]
  private let performance: [Double]

  init() {
    let manager = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceNameMatching("pmgr"))
    defer { if manager != IO_OBJECT_NULL { IOObjectRelease(manager) } }
    func clocks(_ key: String) -> [Double] {
      guard manager != IO_OBJECT_NULL,
        let data = IORegistryEntryCreateCFProperty(
          manager, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Data
      else { return [] }
      return Self.frequencies(data)
    }
    efficiency = clocks("voltage-states1-sram")
    performance = clocks("voltage-states5-sram")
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
    for item in gpu?.read() ?? [] {
      guard name(item)?.takeUnretainedValue() as String? == "GPU Energy",
        let unit = Self.unit?(item)?.takeUnretainedValue() as String?,
        let energy = Self.energy?(item, 0)
      else { continue }
      result.gpuJoules = Self.joules(energy, unit: unit)
      break
    }
    return result
  }

  static func joules(_ energy: Int64, unit: String) -> Double? {
    guard energy >= 0 else { return nil }
    switch unit {
    case "nJ": return Double(energy) / 1e9
    case "uJ": return Double(energy) / 1e6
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
