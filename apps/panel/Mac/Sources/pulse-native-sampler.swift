import Darwin
import Foundation
import IOKit

struct PulseNativeSampler: Sendable {
  private var previousDiskSample: PulseNativeCounters?
  private var cpuWindow = PulseCPUWindow()

  mutating func sampleCPU(_ counters: PulseNativeCounters) -> PulseSnapshot.CPU {
    let usage = cpuWindow.append(counters)
    var load = 0.0
    let available = getloadavg(&load, 1) == 1
    return PulseSnapshot.CPU(
      usage: usage?.usage, perCore: usage?.perCore, perCoreEstimated: false,
      coreCount: counters.cores.isEmpty
        ? ProcessInfo.processInfo.processorCount : counters.cores.count,
      eCoreCount: Self.coreCounts["Efficiency"], load1: available ? load : nil)
  }

  mutating func sample(counters: PulseNativeCounters, sensors: PulseSensors) -> PulseSnapshot {
    defer { previousDiskSample = counters }
    let cpu = sampleCPU(counters)
    let battery = sensors.battery
    let gpu = PulseSnapshot.GPU(usage: PulseSampler.gpuUsage(), coreCount: Self.gpuCores)
    let thermal = PulseSnapshot.Thermal(
      cpuTemp: sensors.cpuTemperature, gpuTemp: sensors.gpuTemperature,
      batteryTemp: battery?.temperature,
      batteryPower: sensors.batteryVolts.flatMap { volts in sensors.batteryAmps.map { volts * $0 } }
    )
    let minutes = PulseMenuSampler.read("kern.boottime", into: timeval())
      .map { (time(nil) - $0.tv_sec) / 60 }
    return PulseSnapshot(
      uptime: minutes.flatMap(Self.uptime), hardware: Self.hardware, cpu: cpu, gpu: [gpu],
      memory: Self.memory(sensors.memory), disks: Self.startupDisk().map { [$0] },
      diskIo: counters.diskIO(since: previousDiskSample), thermal: thermal,
      batteries: battery.map { [$0.info] }, uptimeMinutes: minutes,
      driveHealth: PulseDriveHealth.report.current())
  }

  private static func string(_ name: String) -> String? {
    var size = 0
    guard sysctlbyname(name, nil, &size, nil, 0) == 0, (2...512).contains(size) else { return nil }
    var bytes = [UInt8](repeating: 0, count: size)
    guard sysctlbyname(name, &bytes, &size, nil, 0) == 0 else { return nil }
    return String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
  }

  private static let hardware: PulseSnapshot.Hardware = {
    let system = ProcessInfo.processInfo
    let os = system.operatingSystemVersion
    let patch = os.patchVersion == 0 ? "" : ".\(os.patchVersion)"
    return .init(
      cpuModel: string("machdep.cpu.brand_string"),
      totalRam: PulseFormat.memory(system.physicalMemory),
      osVersion: "macOS \(os.majorVersion).\(os.minorVersion)" + patch,
      modelIdentifier: string("hw.model"))
  }()

  static let coreCounts: [String: Int] = {
    guard let levels = PulseMenuSampler.read("hw.nperflevels", into: Int32()),
      (1...16).contains(levels)
    else { return [:] }
    var counts: [String: Int] = [:]
    for level in 0..<levels {
      let key = "hw.perflevel\(level)"
      if let tier = string(key + ".name"), !tier.isEmpty,
        let count = PulseMenuSampler.read(key + ".physicalcpu", into: Int32()), count > 0
      {
        counts[tier, default: 0] += Int(count)
      }
    }
    return counts
  }()

  private static let gpuCores: Int? = {
    let gpu = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOAccelerator"))
    guard gpu != IO_OBJECT_NULL else { return nil }
    defer { IOObjectRelease(gpu) }
    return IORegistryEntryCreateCFProperty(
      gpu, "gpu-core-count" as CFString, kCFAllocatorDefault, 0)?
      .takeRetainedValue() as? Int
  }()

  private static func uptime(_ minutes: Int) -> String? {
    guard minutes >= 0 else { return nil }
    let days = minutes >= 1440 ? "\(minutes / 1440)d " : ""
    return "\(days)\(minutes / 60 % 24)h \(minutes % 60)m"
  }

  private static func memory(_ pages: PulseMemoryUsage?) -> PulseSnapshot.Memory {
    let total = ProcessInfo.processInfo.physicalMemory
    let used = pages.map { min(total, $0.app + $0.wired + $0.compressed) }
    let pressure = PulseMenuSampler.read("kern.memorystatus_vm_pressure_level", into: Int32())
    let swap = PulseMenuSampler.read("vm.swapusage", into: xsw_usage())
    return .init(
      total: total, used: used,
      usedPercent: total > 0 ? used.map { Double($0) * 100 / Double(total) } : nil,
      pressure: pressure.flatMap { [1: "normal", 2: "warn", 4: "critical"][$0] },
      swapUsed: swap?.xsu_used, swapTotal: swap?.xsu_total)
  }

  private static func startupDisk() -> PulseSnapshot.Disk? {
    guard
      let volume = try? URL(filePath: "/").resourceValues(forKeys: [
        .volumeAvailableCapacityKey, .volumeTotalCapacityKey,
      ]), let total = volume.volumeTotalCapacity,
      let used = PulseMenuSampler.usedSpace(total: total, free: volume.volumeAvailableCapacity)
    else { return nil }
    return .init(
      mount: "/", total: UInt64(total), used: used, estimate: PulseStorageEstimate.current())
  }
}
