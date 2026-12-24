import Foundation

extension PulseFormat {
  // vx-bot/NOTE: The driver counters are in decimal MB/s. Keep a small
  // nonzero transfer distinguishable from an idle disk.
  static func transfer(_ rate: Double?) -> String? {
    guard let rate, rate.isFinite, rate >= 0 else { return nil }
    switch rate {
    case 0: return "0 KB/s"
    case ..<0.001: return "<1 KB/s"
    case ..<1: return String(format: "%.0f KB/s", rate * 1_000)
    case ..<1_000: return String(format: "%.1f MB/s", rate)
    default: return String(format: "%.2f GB/s", rate / 1_000)
    }
  }
}

extension PulseSnapshot.IO {
  private var read: String? { PulseFormat.transfer(readRate) }
  private var write: String? { PulseFormat.transfer(writeRate) }

  func caption(dashboard: Bool) -> String? {
    switch (read, write) {
    case (let read?, let write?) where dashboard: "read \(read) · write \(write)"
    case (let read?, let write?):
      (writeRate ?? 0) > (readRate ?? 0) ? "write \(write)" : "read \(read)"
    case (let read?, nil): "read \(read)"
    case (nil, let write?): "write \(write)"
    case (nil, nil): nil
    }
  }

  var labels: [String] {
    [read.map { "Read " + $0 }, write.map { "Write " + $0 }].compactMap { $0 }
  }
}

extension PulseFrame {
  var cpuHelp: String {
    let cpu = snapshot.cpu
    var lines = [cpu?.perCoreEstimated == true ? "Estimated per-core usage" : "Per-core usage"]
    if let die = sensors.dieTemperature {
      lines.append(String(format: "Highest PMU die sensor %.1f°C", die))
    }
    if let cpu = sensors.cpuTemperature {
      lines.append(String(format: "CPU sensor average %.1f°C", cpu))
    }
    if let load = cpu?.load1, load.isFinite, load >= 0 {
      lines.append(String(format: "1-minute load %.2f", load))
    }
    if let count = cpu?.eCoreCount, count > 0 {
      lines.append("Blue · efficiency cores\nGreen · performance cores")
    }
    if let speed = sensors.efficiencyGHz {
      lines.append(String(format: "Efficiency cores %.2f GHz", speed))
    }
    if let speed = sensors.performanceGHz {
      lines.append(String(format: "Performance cores %.2f GHz", speed))
    }
    return lines.joined(separator: "\n")
  }

  var gpuHelp: String {
    var lines = [String]()
    if let count = snapshot.graphics?.coreCount, count > 0 { lines.append("\(count) GPU cores") }
    if let speed = sensors.gpuGHz {
      lines.append(String(format: "GPU frequency %.2f GHz", speed))
    }
    if let power = sensors.gpuWatts {
      lines.append(String(format: "GPU power %.2f W", power))
    }
    return lines.isEmpty ? "GPU usage" : lines.joined(separator: "\n")
  }

  var memoryHelp: String {
    var lines = [String]()
    if let usage = sensors.memory {
      lines.append("App memory " + PulseFormat.memory(usage.app))
      lines.append("Wired memory " + PulseFormat.memory(usage.wired))
      lines.append("Compressed " + PulseFormat.memory(usage.compressed))
    }
    if let swap = snapshot.memory?.swapUsed {
      lines.append("Swap used " + PulseFormat.memory(swap))
    }
    return lines.isEmpty ? "Memory usage" : lines.joined(separator: "\n")
  }

  var storageHelp: String {
    var lines = [String]()
    if let drive = snapshot.startupDisk {
      lines.append("Startup disk · \(PulseFormat.storage(drive.free)) free now")
      if drive.available > drive.free {
        lines.append(
          "Estimated available space includes storage macOS may reclaim for important files.")
      }
      if let usage = drive.usageLabel { lines.append(usage) }
      if drive.isLowSpace { lines.append("Free space is low.") }
    }
    if let labels = snapshot.diskIo?.labels, !labels.isEmpty {
      lines.append("All disks · " + labels.joined(separator: " · "))
    }
    return lines.joined(separator: "\n")
  }
}
