import SwiftUI

extension PulseSnapshot {
  // Prioritize persistent problems on ties so short CPU bursts do not hide them.
  func headline(_ health: PulseHealth?, sustainedCPU: Bool) -> String? {
    if driveHealth == .failing { return "Drive failure risk · back up this Mac" }
    if sustainedCPU { return "High CPU use · check Top Processes" }
    guard let issue = health?.factors.max(by: { $0.points < $1.points }) else { return nil }
    switch issue.name {
    case "low disk space", "limited disk space":
      guard let disk = startupDisk else { return nil }
      return "\(PulseFormat.storage(disk.free)) free on the startup disk"
    case "critical memory pressure": return "Critical memory pressure"
    case "memory pressure": return "High memory pressure"
    case "CPU load": return "High CPU use"
    case "CPU temperature": return "High CPU temperature"
    case "battery capacity": return "Reduced battery capacity"
    case "battery cycles": return "High battery cycle count"
    default: return issue.name
    }
  }
}

struct PulseSummary: View {
  let frame: PulseFrame
  let history: PulseHistory
  var openDashboard: (() -> Void)?
  var minimumHeight: CGFloat?
  @State private var showDetails = false

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(alignment: .top, spacing: 4) {
        Button {
          showDetails.toggle()
        } label: {
          heading
        }
        .buttonStyle(.plain)
        .accessibilityHint(showDetails ? "Hide sensor details" : "Show sensor details")
        if let openDashboard {
          Button(action: openDashboard) {
            Label("Open Pulse Dashboard", systemImage: "arrow.up.left.and.arrow.down.right")
              .labelStyle(.iconOnly).frame(width: 24, height: 24)
              .contentShape(.circle)
          }
          .buttonStyle(.plain)
          .help("Open Pulse in a separate window")
          .padding(.top, 12)
        }
      }
      .padding(.horizontal, 14)
      .frame(minHeight: minimumHeight)
      if showDetails {
        PulseDetails(frame: frame, history: history).padding(.bottom, 10)
      }
    }
    .panelGlass(in: PanelView.cardShape, interactive: false)
  }

  private func healthColor(_ score: Int?) -> Color {
    guard let score else { return .secondary }
    switch score {
    case ..<45: return .red
    case ..<65: return .orange
    default: return .mint
    }
  }

  private var heading: some View {
    let snapshot = frame.snapshot
    let assessment = frame.health
    let score = assessment?.score
    let hardware = snapshot.hardware
    let specs = [
      hardware?.cpuModel?.replacingOccurrences(of: "Apple ", with: ""),
      hardware?.totalRam?.replacingOccurrences(of: ".0 GB", with: " GB"),
      hardware?.osVersion, snapshot.uptime.map { "up " + $0 },
    ].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "  ·  ")
    return VStack(alignment: .leading, spacing: 4) {
      HStack(spacing: 6) {
        Image(systemName: "waveform.path.ecg").foregroundStyle(healthColor(score))
        Text("Pulse").font(.headline)
        Image(systemName: showDetails ? "chevron.up" : "chevron.down").font(.caption2)
          .foregroundStyle(.secondary)
        Spacer(minLength: 4)
        if let score {
          Text(String(score)).font(.system(size: 23, weight: .semibold, design: .rounded))
            .monospacedDigit()
          Text(assessment?.label ?? "").font(.callout).lineLimit(1)
            .minimumScaleFactor(0.8)
        }
      }
      if let issue = snapshot.headline(assessment, sustainedCPU: history.cpuLoad.active) {
        Label(issue, systemImage: "exclamationmark.triangle.fill")
          .font(.callout.weight(.medium)).lineLimit(1).minimumScaleFactor(0.83)
          .foregroundStyle(snapshot.driveHealth == .failing ? Color.red : Color.primary)
      }
      Text(specs.isEmpty ? "This Mac" : specs).font(.caption).foregroundStyle(.secondary)
        .lineLimit(1).minimumScaleFactor(0.8)
    }
    .help(assessment?.explanation ?? "Click for sensor details.")
    .accessibilityElement(children: .combine)
    .padding(.vertical, 10).contentShape(Rectangle())
  }
}
