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
                PulseDetails(frame: frame, history: pulse.history).padding(.bottom, 10)
              }
            }.panelGlass(in: PanelView.cardShape, interactive: false)
            PulseTiles(
              frame: frame, history: pulse.history, lag: model.lag,
              linked: !model.link.online.isEmpty, networkColors: model.networkColors
            )
            if let battery = frame.snapshot.batteries?.first, let percent = battery.percent {
              batteryCard(battery, percent, frame)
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
          if pulse.frame != nil { PulseRecentActivity(totals: model.totals) }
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

  private func health(_ snapshot: PulseSnapshot) -> some View {
    let hardware = snapshot.hardware
    let specs = [
      hardware?.cpuModel?.replacingOccurrences(of: "Apple ", with: ""),
      hardware?.totalRam?.replacingOccurrences(of: ".0 GB", with: " GB"),
      hardware?.osVersion, snapshot.uptime.map { "Up " + $0 },
    ].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "  ·  ")
    let message = snapshot.healthScoreMsg ?? ""
    return VStack(alignment: .leading, spacing: 4) {
      HStack(spacing: 6) {
        Image(systemName: "waveform.path.ecg").foregroundStyle(.mint)
        Text("Pulse").font(.headline)
        Image(systemName: showDetails ? "chevron.up" : "chevron.down").font(.caption2)
          .foregroundStyle(.secondary)
        Spacer()
        if let score = snapshot.score {
          Text(String(score)).font(.system(size: 23, weight: .semibold, design: .rounded))
            .monospacedDigit()
          Text(snapshot.healthLabel).font(.callout)
        }
      }
      Text(specs.isEmpty ? "This Mac" : specs).font(.caption).foregroundStyle(.secondary)
        .lineLimit(1).minimumScaleFactor(0.8)
    }
    .help("Mole CLI health · " + message + "\nClick for sensor details.").accessibilityElement(
      children: .combine
    )
    .padding(.horizontal, 14).padding(.vertical, 10)
    .contentShape(Rectangle())
  }

  private func batteryIcon(_ level: Double) -> String {
    let nearest = (min(100, max(0, level)) / 25).rounded() * 25
    return "battery.\(Int(nearest))percent"
  }

  private func batteryCard(_ battery: PulseSnapshot.Battery, _ percent: Double, _ frame: PulseFrame)
    -> some View
  {
    let cycles = battery.cycleCount.map { "\($0) cycles" }
    let health = battery.capacity.flatMap { $0 > 0 ? "\($0)% health" : nil }
    let time = battery.timeEstimate
    let watts = frame.batteryWatts.flatMap { $0 != 0 ? String(format: "%.1f W", abs($0)) : nil }
    let status = [battery.status?.capitalized, watts, time, frame.lowPower ? "Low Power" : nil]
      .compactMap { $0 }.joined(
        separator: " · ")
    return HStack(spacing: 10) {
      VStack(alignment: .leading, spacing: 4) {
        HStack(spacing: 5) {
          Image(systemName: batteryIcon(percent)).foregroundStyle(.green)
          Text("Battery").fontWeight(.semibold)
          Text([cycles, health].compactMap { $0 }.joined(separator: " · "))
            .foregroundStyle(.secondary)
        }
        Text(status).foregroundStyle(.secondary)
        if !pulse.history.power.isEmpty {
          PulseTrend(series: pulse.history.power, color: .green, autoscale: true)
            .frame(height: 12).help("Battery power · Recent samples")
        }
      }.font(.system(size: 11.5))
      Spacer(minLength: 0)
      VStack(alignment: .trailing, spacing: 3) {
        Text(String(format: "%.0f%%", percent))
          .font(.system(size: 21, weight: .semibold, design: .rounded)).monospacedDigit()
        if let adapter = frame.sensors.adapterWatts {
          Label("\(adapter) W", systemImage: "bolt.fill")
            .font(.caption).help("Connected power adapter rating")
        }
      }.layoutPriority(1)
    }
    .lineLimit(1).minimumScaleFactor(0.8)
    .help(battery.health ?? "Battery").accessibilityElement(children: .combine)
    .padding(.horizontal, 14).padding(.vertical, 12)
    .panelGlass(in: PanelView.cardShape, interactive: false)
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
        Button(action: model.toggleAwake) {
          Label("Awake", systemImage: tools.enabled ? "cup.and.saucer.fill" : "cup.and.saucer")
        }
        .foregroundStyle(tools.enabled ? Color.accentColor : .primary)
        .accessibilityValue(tools.enabled ? "On" : "Off")
        .help(
          tools.deadline.map { "Awake until " + $0.formatted(date: .omitted, time: .shortened) }
            ?? (tools.enabled
              ? "Turn off Awake"
              : model.pulseOptions.mode.rawValue + " · " + model.pulseOptions.duration.title))
        Button(action: model.toggleCleaning) {
          Label("Screen", systemImage: "paintbrush")
        }
        .disabled(model.link.controllingID != nil || model.link.receivingID != nil)
        .accessibilityLabel("Clean Screen")
        .help(
          model.link.controllingID != nil || model.link.receivingID != nil
            ? "Return control to this Mac to clean the screen"
            : "Clean Screen for " + model.pulseOptions.cleaning.title + " · Esc to exit")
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
