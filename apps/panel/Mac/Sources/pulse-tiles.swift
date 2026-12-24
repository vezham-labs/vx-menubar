import SwiftUI

struct PulseTiles: View {
  static let rowHeight: CGFloat = 100
  let frame: PulseFrame
  let history: PulseHistory
  let lag: PulseLowLag
  let linked: Bool
  let networkColors: NetworkColors
  var dashboard = false
  @State private var showNetwork = false

  private var snapshot: PulseSnapshot { frame.snapshot }

  var body: some View {
    VStack(spacing: 8) {
      HStack(spacing: 8) {
        cpu
        gpu
        if dashboard { memory }
      }
      if !dashboard {
        HStack(spacing: 8) {
          memory
          disk
        }
      }
      HStack(spacing: 8) {
        if dashboard { disk }
        network
        thermal
      }
      if showNetwork {
        PulseNetworkDetails(colors: networkColors)
      }
    }
  }

  private var cpu: some View {
    let cpu = snapshot.cpu
    let cores = cpu?.coreCount ?? 0
    let load = PulseFrame.cpuWorkload(load: cpu?.load1, cores: cores)
    var caption = [load, cores > 0 ? "\(cores) cores" : nil].compactMap { $0 }.joined(
      separator: " · ")
    if dashboard, let load1 = cpu?.load1, load1.isFinite, load1 >= 0 {
      caption += String(format: " · load avg %.1f", load1)
    }
    let efficiency = min(cpu?.perCore?.count ?? 0, max(0, cpu?.eCoreCount ?? 0))
    return PulseTile(
      title: "CPU", icon: "cpu", tint: .mint,
      detail: positiveTemperature(frame.processorTemperature),
      reading: cpu?.displayedUsage.map { "\($0)%" } ?? "—", caption: caption
    ) {
      HStack(alignment: .bottom, spacing: 3) {
        ForEach(Array((cpu?.perCore ?? []).prefix(32).enumerated()), id: \.offset) { i, value in
          RoundedRectangle(cornerRadius: 2)
            .fill(i < efficiency ? Color.blue : Color.green)
            .padding(.leading, i == efficiency && efficiency > 0 ? 3 : 0)
            .frame(height: min(18, max(2, value * 0.18)))
        }
      }.frame(maxHeight: .infinity, alignment: .bottom)
    }
    .help(frame.cpuHelp)
  }

  private var gpu: some View {
    let watts = frame.sensors.gpuWatts.map { String(format: "%.1f W", $0) }
    let caption = [PulseFrame.gpuWorkload(frame.gpu), watts].compactMap { $0 }.joined(
      separator: " · ")
    return PulseTile(
      title: "GPU", icon: "square.3.layers.3d", tint: .orange,
      detail: positiveTemperature(snapshot.thermal?.gpuTemp),
      reading: percent(frame.gpu), caption: caption
    ) {
      PulseTrend(series: history.gpu, color: .orange)
    }
    .help(frame.gpuHelp)
  }

  private var memory: some View {
    let memory = snapshot.memory
    let pressure = memory?.pressure?.lowercased() ?? ""
    var caption = [memory?.used, memory?.total].compactMap { $0.map(PulseFormat.memory) }
      .joined(separator: " / ")
    if dashboard, let swap = memory?.swapUsed {
      caption += " · \(PulseFormat.memory(swap)) swap"
    }
    return PulseTile(
      title: "Memory", icon: "memorychip", tint: .yellow,
      detail: pressure == "warn" ? "high" : pressure,
      reading: percent(memory?.usedPercent), caption: caption
    ) {
      PulseTrend(series: history.memory, color: .yellow, shaded: true)
    }
    .help(frame.memoryHelp)
  }

  private var disk: some View {
    let drive = snapshot.startupDisk
    let estimated = drive.map { $0.available > $0.free } ?? false
    let caption =
      snapshot.diskIo?.caption(dashboard: dashboard) ?? drive?.usageLabel ?? "startup disk"
    return PulseTile(
      title: estimated ? "Available" : "Free space", icon: "internaldrive", tint: .blue,
      detail: drive.map { PulseFormat.storage($0.total) } ?? "",
      reading: drive.map { PulseFormat.storage($0.available) } ?? "—",
      caption: caption
    ) {
      if let drive {
        ProgressView(value: Double(min(drive.used, drive.total)), total: Double(drive.total))
          .tint(drive.isLowSpace ? Color.red : Color.blue)
          .accessibilityLabel(drive.isLowSpace ? "Storage used, low free space" : "Storage used")
      }
    }
    .help(frame.storageHelp)
  }

  private var network: some View {
    Button {
      showNetwork.toggle()
    } label: {
      PulseTile(
        title: "Network", icon: "globe", tint: .cyan, detail: frame.connection ?? "",
        reading: frame.speed?.downloadText ?? "—",
        caption: frame.speed.map { "↑ " + $0.uploadText } ?? "measuring…", captionWidth: 73,
        expanded: showNetwork
      ) {
        PulseTrend(
          series: history.download, color: networkColors.download.color,
          secondary: history.upload, secondaryColor: networkColors.upload.color)
      }
      .contentShape(RoundedRectangle(cornerRadius: 21))
    }
    .buttonStyle(.plain)
    .help("Network by App and Speed Test")
    .accessibilityHint(showNetwork ? "Close network details" : "Show Network by App and Speed Test")
    .overlay(alignment: .bottomTrailing) {
      PulseLowLagButton(lag: lag, linked: linked)
        .padding(.trailing, 10).padding(.bottom, 7)
    }
  }

  private var thermal: some View {
    let temp = frame.temperature
    let peak = temp == nil ? nil : history.peak.map { "5-min peak " + positiveTemperature($0) }
    let source = frame.thermalState == "fair" ? "macOS fair" : temp?.sensor
    return PulseTile(
      title: "Thermal", icon: "thermometer.medium", tint: .mint,
      detail: temp == nil ? "" : frame.temperatureBand,
      reading: temp.map { positiveTemperature($0.degrees) } ?? frame.thermalState,
      caption: temp == nil
        ? "macOS thermal state" : [source, peak].compactMap { $0 }.joined(separator: " · ")
    ) {
      if let temp {
        ProgressView(value: min(100, temp.degrees), total: 100)
          .tint(.mint).accessibilityHidden(true)
      }
    }
    .help(
      [snapshot.hardware?.cpuModel, temp?.sensor, "macOS pressure \(frame.thermalState)", peak]
        .compactMap { $0 }.joined(separator: " · "))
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
  var expanded: Bool?
  @ViewBuilder let plot: () -> Plot

  var body: some View {
    VStack(alignment: .leading, spacing: 3) {
      HStack(spacing: 4) {
        Image(systemName: icon).foregroundStyle(tint)
        Text(title).fontWeight(.semibold).layoutPriority(1)
        if let expanded {
          Image(systemName: expanded ? "chevron.up" : "chevron.down")
            .font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
        }
        Spacer(minLength: 0)
        if !detail.isEmpty {
          Text(detail).font(.caption.weight(.medium)).monospacedDigit()
        }
      }.font(.system(size: 12))
      Text(reading).font(.system(size: 21, weight: .semibold, design: .rounded))
        .monospacedDigit()
      plot().frame(maxWidth: .infinity).frame(height: 18)
      Text(caption).font(.caption).foregroundStyle(.secondary)
        .frame(maxWidth: captionWidth, alignment: .leading)
    }
    .lineLimit(1).minimumScaleFactor(0.76)
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, 12).padding(.vertical, 9)
    .frame(height: PulseTiles.rowHeight)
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
  var shaded = false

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
        if shaded, points.count > 1, let first = points.first, let last = points.last {
          var area = paths.solid
          area.addLine(to: CGPoint(x: last.x, y: size.height))
          area.addLine(to: CGPoint(x: first.x, y: size.height))
          area.closeSubpath()
          context.fill(
            area,
            with: .linearGradient(
              Gradient(colors: [tint.opacity(0.32), tint.opacity(0.03)]),
              startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
        }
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
