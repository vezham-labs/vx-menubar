import SwiftUI

struct PulseDetails: View {
  let frame: PulseFrame
  let history: PulseHistory

  var body: some View {
    let sensors = frame.sensors
    let memory = frame.snapshot.memory
    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
      row("chip", frame.snapshot.hardware?.cpuModel)
      row("model identifier", frame.snapshot.hardware?.modelIdentifier)
      if let cpu = frame.snapshot.cpu {
        if let cores = cpu.coreCount, cores > 0 { row("CPU cores", String(cores)) }
        if let usage = cpu.usage, (0...100).contains(usage) {
          row("CPU usage", String(format: "%.2f%%", usage))
        }
        row("1-minute load", cpu.load1.map { String(format: "%.2f", $0) })
      }
      row("efficiency cores", tier("Efficiency", clock: sensors.efficiencyGHz))
      row("performance cores", tier("Performance", clock: sensors.performanceGHz))
      row("super cores", tier("Super"))
      if let count = frame.snapshot.graphics?.coreCount, count > 0 {
        row("GPU cores", String(count))
      }
      row("GPU frequency", sensors.gpuGHz.map { String(format: "%.2f GHz", $0) })
      row("GPU power", watts(sensors.gpuWatts))
      row("Neural Engine power", watts(sensors.aneWatts))
      row("DRAM power", watts(sensors.dramWatts))
      if let usage = sensors.memory {
        row("app memory", PulseFormat.memory(usage.app))
        row("wired memory", PulseFormat.memory(usage.wired))
        row("compressed", PulseFormat.memory(usage.compressed))
      }
      if let used = memory?.swapUsed {
        row(
          "swap used",
          PulseFormat.memory(used)
            + (memory?.swapTotal.map { " of " + PulseFormat.memory($0) } ?? ""))
      }
      row("startup drive SMART", frame.snapshot.driveHealth?.rawValue ?? "unavailable")
      if let disk = frame.snapshot.startupDisk {
        row("disk usage", disk.usageLabel)
        row("free now", PulseFormat.storage(disk.free))
        if disk.available > disk.free {
          row("available estimate", PulseFormat.storage(disk.available))
        }
      }
      row("disk read", PulseFormat.transfer(frame.snapshot.diskIo?.readRate))
      row("disk write", PulseFormat.transfer(frame.snapshot.diskIo?.writeRate))
      row("macOS thermal pressure", frame.thermalState)
      row("PMU die · highest", sensors.dieTemperature.map { String(format: "%.1f°C", $0) })
      row("CPU average · health", sensors.cpuTemperature.map { String(format: "%.1f°C", $0) })
      if let temp = frame.temperature, let peak = history.peak {
        row(temp.sensor + " peak · last 5 min", String(format: "%.1f°C", peak))
      }
      row("voltage", sensors.batteryVolts.map { String(format: "%.2f V", $0) })
      row("battery current", sensors.batteryAmps.map { String(format: "%+.2f A", $0) })
      row("system power", sensors.systemWatts.map { String(format: "%.1f W", $0) })
    }
    .font(.callout).monospacedDigit()
    .padding(.horizontal, 14).padding(.top, 6)
    if let assessment = frame.health {
      Text(assessment.explanation)
        .font(.caption).fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 14)
    }
    let notes =
      frame.activityAdvisories(cpuHigh: history.cpuLoad.active)
      + PulseSnapshot.advisories(
        drive: frame.snapshot.driveHealth, heavy: history.diskLoad.heavy,
        uptimeMinutes: frame.snapshot.uptimeMinutes)
    if !notes.isEmpty {
      VStack(alignment: .leading, spacing: 3) {
        Text("Additional checks · no score change").fontWeight(.medium)
        ForEach(notes, id: \.self) { note in
          Label(note, systemImage: "exclamationmark.triangle")
        }
      }.font(.caption).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 14)
    }
    Text("Peak includes readings while Pulse is open.")
      .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      .padding(.horizontal, 14)
  }

  @ViewBuilder private func row(_ name: String, _ value: String?) -> some View {
    if let value {
      GridRow {
        Text(name).foregroundStyle(.secondary)
        Text(value).frame(maxWidth: .infinity, alignment: .trailing)
      }.accessibilityElement(children: .combine)
    }
  }

  private func tier(_ name: String, clock: Double? = nil) -> String? {
    let counts = PulseNativeSampler.coreCounts
    let count = counts[name].map(String.init)
    guard counts.isEmpty || count != nil, let clock else { return count }
    let speed = String(format: "%.2f GHz", clock)
    return count.map { $0 + " · " + speed } ?? speed
  }

  private func watts(_ value: Double?) -> String? {
    value.map { $0 > 0 && $0 < 0.01 ? "<0.01 W" : String(format: "%.2f W", $0) }
  }
}
