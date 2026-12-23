import SwiftUI

enum PulseFormat {
  static func memory(_ bytes: UInt64, pending: Bool) -> String {
    if pending { return bytes == 0 ? "—" : "≥" + memory(bytes) }
    return memory(bytes)
  }

  static func memory(_ bytes: UInt64) -> String {
    let gb = Double(bytes) / 1_073_741_824
    if gb < 1 { return String(format: "%.0f MB", gb * 1024) }
    let number = String(format: "%.2f", gb)
    return (number.hasSuffix("0") ? String(number.dropLast()) : number) + " GB"
  }

  static func storage(_ bytes: UInt64) -> String {
    let gb = Double(bytes) / 1_000_000_000
    if gb < 1 { return String(format: "%.0f MB", gb * 1_000) }
    if gb >= 1_000 { return String(format: "%.1f TB", gb / 1_000) }
    return String(format: gb >= 100 ? "%.0f GB" : "%.1f GB", gb)
  }
}

struct PulseView: View {
  @ObservedObject var pulse: PulseModel
  let model: PanelModel
  let availableHeight: CGFloat
  let clean: () -> Void
  @State private var height: CGFloat = 200

  var body: some View {
    ScrollView {
      GlassEffectContainer(spacing: 4) {
        VStack(spacing: 8) {
          if let frame = pulse.frame {
            PulseSummary(
              frame: frame, history: pulse.history, openDashboard: model.openPulseDashboard)
            PulseTiles(
              frame: frame, history: pulse.history, lag: model.lag,
              linked: !model.link.online.isEmpty, networkColors: model.networkColors
            )
            if let battery = frame.snapshot.batteries?.first, let percent = battery.percent {
              PulseBattery(battery: battery, percent: percent, frame: frame, history: pulse.history)
            }
            PulseProcessList(
              processes: frame.processes, visibleRows: availableHeight >= 826 ? 5 : 3)
          } else {
            HStack {
              ProgressView().controlSize(.small)
              Text("Reading this Mac…").font(.callout)
            }.panelCard()
            PulseLowLagRecovery(lag: model.lag, linked: !model.link.online.isEmpty)
          }
          PulseActions(
            tools: pulse.tools, model: model, activity: pulse.frame?.activity, clean: clean)
          if pulse.frame != nil {
            PulseRecentActivity(totals: model.totals, openClean: clean)
          }
        }
        .onGeometryChange(for: CGFloat.self) {
          $0.size.height
        } action: {
          height = ceil($0)
        }
      }
    }
    .frame(height: min(height, availableHeight))
    .clipped()
    .scrollBounceBehavior(.basedOnSize)
    .onAppear { pulse.start() }
    .onDisappear { pulse.stop() }
  }

}

private struct PulseActions: View {
  @ObservedObject var tools: PulseTools
  let model: PanelModel
  let activity: PulseActivity?
  let clean: () -> Void

  var body: some View {
    VStack(spacing: 5) {
      HStack(spacing: 9) {
        indicator("Camera", "camera", activity?.camera, .green)
        indicator("Microphone", "mic", activity?.microphone, .orange)
        Spacer(minLength: 0)
        PulseAwakeButton(tools: tools, options: model.pulseOptions, toggle: model.toggleAwake)
        Button(action: model.toggleCleaning) {
          Label("Screen", systemImage: "paintbrush")
        }
        .disabled(model.link.controllingID != nil || model.link.receivingID != nil)
        .accessibilityLabel("Clean Screen")
        .help(
          model.link.controllingID != nil || model.link.receivingID != nil
            ? "Return control to this Mac to clean the screen"
            : model.pulseOptions.cleaning.help)
        PulseDrives()
        Button(action: clean) { Image(systemName: "sparkles") }
          .accessibilityLabel("Clean this Mac").help("Review cleanup")
      }
      .buttonStyle(.glass).controlSize(.small).lineLimit(1)
      PulseLidControl(session: model.lidOverride, compact: true)
      if let error = tools.error { Text(error).font(.caption) }
    }
    .padding(.horizontal, 12).padding(.vertical, 10)
    .panelGlass(in: PanelView.cardShape, interactive: false)
  }

  private func indicator(_ name: String, _ icon: String, _ active: Bool?, _ color: Color)
    -> some View
  {
    let state = active.map { $0 ? "in use" : "idle" } ?? "status unavailable"
    return Image(systemName: active == true ? icon + ".fill" : icon)
      .foregroundStyle(active == true ? color : Color.secondary)
      .help(name + " " + state).accessibilityLabel(name + " " + state)
  }
}
