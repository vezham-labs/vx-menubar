import Foundation
import IOKit
import SystemConfiguration

struct PulseSnapshot: Sendable {
  struct Hardware: Sendable {
    let cpuModel: String?
    let totalRam: String?
    let osVersion: String?
    var modelIdentifier: String?
  }
  struct CPU: Sendable {
    let usage: Double?
    let perCore: [Double]?
    let perCoreEstimated: Bool?
    let coreCount: Int?
    let eCoreCount: Int?
    let load1: Double?

    var displayedUsage: Int? {
      guard let usage, (0...100).contains(usage) else { return nil }
      return Int(usage.rounded(.toNearestOrEven))
    }
  }
  struct GPU: Sendable {
    let usage: Double?
    let coreCount: Int?
  }
  struct Memory: Sendable {
    let total: UInt64?
    let used: UInt64?
    let usedPercent: Double?
    let pressure: String?
    let swapUsed: UInt64?
    let swapTotal: UInt64?
  }
  struct Disk: Sendable {
    let mount: String
    let total: UInt64
    let used: UInt64
    var estimate: PulseStorageEstimate?
    var free: UInt64 { total - min(used, total) }
    var available: UInt64 { estimate?.available(total: total, free: free) ?? free }
    var isLowSpace: Bool {
      total > 0 && used <= total && free < 30_000_000_000 && free <= total / 10
    }
    var usageLabel: String? {
      guard total > 0, used <= total else { return nil }
      let percent = Int((100 * Double(used) / Double(total)).rounded())
      return "\(PulseFormat.storage(used)) used · \(percent)%"
    }
  }
  struct IO: Sendable {
    let readRate: Double?
    let writeRate: Double?
  }
  struct Thermal: Sendable {
    let cpuTemp: Double?
    let gpuTemp: Double?
    let batteryTemp: Double?
    let batteryPower: Double?
  }
  struct Battery: Sendable {
    let percent: Double?
    let status: String?
    let timeLeft: String?
    let cycleCount: Int?
    let capacity: Int?
    let health: String?
    var capacityIsEstimate = false
    var stateLabel: String? {
      guard let state = status?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
        !state.isEmpty
      else { return nil }
      switch state {
      case "ac", "ac attached": return "plugged in, not charging"
      case "discharging": return "on battery"
      default: return state
      }
    }

    func estimate(to target: Int?) -> String? {
      guard status?.lowercased() == "charging", let target, (80..<100).contains(target),
        let percent, (0..<Double(target)).contains(percent),
        let timeLeft, timeEstimate != nil
      else { return nil }
      let parts = timeLeft.split(separator: ":")
      guard let hours = Int(parts[0]), hours <= 168, let minutes = Int(parts[1]) else { return nil }
      let remaining = hours * 60 + minutes
      guard remaining > 0 else { return nil }
      let estimate = max(
        1, Int((Double(remaining) * (Double(target) - percent) / (100 - percent)).rounded()))
      return String(format: "%d%% in %d:%02d", target, estimate / 60, estimate % 60)
    }
    var timeEstimate: String? {
      guard let timeLeft, timeLeft.wholeMatch(of: /[0-9]+:[0-5][0-9]/) != nil else { return nil }
      switch status?.lowercased() {
      case "charging": return timeLeft + " to full"
      case "discharging": return timeLeft + " left"
      default: return nil
      }
    }
  }

  let uptime: String?
  let hardware: Hardware?
  var cpu: CPU?
  let gpu: [GPU]?
  let memory: Memory?
  let disks: [Disk]?
  let diskIo: IO?
  let thermal: Thermal?
  let batteries: [Battery]?

  var uptimeMinutes: Int?
  var driveHealth: PulseDriveHealth?

  var startupDisk: Disk? { disks?.first { $0.mount == "/" && $0.total > 0 } }
  var graphics: GPU? { gpu?.first { ($0.usage ?? -1) >= 0 } ?? gpu?.first }
  var temperature: (sensor: String, degrees: Double)? {
    for (label, value) in [
      ("CPU", thermal?.cpuTemp), ("GPU", thermal?.gpuTemp), ("battery", thermal?.batteryTemp),
    ] {
      if let value, value > 0 { return (label, value) }
    }
    return nil
  }

}

struct PulseFrame: Sendable {
  var snapshot: PulseSnapshot
  var health: PulseHealth? { PulseHealth(snapshot) }
  let gpu: Double?
  let speed: NetworkSpeed?
  let connection: String?
  let thermalState: String
  var processes: [PulseProcess]
  let activity: PulseActivity

  var sensors = PulseSensors()
  var lowPower = false

  var temperature: (sensor: String, degrees: Double)? {
    if let die = sensors.dieTemperature, (1...130).contains(die) { return ("PMU die", die) }
    if let degrees = sensors.cpuTemperature, (1...130).contains(degrees) { return ("CPU", degrees) }
    return snapshot.temperature
  }

  var processorTemperature: Double? {
    guard let t = temperature, t.sensor == "PMU die" || t.sensor == "CPU" else { return nil }
    return t.degrees
  }

  // Thermal pressure is a macOS system assessment, independent of the
  // temperature band. Never suppress serious or critical system pressure.
  var temperatureBand: String {
    guard let degrees = processorTemperature, thermalState == "normal" || thermalState == "fair"
    else { return thermalState }
    if degrees > 95 { return "hot" }
    return degrees > 85 ? "warm" : "normal"
  }

  var supplyPower: PulseSupplyPower? {
    let flow = sensors.battery?.flow
    return PulseSupplyPower(
      status: snapshot.batteries?.first?.status, input: flow?.adapterWatts,
      pack: batteryWatts ?? flow?.batteryWatts.map { abs($0) }, system: sensors.systemWatts)
  }

  var batteryWatts: Double? {
    if let volts = sensors.batteryVolts, let amps = sensors.batteryAmps {
      return abs(volts * amps)
    }
    return snapshot.thermal?.batteryPower.map { abs($0) }
  }

  // vx-bot/NOTE: The CPU caption describes sustained demand relative to the
  // number of cores. The percentage and score use the measured CPU ticks.
  static func cpuWorkload(load: Double?, cores: Int) -> String? {
    guard let load, load.isFinite, load >= 0, cores > 0 else { return nil }
    switch load / Double(cores) {
    case ..<0.5: return "idle"
    case ..<1: return "normal"
    case ..<2: return "busy"
    default: return "heavy"
    }
  }

  static func gpuWorkload(_ usage: Double?) -> String? {
    guard let usage, (0...100).contains(usage) else { return nil }
    switch usage {
    case ..<20: return "idle"
    case ..<60: return "normal"
    case ..<80: return "busy"
    default: return "heavy"
    }
  }

  func topProcesses(byCPU: Bool) -> [PulseProcess] {
    Array(PulseProcessOrder(field: byCPU ? .cpu : .memory).rows(processes).prefix(3))
  }
}

struct PulseHistory {
  static let limit = 30
  private(set) var memory = [Double]()
  private(set) var gpu = [Double]()
  private(set) var download = [Double]()
  private(set) var upload = [Double]()

  private(set) var diskLoad = PulseDiskLoad()
  private(set) var cpuLoad = PulseCPUAdvisory()
  private(set) var power = [Double]()
  private(set) var supply = [Double]()
  private var supplySource: PulseSupplyPower.Source?
  private var temperatures = [(ContinuousClock.Instant, Double)]()
  private var sensor: String?
  var peak: Double? { temperatures.map { $0.1 }.max() }

  // Keep only timestamped thermal samples when both views close. The
  // next live frame expires old samples before the dashboard is published.
  mutating func endSession() {
    var fresh = Self()
    fresh.temperatures = temperatures
    fresh.sensor = sensor
    self = fresh
  }

  mutating func append(_ frame: PulseFrame, at time: ContinuousClock.Instant = .now) {
    if let temp = frame.temperature {
      if sensor != temp.sensor { temperatures.removeAll(keepingCapacity: true) }
      sensor = temp.sensor
      temperatures.append((time, temp.degrees))
    }
    temperatures.removeAll { $0.0 > time || $0.0.duration(to: time) >= .seconds(300) }
    diskLoad.append(frame.snapshot.diskIo, at: time)
    cpuLoad.append(frame.snapshot.cpu?.usage, at: time)
    Self.add(frame.batteryWatts, to: &power)
    let input = frame.supplyPower
    if input?.source != supplySource {
      supply.removeAll(keepingCapacity: true)
      supplySource = input?.source
    }
    Self.add(input?.watts, to: &supply)
    Self.add(frame.snapshot.memory?.usedPercent, to: &memory)
    Self.add(frame.gpu, to: &gpu)
    Self.add(frame.speed?.download, to: &download)
    Self.add(frame.speed?.upload, to: &upload)
  }

  private static func add(_ value: Double?, to series: inout [Double]) {
    guard let value, value >= 0 else {
      series.removeAll(keepingCapacity: true)
      return
    }
    if series.count == limit { series.removeFirst() }
    series.append(value)
  }
}

// vx-bot/NOTE: Check routing on every frame. Resolving the localized name
// enumerates all interfaces, so only repeat it periodically on a stable route.
struct PulseInterfaceName {
  private var cached: (device: String, name: String, expires: ContinuousClock.Instant)?

  mutating func name(
    for device: String?, at now: ContinuousClock.Instant = .now, resolve: (String) -> String?
  ) -> String? {
    if let cached, cached.device == device, now < cached.expires { return cached.name }
    cached = nil
    guard let device else { return nil }
    if device.hasPrefix("utun") { return "Tunnel" }
    guard let name = resolve(device), !name.isEmpty else { return device }
    cached = (device, name, now + .seconds(60))
    return name
  }
}

actor PulseSampler {
  private var interfaceName = PulseInterfaceName()
  private var network = NetworkSpeedSampler()
  private var processes = PulseProcesses()
  private var sensors = PulseSensorReader()
  private lazy var cameras = PulseActivity.cameraDiscovery()

  private lazy var native = PulseNativeSampler()

  func readProbe() -> (cpu: PulseSnapshot.CPU, sessions: [PulseProcess]?) {
    let cpu = native.sampleCPU(.sample(includeDrives: false))
    return (cpu, processes.sessionUpdate())
  }

  func read() -> PulseFrame {
    // Read CPU ticks before variable-cost sensor queries shift the sampling window.
    let counters = PulseNativeCounters.sample(includeDrives: true)
    let readings = sensors.sample()
    let snapshot = native.sample(counters: counters, sensors: readings)
    let thermal: String
    switch ProcessInfo.processInfo.thermalState {
    case .nominal: thermal = "normal"
    case .fair: thermal = "fair"
    case .serious: thermal = "serious"
    case .critical: thermal = "critical"
    @unknown default: thermal = "unknown"
    }
    let usage = snapshot.graphics?.usage.flatMap { (0...100).contains($0) ? $0 : nil }
    return PulseFrame(
      snapshot: snapshot, gpu: usage, speed: network.sample(),
      connection: connection(), thermalState: thermal, processes: processes.sample(),
      activity: PulseActivity.read(cameras: cameras), sensors: readings,
      lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled)
  }

  private func connection() -> String? {
    let routes = ["IPv4", "IPv6"].lazy.compactMap { family -> String? in
      let route =
        SCDynamicStoreCopyValue(nil, "State:/Network/Global/\(family)" as CFString)
        as? [String: Any]
      return route?["PrimaryInterface"] as? String
    }
    return interfaceName.name(for: routes.first) { device in
      let interfaces = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] ?? []
      guard
        let interface = interfaces.first(where: {
          SCNetworkInterfaceGetBSDName($0) as String? == device
        })
      else { return nil }
      return SCNetworkInterfaceGetLocalizedDisplayName(interface) as String?
    }
  }

  static func gpuUsage() -> Double? {
    let service = IOServiceGetMatchingService(
      kIOMainPortDefault, IOServiceMatching("IOAccelerator"))
    guard service != IO_OBJECT_NULL else { return nil }
    defer { IOObjectRelease(service) }
    let stats =
      IORegistryEntryCreateCFProperty(
        service, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0
      )?.takeRetainedValue() as? [String: Any]
    guard let value = stats?["Device Utilization %"] as? Double,
      (0...100).contains(value)
    else { return nil }
    return value
  }
}
