import SwiftUI

struct PulseBattery: View {
  let battery: PulseSnapshot.Battery
  let percent: Double
  let frame: PulseFrame
  let history: PulseHistory
  @State private var expanded = false
  @Environment(\.colorSchemeContrast) private var contrast

  private var charging: Bool { battery.status?.lowercased() == "charging" }
  private var level: Double { min(100, max(0, percent)) }
  private var color: Color {
    if !charging && level <= 10 { return .red }
    return frame.lowPower ? .yellow : .green
  }
  private var summary: String {
    let time = battery.targetEstimate ?? battery.timeEstimate
    return [battery.status?.capitalized, time, frame.lowPower ? "Low Power" : nil]
      .compactMap { $0 }.joined(separator: " · ")
  }

  var body: some View {
    VStack(spacing: 0) {
      Button {
        expanded.toggle()
      } label: {
        HStack(spacing: 8) {
          VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
              Image(
                systemName: charging
                  ? "battery.100percent.bolt" : "battery.\(Int((level / 25).rounded()) * 25)percent"
              )
              .symbolRenderingMode(.monochrome)
              Text("Battery").fontWeight(.semibold)
              Image(systemName: expanded ? "chevron.up" : "chevron.down")
                .foregroundStyle(.secondary).font(.caption2)
            }
            if !summary.isEmpty {
              Text(summary).font(.caption).lineLimit(1).minimumScaleFactor(0.85)
            }
          }
          Spacer(minLength: 0)
          Text(String(format: "%.0f%%", level))
            .font(.system(size: 22, weight: .semibold, design: .rounded)).monospacedDigit()
            .layoutPriority(1)
        }
        .padding(.horizontal, 15).frame(height: 64)
        .contentShape(PanelView.cardShape)
        .background {
          GeometryReader { proxy in
            Rectangle().fill(color.opacity(contrast == .increased ? 0.12 : 0.21))
              .frame(width: proxy.size.width * level / 100)
          }
          .clipShape(PanelView.cardShape)
          .allowsHitTesting(false).accessibilityHidden(true)
        }
      }
      .buttonStyle(.plain)
      .accessibilityElement(children: .combine)
      .accessibilityHint(expanded ? "Hide battery details" : "Show battery details")
      .help(expanded ? "Hide battery details" : "Show battery health, temperature and power")
      if expanded { details }
    }
    .panelGlass(in: PanelView.cardShape, interactive: false)
  }

  private var details: some View {
    VStack(alignment: .leading, spacing: 6) {
      if let health = battery.capacity, (1...100).contains(health) {
        LabeledContent("Maximum capacity", value: "\(health)%")
      }
      if let cycles = battery.cycleCount, cycles >= 0 {
        LabeledContent("Cycles", value: cycles.formatted())
      }
      if let temp = frame.snapshot.thermal?.batteryTemp, (1...100).contains(temp) {
        LabeledContent("Battery temperature", value: String(format: "%.1f°C", temp))
      }
      if let adapter = frame.sensors.adapterWatts {
        LabeledContent("Power adapter", value: "\(adapter) W")
      }
      if let watts = frame.batteryWatts {
        LabeledContent("Battery power", value: String(format: "%.1f W", watts))
        if history.power.count > 1 {
          PulseTrend(series: history.power, color: color, autoscale: true)
            .frame(height: 20).help("Recent battery power")
        }
      }
      if battery.targetEstimate != nil, let time = battery.timeEstimate {
        Text("Estimated \(time). Time to 95% assumes a steady charging rate.")
          .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      }
    }
    .monospacedDigit().font(.callout)
    .padding(.horizontal, 16).padding(.vertical, 12)
  }
}
