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
  let availableHeight: CGFloat
  let clean: () -> Void
  @State private var height: CGFloat = 200

  var body: some View {
    ScrollView {
      VStack(spacing: 8) {
        if let error = pulse.error {
          VStack(alignment: .leading, spacing: 10) {
            Label("Pulse", systemImage: "waveform.path.ecg").moduleTitle()
            Text(error).font(.callout)
            Button("Try Again", action: pulse.start).buttonStyle(.glass)
          }.panelCard()
        } else if let frame = pulse.frame {
          health(frame.snapshot)
          PulseTiles(frame: frame, history: pulse.history)
          if let battery = frame.snapshot.batteries?.first, let percent = battery.percent {
            batteryCard(battery, percent, frame.snapshot.thermal?.batteryPower)
          }
          PulseProcessesView(frame: frame)
        } else {
          HStack {
            ProgressView().controlSize(.small)
            Text("Reading this Mac…").font(.callout)
          }.panelCard()
        }
        PulseActions(tools: pulse.tools, activity: pulse.frame?.activity, clean: clean)
        if pulse.frame != nil { PulseRecentActivity() }
      }
      .onGeometryChange(for: CGFloat.self) {
        $0.size.height
      } action: {
        height = ceil($0)
      }
    }
    .frame(height: min(height, availableHeight))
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
        Spacer()
        if let score = snapshot.score {
          Text(String(score)).font(.system(size: 23, weight: .semibold, design: .rounded))
            .monospacedDigit()
          Text(message.components(separatedBy: ":").first ?? "").font(.callout)
            .foregroundStyle(.secondary)
        }
      }
      Text(specs.isEmpty ? "This Mac" : specs).font(.caption).foregroundStyle(.secondary)
        .lineLimit(1).minimumScaleFactor(0.8)
    }
    .help(message).accessibilityElement(children: .combine)
    .padding(.horizontal, 14).padding(.vertical, 10)
    .panelGlass(in: PanelView.cardShape, interactive: false)
  }

  private func batteryIcon(_ level: Double) -> String {
    let nearest = (min(100, max(0, level)) / 25).rounded() * 25
    return "battery.\(Int(nearest))percent"
  }

  private func batteryCard(_ battery: PulseSnapshot.Battery, _ percent: Double, _ power: Double?)
    -> some View
  {
    let cycles = battery.cycleCount.map { "\($0) cycles" }
    let health = battery.capacity.flatMap { $0 > 0 ? "\($0)% health" : nil }
    let time = battery.timeLeft.flatMap { $0.contains(":") ? $0 + " left" : nil }
    let watts = power.flatMap { $0 != 0 ? String(format: "%.1f W", abs($0)) : nil }
    let status = [battery.status?.capitalized, watts, time].compactMap { $0 }.joined(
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
      }.font(.system(size: 11.5))
      Spacer(minLength: 0)
      Text(String(format: "%.0f%%", percent))
        .font(.system(size: 21, weight: .semibold, design: .rounded)).monospacedDigit()
    }
    .lineLimit(1).minimumScaleFactor(0.8)
    .help(battery.health ?? "Battery").accessibilityElement(children: .combine)
    .padding(.horizontal, 14).padding(.vertical, 12)
    .panelGlass(in: PanelView.cardShape, interactive: false)
  }
}

private struct PulseProcessesView: View {
  let frame: PulseFrame
  @State private var byCPU = false

  var body: some View {
    VStack(spacing: 6) {
      HStack(spacing: 8) {
        Button(action: openMonitor) {
          Label("Top Processes", systemImage: "arrow.up.right.square")
        }.help("Open Activity Monitor")
        Spacer(minLength: 0)
        sortButton("Memory", byCPU: false, width: 72)
        sortButton("% CPU", byCPU: true, width: 62)
      }
      .font(.system(size: 11.5, weight: .semibold)).buttonStyle(.plain)
      if frame.processes.isEmpty {
        Text("No process data available").foregroundStyle(.secondary)
      } else {
        ForEach(frame.topProcesses(byCPU: byCPU)) { process in
          HStack(spacing: 8) {
            Text(process.name).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 0)
            Text(PulseFormat.memory(process.bytes)).frame(width: 72, alignment: .trailing)
            Text(process.cpu.map { String(format: "%.1f", $0) } ?? "—")
              .frame(width: 62, alignment: .trailing)
          }
          .accessibilityElement(children: .combine)
          .help("\(process.name) · PID \(process.id)")
        }
      }
    }
    .font(.system(size: 12)).monospacedDigit()
    .padding(.horizontal, 14).padding(.vertical, 12)
    .panelGlass(in: PanelView.cardShape, interactive: false)
  }

  private func sortButton(_ title: String, byCPU sort: Bool, width: CGFloat) -> some View {
    Button {
      byCPU = sort
    } label: {
      HStack(spacing: 3) {
        if byCPU == sort { Image(systemName: "chevron.down").font(.system(size: 9)) }
        Text(title)
      }.frame(width: width, alignment: .trailing).contentShape(Rectangle())
    }
    .foregroundStyle(byCPU == sort ? .primary : .secondary)
    .accessibilityLabel("Sort by " + title)
    .accessibilityAddTraits(byCPU == sort ? .isSelected : [])
  }

  private func openMonitor() {
    if let url = NSWorkspace.shared.urlForApplication(
      withBundleIdentifier: "com.apple.ActivityMonitor")
    {
      NSWorkspace.shared.open(url)
    }
  }
}

private struct PulseActions: View {
  @ObservedObject var tools: PulseTools
  let activity: PulseActivity?
  let clean: () -> Void

  var body: some View {
    VStack(spacing: 5) {
      HStack(spacing: 9) {
        indicator("Camera", "camera", activity?.camera, .green)
        indicator("Microphone", "mic", activity?.microphone, .orange)
        Spacer(minLength: 0)
        Button(action: tools.toggleAwake) {
          Label("Awake", systemImage: tools.awake ? "cup.and.saucer.fill" : "cup.and.saucer")
        }
        .foregroundStyle(tools.awake ? Color.accentColor : .primary)
        .accessibilityValue(tools.awake ? "On" : "Off")
        .help("Keep this Mac awake until switched off or Panel quits")
        Button(action: tools.toggleScreen) {
          Label("Screen", systemImage: "display")
        }
        .foregroundStyle(tools.screen ? Color.accentColor : .primary)
        .accessibilityValue(tools.screen ? "On" : "Off")
        .help("Keep the display awake until switched off or Panel quits")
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
