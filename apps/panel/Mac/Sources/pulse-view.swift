import SwiftUI

enum PulseFormat {
  static func memory(_ bytes: UInt64) -> String {
    let gb = Double(bytes) / 1_073_741_824
    if gb < 1 { return String(format: "%.0f MB", gb * 1024) }
    return String(format: "%.1f GB", gb)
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
  @State private var showDetails = false

  var body: some View {
    ScrollView {
      GlassEffectContainer(spacing: 4) {
        VStack(spacing: 8) {
          if pulse.error != nil || pulse.frame == nil {
            PulseLowLagRecovery(lag: model.lag, linked: !model.link.online.isEmpty)
          }
          if let error = pulse.error {
            VStack(alignment: .leading, spacing: 10) {
              Label("Pulse", systemImage: "waveform.path.ecg").moduleTitle()
              Text(error).font(.callout)
              Button("Try Again", action: pulse.start).buttonStyle(.glass)
            }.panelCard()
          } else if let frame = pulse.frame {
            VStack(alignment: .leading, spacing: 2) {
              Button {
                showDetails.toggle()
              } label: {
                health(frame.snapshot)
              }.buttonStyle(.plain)
                .accessibilityHint(showDetails ? "Hide sensor details" : "Show sensor details")
              if showDetails {
                PulseDetails(
                  frame: frame, history: pulse.history, desktopHealth: pulse.desktop.health
                ).padding(.bottom, 10)
              }
            }.panelGlass(in: PanelView.cardShape, interactive: false)
            PulseTiles(
              frame: frame, history: pulse.history, lag: model.lag,
              linked: !model.link.online.isEmpty, networkColors: model.networkColors
            )
            if let battery = frame.snapshot.batteries?.first, let percent = battery.percent {
              PulseBattery(battery: battery, percent: percent, frame: frame, history: pulse.history)
            }
            PulseProcessList(frame: frame, visibleRows: availableHeight >= 826 ? 5 : 3)
          } else {
            HStack {
              ProgressView().controlSize(.small)
              Text("Reading this Mac…").font(.callout)
            }.panelCard()
          }
          PulseActions(
            tools: pulse.tools, model: model, activity: pulse.frame?.activity, clean: clean)
          if pulse.frame != nil {
            PulseRecentActivity(totals: model.totals, desktop: pulse.desktop.totals)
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

  private func healthColor(_ score: Int?) -> Color {
    guard let score else { return .secondary }
    switch score {
    case ..<45: return .red
    case ..<65: return .orange
    default: return .mint
    }
  }

  private func health(_ snapshot: PulseSnapshot) -> some View {
    let hardware = snapshot.hardware
    let specs = [
      hardware?.cpuModel?.replacingOccurrences(of: "Apple ", with: ""),
      hardware?.totalRam?.replacingOccurrences(of: ".0 GB", with: " GB"),
      hardware?.osVersion, snapshot.uptime.map { "Up " + $0 },
    ].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "  ·  ")
    let health = pulse.desktop.health
    let message = health?.explanation ?? "Mole CLI · " + (snapshot.healthScoreMsg ?? "")
    let score = health?.score ?? snapshot.score
    return VStack(alignment: .leading, spacing: 4) {
      HStack(spacing: 6) {
        Image(systemName: "waveform.path.ecg").foregroundStyle(healthColor(score))
        Text("Pulse").font(.headline)
        Image(systemName: showDetails ? "chevron.up" : "chevron.down").font(.caption2)
          .foregroundStyle(.secondary)
        Spacer()
        if let score {
          Text(String(score)).font(.system(size: 23, weight: .semibold, design: .rounded))
            .monospacedDigit()
          Text(health?.label ?? snapshot.healthLabel).font(.callout).lineLimit(1)
            .minimumScaleFactor(0.8)
        }
      }
      Text(specs.isEmpty ? "This Mac" : specs).font(.caption).foregroundStyle(.secondary)
        .lineLimit(1).minimumScaleFactor(0.8)
    }
    .help(message + "\nClick for sensor details.").accessibilityElement(
      children: .combine
    )
    .padding(.horizontal, 14).padding(.vertical, 10)
    .contentShape(Rectangle())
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
