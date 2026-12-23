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
  }
  struct Disk: Decodable {
    let mount: String
    let total: UInt64
    let used: UInt64
    var free: UInt64 { total - min(used, total) }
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
  var temperature: (sensor: String, degrees: Double)? {
    for (label, value) in [
      ("CPU", thermal?.cpuTemp), ("GPU", thermal?.gpuTemp), ("Battery", thermal?.batteryTemp),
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

  func topProcesses(byCPU: Bool) -> [PulseProcess] {
    Array(
      processes.sorted { a, b in
        if byCPU, a.cpu != b.cpu { return (a.cpu ?? -1) > (b.cpu ?? -1) }
        if a.bytes != b.bytes { return a.bytes > b.bytes }
        return a.id < b.id
      }.prefix(3))
  }
}

struct PulseHistory {
  static let limit = 30
  private(set) var memory = [Double]()
  private(set) var gpu = [Double]()
  private(set) var download = [Double]()
  private(set) var upload = [Double]()

  mutating func append(_ frame: PulseFrame) {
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

  func read(_ line: String) -> PulseFrame? {
    guard let snapshot = PulseSnapshot.decode(line) else { return nil }
    let thermal: String
    switch ProcessInfo.processInfo.thermalState {
    case .nominal: thermal = "Normal"
    case .fair: thermal = "Fair"
    case .serious: thermal = "Serious"
    case .critical: thermal = "Critical"
    @unknown default: thermal = "Unknown"
    }
    let usage = snapshot.graphics?.usage.flatMap { (0...100).contains($0) ? $0 : nil }
    return PulseFrame(
      snapshot: snapshot, gpu: Self.gpuUsage() ?? usage, speed: network.sample(),
      connection: Self.connection(), thermalState: thermal, processes: processes.sample(),
      activity: PulseActivity.read())
  }

  private static func connection() -> String? {
    guard
      let route = SCDynamicStoreCopyValue(nil, "State:/Network/Global/IPv4" as CFString)
        as? [String: Any], let device = route["PrimaryInterface"] as? String
    else { return nil }
    if device.hasPrefix("utun") { return "Tunnel" }
    let interfaces = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] ?? []
    guard
      let interface = interfaces.first(where: {
        SCNetworkInterfaceGetBSDName($0) as String? == device
      })
    else { return device }
    return SCNetworkInterfaceGetLocalizedDisplayName(interface) as String? ?? device
  }

  private static func gpuUsage() -> Double? {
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
