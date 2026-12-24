import SwiftUI

extension PulseSnapshot.Battery {
  func overview(limit: Int?, adapter: Int?) -> String {
    var items = [String]()
    if let capacity, (1...100).contains(capacity) {
      let qualifier = capacityIsEstimate ? "est. " : ""
      items.append("\(qualifier)\(capacity)% health")
    }
    if let cycles = cycleCount, cycles >= 0 {
      items.append("\(cycles.formatted()) " + (cycles == 1 ? "cycle" : "cycles"))
    }
    if let limit { items.append("\(limit)% limit") }
    if let adapter { items.append("\(adapter) W adapter") }
    return items.joined(separator: " · ")
  }
}

extension PulseFrame {
  var batteryPowerHelp: [String] {
    var lines = [String]()
    if let rating = sensors.adapterWatts { lines.append("Adapter rating \(rating) W") }
    let flow = sensors.battery?.flow
    if let input = flow?.adapterWatts {
      lines.append(String(format: "Adapter input %.1f W", input))
    }
    if let watts = sensors.systemWatts {
      lines.append(String(format: "System power %.1f W", watts))
    }
    if let watts = flow?.batteryWatts {
      if abs(watts) < 0.05 {
        lines.append("Battery flow 0.0 W")
      } else {
        let direction = watts < 0 ? "from battery" : "to battery"
        lines.append(String(format: "Controller flow %.1f W ", abs(watts)) + direction)
      }
    }
    if let volts = sensors.batteryVolts {
      lines.append(String(format: "Battery voltage %.2f V", volts))
    }
    if let amps = sensors.batteryAmps {
      lines.append(String(format: "Battery current %.3f A", amps))
    }
    if let watts = batteryWatts {
      lines.append(String(format: "Pack power (voltage × current) %.1f W", watts))
    }
    return lines
  }
}

struct PulseBattery: View {
  let battery: PulseSnapshot.Battery
  let percent: Double
  let frame: PulseFrame
  let history: PulseHistory
  var dashboard = false
  @State private var expanded = false
  @Environment(\.colorSchemeContrast) private var contrast

  private var charging: Bool { battery.status?.lowercased() == "charging" }
  private var level: Double { min(100, max(0, percent)) }
  static func fill(level: Double, charging: Bool, lowPower: Bool) -> Color {
    if charging { return .green }
    if level.rounded(.toNearestOrEven) <= 20 { return .red }
    return lowPower ? .yellow : .green
  }

  private var color: Color {
    Self.fill(level: level, charging: charging, lowPower: frame.lowPower)
  }
  private var help: String {
    var lines = [expanded ? "Hide battery details" : "Show battery health, temperature and power"]
    if let condition = battery.health { lines.append("Condition · " + condition) }
    if let value = frame.snapshot.thermal?.batteryTemp, (1...100).contains(value) {
      lines.append(String(format: "Battery temperature %.1f°C", value))
    }
    lines.append(contentsOf: frame.batteryPowerHelp)
    return lines.joined(separator: "\n")
  }

  private var summary: String {
    let time = battery.estimate(to: frame.sensors.chargeLimit) ?? battery.timeEstimate
    let supply = frame.supplyPower
    var state = battery.stateLabel
    if supply?.source == .battery { state = nil }
    if supply?.source == .adapter && state == "plugged in, not charging" { state = "not charging" }
    return [supply?.label, state, time, frame.lowPower ? "low power" : nil]
      .compactMap { $0 }.joined(separator: " · ")
  }

  var body: some View {
    VStack(spacing: 0) {
      Button {
        expanded.toggle()
      } label: {
        VStack(alignment: .leading, spacing: dashboard ? 3 : 4) {
          HStack(spacing: 6) {
            Image(
              systemName: charging
                ? "battery.100percent.bolt" : "battery.\(Int((level / 25).rounded()) * 25)percent"
            )
            .symbolRenderingMode(.monochrome)
            Text("Battery").fontWeight(.semibold)
            Image(systemName: expanded ? "chevron.up" : "chevron.down")
              .foregroundStyle(.secondary).font(.caption2)
            Spacer(minLength: 0)
            Text(String(format: "%.0f%%", level))
              .font(.system(size: 22, weight: .semibold, design: .rounded)).monospacedDigit()
              .layoutPriority(1)
          }
          if dashboard && frame.supplyPower != nil {
            PulseTrend(series: history.supply, color: .mint, autoscale: true, shaded: true)
              .frame(height: 15).accessibilityHidden(true)
          }
          if !summary.isEmpty {
            Text(summary).font(.caption).monospacedDigit().lineLimit(1).minimumScaleFactor(0.78)
          }
          let overview = battery.overview(
            limit: frame.sensors.chargeLimit, adapter: frame.sensors.adapterWatts)
          if !expanded && !overview.isEmpty {
            Text(overview).font(.caption).foregroundStyle(.secondary)
              .lineLimit(2).minimumScaleFactor(0.9).fixedSize(horizontal: false, vertical: true)
          }
        }
        .padding(.horizontal, 15).padding(.vertical, dashboard ? 7 : 10)
        .frame(minHeight: dashboard ? PulseTiles.rowHeight : nil, alignment: .leading)
        .contentShape(PanelView.cardShape)
        .background {
          GeometryReader { proxy in
            Rectangle().fill(color.opacity(contrast == .increased ? 0.12 : 0.21))
              .frame(width: proxy.size.width * level / 100)
          }
          .clipShape(
            UnevenRoundedRectangle(
              topLeadingRadius: 24, bottomLeadingRadius: expanded ? 0 : 24,
              bottomTrailingRadius: expanded ? 0 : 24, topTrailingRadius: 24, style: .continuous)
          )
          .allowsHitTesting(false).accessibilityHidden(true)
        }
      }
      .buttonStyle(.plain)
      .accessibilityElement(children: .combine)
      .help(help)
      if expanded { details }
    }
    .panelGlass(in: PanelView.cardShape, interactive: false)
  }

  private func row(_ title: String, value: String) -> some View {
    HStack {
      Text(title).foregroundStyle(.secondary)
      Spacer()
      Text(value)
    }.accessibilityElement(children: .combine)
  }

  private var details: some View {
    VStack(alignment: .leading, spacing: 6) {
      if let health = battery.capacity, (1...100).contains(health) {
        row(
          battery.capacityIsEstimate ? "estimated maximum capacity" : "maximum capacity",
          value: "\(health)%")
      }
      if let condition = battery.health {
        row("condition", value: condition)
      }
      if let cycles = battery.cycleCount, cycles >= 0 {
        row("cycles", value: cycles.formatted())
      }
      if let temp = frame.snapshot.thermal?.batteryTemp, (1...100).contains(temp) {
        row("battery temperature", value: String(format: "%.1f°C", temp))
      }
      if let limit = frame.sensors.chargeLimit {
        row("system charge limit", value: "\(limit)%")
      }
      if let adapter = frame.sensors.adapterWatts {
        row("adapter rating", value: "\(adapter) W")
          .help("Maximum wattage reported by the connected adapter.")
      }
      let flow = frame.sensors.battery?.flow
      if let watts = flow?.adapterWatts {
        row("adapter input", value: String(format: "%.1f W", watts))
      }
      if let watts = frame.sensors.systemWatts {
        row("system power", value: String(format: "%.1f W", watts))
      }
      if let watts = flow?.batteryWatts, abs(watts) >= 0.05 {
        row(watts < 0 ? "from battery" : "to battery", value: String(format: "%.1f W", abs(watts)))
          .help("Battery contribution reported by the Mac’s power controller.")
      }
      if let volts = frame.sensors.batteryVolts {
        row("battery voltage", value: String(format: "%.2f V", volts))
      }
      if let amps = frame.sensors.batteryAmps {
        row("battery current", value: String(format: "%.3f A", amps))
      }
      if let watts = frame.batteryWatts {
        let amps = frame.sensors.batteryAmps ?? 0
        let title = amps < 0 ? "discharge power" : amps > 0 ? "charging power" : "battery power"
        row(title, value: String(format: "%.1f W", watts))
          .help(
            "Battery pack voltage × current. The power controller samples energy flow separately.")
        if history.power.count > 1, history.power.contains(where: { $0 >= 0.05 }) {
          PulseTrend(series: history.power, color: color, autoscale: true)
            .frame(height: 20).help("Recent battery power")
        }
      }
      if let settings = URL(
        string: "x-apple.systempreferences:com.apple.Battery-Settings.extension")
      {
        HStack {
          Text("charge protection").foregroundStyle(.secondary)
          Spacer()
          Button("Battery Settings…") { NSWorkspace.shared.open(settings) }
            .buttonStyle(.glass).controlSize(.small)
            .help("Manage optimized charging and supported charge limits in macOS")
        }
      }
      if let limit = frame.sensors.chargeLimit, battery.estimate(to: limit) != nil,
        let time = battery.timeEstimate
      {
        Text("Estimated \(time). Time to \(limit)% assumes a steady charging rate.")
          .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      }
    }
    .monospacedDigit().font(.callout)
    .padding(.horizontal, 16).padding(.vertical, 12)
  }
}
