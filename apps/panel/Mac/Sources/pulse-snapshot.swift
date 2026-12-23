import Foundation
import IOKit
import SystemConfiguration

// vx-bot/NOTE: Decode a subset of the status stream. Never store command
// lines, addresses, paired devices, or the raw snapshot in the app model.
struct PulseSnapshot: Decodable, Sendable {
  struct Hardware: Decodable {
    let cpuModel: String?
    let totalRam: String?
    let osVersion: String?
  }
  struct CPU: Decodable {
    let usage: Double?
    let perCore: [Double]?
    let perCoreEstimated: Bool?
    let coreCount: Int?
    let eCoreCount: Int?
    let load1: Double?
  }
  struct GPU: Decodable {
    let usage: Double?
    let coreCount: Int?
  }
  struct Memory: Decodable {
    let total: UInt64?
    let used: UInt64?
    let usedPercent: Double?
    let pressure: String?
    let swapUsed: UInt64?
    let swapTotal: UInt64?
  }
  struct Disk: Decodable {
    let mount: String
    let total: UInt64
    let used: UInt64
    var free: UInt64 { total - min(used, total) }
    var usageLabel: String? {
      guard total > 0, used <= total else { return nil }
      let percent = Int((100 * Double(used) / Double(total)).rounded())
      return "\(PulseFormat.storage(used)) used · \(percent)%"
    }
  }
  struct IO: Decodable {
    let readRate: Double?
    let writeRate: Double?
  }
  struct Thermal: Decodable {
    let cpuTemp: Double?
    let gpuTemp: Double?
    let batteryTemp: Double?
    let batteryPower: Double?
  }
  struct Battery: Decodable {
    let percent: Double?
    let status: String?
    let timeLeft: String?
    let cycleCount: Int?
    let capacity: Int?
    let health: String?
    var stateLabel: String? {
      guard let state = status?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
        !state.isEmpty
      else { return nil }
      switch state {
      case "ac", "ac attached": return "on power adapter"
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
  let healthScore: Int?
  let healthScoreMsg: String?
  let cpu: CPU?
  let gpu: [GPU]?
  let memory: Memory?
  let disks: [Disk]?
  let diskIo: IO?
  let thermal: Thermal?
  let batteries: [Battery]?

  var startupDisk: Disk? { disks?.first { $0.mount == "/" && $0.total > 0 } }
  var graphics: GPU? { gpu?.first { ($0.usage ?? -1) >= 0 } ?? gpu?.first }
  var score: Int? { healthScore.flatMap { (0...100).contains($0) ? $0 : nil } }
  var healthLabel: String {
    guard score != nil, let message = healthScoreMsg else { return "" }
    return message.prefix { $0 != ":" }.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
  }

  var healthExplanation: String? {
    guard score != nil else { return nil }
    let pieces = healthScoreMsg?.split(
      separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
    let reason = pieces?.dropFirst().first?.split(whereSeparator: \.isWhitespace)
      .map { $0 == $0.uppercased() ? String($0) : $0.lowercased() }
      .joined(separator: " ")
    return ["Mole CLI", healthLabel, reason].compactMap { $0 }.filter { !$0.isEmpty }.joined(
      separator: " · ")
  }

  var tileStatus: String? {
    guard let score else { return nil }
    return healthLabel.isEmpty ? "\(score)/100" : "\(score) · \(healthLabel)"
  }

  var temperature: (sensor: String, degrees: Double)? {
    for (label, value) in [
      ("CPU", thermal?.cpuTemp), ("GPU", thermal?.gpuTemp), ("battery", thermal?.batteryTemp),
    ] {
      if let value, value > 0 { return (label, value) }
    }
    return nil
  }

  static func decode(_ line: String) -> Self? {
    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    guard let data = try? decoder.decode(Self.self, from: Data(line.utf8)),
      data.cpu?.usage != nil || (data.memory?.total ?? 0) > 0 || data.startupDisk != nil
    else { return nil }
    return data
  }
}

struct PulseFrame: Sendable {
  let snapshot: PulseSnapshot
  let gpu: Double?
  let speed: NetworkSpeed?
  let connection: String?
  let thermalState: String
  let processes: [PulseProcess]
  let activity: PulseActivity

  var sensors = PulseSensors()
  var lowPower = false

  var temperature: (sensor: String, degrees: Double)? {
    if let degrees = sensors.cpuTemperature, degrees > 0 { return ("CPU", degrees) }
    return snapshot.temperature
  }

  var batteryWatts: Double? {
    if let volts = sensors.batteryVolts, let amps = sensors.batteryAmps {
      return abs(volts * amps)
    }
    return snapshot.thermal?.batteryPower.map { abs($0) }
  }

  static func workload(_ usage: Double?) -> String? {
    guard let usage, (0...100).contains(usage) else { return nil }
    switch usage {
    case ..<15: return "idle"
    case ..<40: return "light"
    case ..<75: return "heavy"
    default: return "intensive"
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

  private(set) var power = [Double]()
  private var temperatures = [(ContinuousClock.Instant, Double)]()
  private var sensor: String?
  var peak: Double? { temperatures.map { $0.1 }.max() }

  mutating func append(_ frame: PulseFrame, at time: ContinuousClock.Instant = .now) {
    if let temp = frame.temperature {
      if sensor != temp.sensor { temperatures.removeAll(keepingCapacity: true) }
      sensor = temp.sensor
      temperatures.append((time, temp.degrees))
    }
    temperatures.removeAll { $0.0.duration(to: time) >= .seconds(300) }
    Self.add(frame.batteryWatts, to: &power)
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

actor PulseSampler {
  private var network = NetworkSpeedSampler()
  private var processes = PulseProcesses()
  private var sensors = PulseSensorReader()

  func read(_ line: String) -> PulseFrame? {
    guard let snapshot = PulseSnapshot.decode(line) else { return nil }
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
      snapshot: snapshot, gpu: Self.gpuUsage() ?? usage, speed: network.sample(),
      connection: Self.connection(), thermalState: thermal, processes: processes.sample(),
      activity: PulseActivity.read(), sensors: sensors.sample(),
      lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled)
  }

  private static func connection() -> String? {
    let routes = ["IPv4", "IPv6"].lazy.compactMap { family -> String? in
      let route =
        SCDynamicStoreCopyValue(nil, "State:/Network/Global/\(family)" as CFString)
        as? [String: Any]
      return route?["PrimaryInterface"] as? String
    }
    guard let device = routes.first else { return nil }
    if device.hasPrefix("utun") { return "Tunnel" }
    let interfaces = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] ?? []
    guard
      let interface = interfaces.first(where: {
        SCNetworkInterfaceGetBSDName($0) as String? == device
      })
    else { return device }
    return SCNetworkInterfaceGetLocalizedDisplayName(interface) as String? ?? device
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
