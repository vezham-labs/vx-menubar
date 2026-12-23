import SwiftUI

struct PulseDetails: View {
  let frame: PulseFrame
  let history: PulseHistory
  let desktopHealth: PulseMoleDesktop.Health?

  var body: some View {
    let sensors = frame.sensors
    let memory = frame.snapshot.memory
    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
      if let cpu = frame.snapshot.cpu {
        row("1-minute load", cpu.load1.map { String(format: "%.2f", $0) })
      }
      row("Efficiency cores", sensors.efficiencyGHz.map { String(format: "%.2f GHz", $0) })
      row("Performance cores", sensors.performanceGHz.map { String(format: "%.2f GHz", $0) })
      if let count = frame.snapshot.graphics?.coreCount, count > 0 {
        row("GPU cores", String(count))
      }
      row("GPU frequency", sensors.gpuGHz.map { String(format: "%.2f GHz", $0) })
      row("GPU power", sensors.gpuWatts.map { String(format: "%.2f W", $0) })
      if let usage = sensors.memory {
        row("App memory", PulseFormat.memory(usage.app))
        row("Wired memory", PulseFormat.memory(usage.wired))
        row("Compressed", PulseFormat.memory(usage.compressed))
      }
      if let used = memory?.swapUsed {
        row(
          "Swap used",
          PulseFormat.memory(used)
            + (memory?.swapTotal.map { " of " + PulseFormat.memory($0) } ?? ""))
      }
      row("Disk read", rate(frame.snapshot.diskIo?.readRate))
      row("Disk write", rate(frame.snapshot.diskIo?.writeRate))
      if let temp = frame.temperature, let peak = history.peak {
        row(temp.sensor + " peak · last 5 min", String(format: "%.1f°C", peak))
      }
      row("Voltage", sensors.batteryVolts.map { String(format: "%.2f V", $0) })
      row("Battery current", sensors.batteryAmps.map { String(format: "%+.2f A", $0) })
      row("System power", sensors.systemWatts.map { String(format: "%.1f W", $0) })
    }
    .font(.callout).monospacedDigit()
    .padding(.horizontal, 14).padding(.top, 6)
    let description =
      desktopHealth?.explanation ?? frame.snapshot.healthScoreMsg.map { "Mole CLI · " + $0 }
    if let description, !description.isEmpty {
      Text(description)
        .font(.caption).fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 14)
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

  private func rate(_ value: Double?) -> String? {
    value.map { String(format: "%.1f MB/s", $0) }
  }
}
