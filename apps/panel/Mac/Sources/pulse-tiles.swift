import SwiftUI

struct PulseTiles: View {
  let frame: PulseFrame
  let history: PulseHistory
  let lag: PulseLowLag
  let linked: Bool
  let networkColors: NetworkColors

  private var snapshot: PulseSnapshot { frame.snapshot }

  var body: some View {
    VStack(spacing: 8) {
      HStack(spacing: 8) {
        cpu
        gpu
      }
      HStack(spacing: 8) {
        memory
        disk
      }
      HStack(spacing: 8) {
        network
        thermal
      }
    }
  }

  private var cpu: some View {
    let cpu = snapshot.cpu
    let cores = cpu?.coreCount ?? 0
    let load = PulseFrame.workload(cpu?.usage)
    let caption = [load, cores > 0 ? "\(cores) cores" : nil].compactMap { $0 }.joined(
      separator: " · ")
    return PulseTile(
      title: "CPU", icon: "cpu", tint: .mint,
      detail: positiveTemperature(frame.sensors.cpuTemperature ?? snapshot.thermal?.cpuTemp),
      reading: percent(cpu?.usage), caption: caption
    ) {
      HStack(alignment: .bottom, spacing: 3) {
        ForEach(Array((cpu?.perCore ?? []).prefix(32).enumerated()), id: \.offset) { i, value in
          RoundedRectangle(cornerRadius: 2)
            .fill(i < (cpu?.eCoreCount ?? 0) ? Color.cyan : Color.mint)
            .frame(height: min(18, max(2, value * 0.18)))
        }
      }.frame(maxHeight: .infinity, alignment: .bottom)
        .help(cpu?.perCoreEstimated == true ? "Estimated per-core usage" : "Per-core usage")
    }
  }

  private var gpu: some View {
    let watts = frame.sensors.gpuWatts.map { String(format: "%.1f W", $0) }
    let caption = [PulseFrame.workload(frame.gpu), watts].compactMap { $0 }.joined(separator: " · ")
    return PulseTile(
      title: "GPU", icon: "square.3.layers.3d", tint: .orange,
      detail: positiveTemperature(snapshot.thermal?.gpuTemp),
      reading: percent(frame.gpu), caption: caption
    ) {
      PulseTrend(series: history.gpu, color: .orange)
    }
  }

  private var memory: some View {
    let memory = snapshot.memory
    let pressure = memory?.pressure ?? ""
    let caption = [memory?.used, memory?.total].compactMap { $0.map(PulseFormat.memory) }
      .joined(separator: " / ")
    return PulseTile(
      title: "Memory", icon: "memorychip", tint: .yellow,
      detail: pressure == "warn" ? "High" : pressure.capitalized,
      reading: percent(memory?.usedPercent), caption: caption
    ) {
      PulseTrend(series: history.memory, color: .yellow)
    }
  }

  private var disk: some View {
    let drive = snapshot.startupDisk
    let rates = [
      snapshot.diskIo?.readRate.map { String(format: "R %.1f", $0) },
      snapshot.diskIo?.writeRate.map { String(format: "W %.1f", $0) },
    ].compactMap { $0 }.joined(separator: " · ")
    return PulseTile(
      title: "Free space", icon: "internaldrive", tint: .blue,
      detail: drive.map { PulseFormat.storage($0.total) } ?? "",
      reading: drive.map { PulseFormat.storage($0.free) } ?? "—",
      caption: rates.isEmpty ? "Startup disk" : rates + " MB/s"
    ) {
      if let drive {
        ProgressView(value: Double(min(drive.used, drive.total)), total: Double(drive.total))
          .tint(.blue).accessibilityLabel("Storage used")
      }
    }
  }

  private var network: some View {
    PulseTile(
      title: "Network", icon: "globe", tint: .cyan, detail: frame.connection ?? "",
      reading: frame.speed?.downloadText ?? "—",
      caption: frame.speed.map { "↑ " + $0.uploadText } ?? "Measuring…", captionWidth: 73
    ) {
      PulseTrend(
        series: history.download, color: networkColors.download.color,
        secondary: history.upload, secondaryColor: networkColors.upload.color)
    }
    .overlay(alignment: .bottomTrailing) {
      PulseLowLagButton(lag: lag, linked: linked)
        .padding(.trailing, 10).padding(.bottom, 7)
    }
  }

  private var thermal: some View {
    let temp = frame.temperature
    let peak = history.peak.map { " · Peak " + positiveTemperature($0) } ?? ""
    return PulseTile(
      title: "Thermal", icon: "thermometer.medium", tint: .mint,
      detail: temp == nil ? "" : frame.thermalState,
      reading: temp.map { positiveTemperature($0.degrees) } ?? frame.thermalState,
      caption: temp.map { $0.sensor + peak } ?? "macOS thermal state"
    ) {
      if let temp {
        ProgressView(value: min(100, temp.degrees), total: 100)
          .tint(.mint).accessibilityHidden(true)
      }
    }
  }

  private func percent(_ value: Double?) -> String {
    guard let value, (0...100).contains(value) else { return "—" }
    return String(format: "%.0f%%", value)
  }

  private func positiveTemperature(_ value: Double?) -> String {
    guard let value, value > 0 else { return "" }
    return String(format: "%.0f°C", value)
  }
}

private struct PulseTile<Plot: View>: View {
  let title: String
  let icon: String
  let tint: Color
  let detail: String
  let reading: String
  let caption: String
  var captionWidth: CGFloat = .infinity
  @ViewBuilder let plot: () -> Plot

  var body: some View {
    VStack(alignment: .leading, spacing: 3) {
      HStack(spacing: 4) {
        Image(systemName: icon).foregroundStyle(tint)
        Text(title).fontWeight(.semibold).layoutPriority(1)
        Spacer(minLength: 0)
        Text(detail).font(.caption)
      }.font(.system(size: 12))
      Text(reading).font(.system(size: 21, weight: .semibold, design: .rounded))
        .monospacedDigit()
      plot().frame(maxWidth: .infinity).frame(height: 18)
      Text(caption).font(.caption).foregroundStyle(.secondary)
        .frame(maxWidth: captionWidth, alignment: .leading)
    }
    .lineLimit(1).minimumScaleFactor(0.76)
    .frame(maxWidth: .infinity, alignment: .leading).frame(height: 82)
    .padding(.horizontal, 12).padding(.vertical, 9)
    .panelGlass(in: RoundedRectangle(cornerRadius: 21), interactive: false)
    .accessibilityElement(children: .combine)
  }
}

struct PulseTrend: View {
  let series: [Double]
  let color: Color
  var secondary = [Double]()
  var secondaryColor: Color = .red
  var autoscale = false

  private static let lineWidth: CGFloat = 1.8

  // vx-bot/NOTE: Compare positions after scaling. A crossing or a shared point
  // alone isn't an overlap. Keep adjacent segments together so dashes continue.
  static func paths(_ points: [CGPoint], over reference: [CGPoint]) -> (solid: Path, shared: Path) {
    var solid = Path()
    var shared = Path()
    var previous: Bool?
    let aligned = points.count == reference.count
    for i in points.indices.dropFirst() {
      let overlaps =
        aligned
        && abs(points[i - 1].y - reference[i - 1].y) <= lineWidth / 2
        && abs(points[i].y - reference[i].y) <= lineWidth / 2
      if overlaps {
        if previous != true { shared.move(to: points[i - 1]) }
        shared.addLine(to: points[i])
      } else {
        if previous != false { solid.move(to: points[i - 1]) }
        solid.addLine(to: points[i])
      }
      previous = overlaps
    }
    return (solid, shared)
  }

  var body: some View {
    Canvas { context, size in
      let maximum =
        secondary.isEmpty && !autoscale ? 100 : max(series.max() ?? 0, secondary.max() ?? 0, 1)
      var reference = [CGPoint]()
      for (values, tint) in [(series, color), (secondary, secondaryColor)] where !values.isEmpty {
        let step = (size.width - 4) / CGFloat(max(values.count - 1, 1))
        let points = values.enumerated().map { i, value in
          CGPoint(
            x: size.width - 2 - CGFloat(values.count - 1 - i) * step,
            y: 1 + (size.height - 2) * (1 - min(1, value / maximum)))
        }
        let paths = Self.paths(points, over: reference)
        context.stroke(
          paths.solid, with: .color(tint),
          style: StrokeStyle(lineWidth: Self.lineWidth, lineCap: .round, lineJoin: .round))
        if !paths.shared.isEmpty {
          context.stroke(
            paths.shared, with: .color(tint),
            style: StrokeStyle(lineWidth: Self.lineWidth, lineJoin: .round, dash: [3, 3]))
        }
        if let last = points.last {
          context.fill(
            Path(ellipseIn: CGRect(x: last.x - 2, y: last.y - 2, width: 4, height: 4)),
            with: .color(tint))
        }
        reference = points
      }
    }.accessibilityHidden(true)
  }
}
