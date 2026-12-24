import AppKit

enum PulseLayout: String, CaseIterable, Codable, Sendable {
  case stacked = "Stacked"
  case columns = "Columns"
}

enum PulseMetric: String, CaseIterable, Codable, Sendable {
  case none = "None"
  case processor = "CPU usage"
  case memory = "RAM usage"
  case swap = "Swap used"
  case pressure = "Memory pressure"
  case gpu = "GPU usage"
  case disk = "Free disk space"
  case usedDisk = "Disk space used"
  case temperature = "CPU temperature"
  case systemPower = "System power"
  case fanSpeed = "Fan speed (RPM)"
  case battery = "Battery level"
  case batteryTime = "Battery time remaining"
  case watts = "Battery power"
  case charging = "Charging status"
  case chargingPower = "Charging power"
  case accessory = "Accessory battery"

  static let limit = 4

  static func selected(_ slots: [Self]) -> [Self] {
    var seen = Set<Self>()
    return slots.prefix(limit).filter { $0 != .none && seen.insert($0).inserted }
  }

  var interval: Int {
    switch self {
    case .none, .processor: 1
    case .memory, .gpu: 2
    case .swap, .pressure, .temperature, .systemPower, .fanSpeed: 4
    case .battery, .batteryTime, .watts, .charging, .chargingPower: 8
    case .disk, .usedDisk, .accessory: 32
    }
  }
}

struct PulseMenuSample: Sendable {
  var cpu: Double?
  var memory: Double?
  var swap: UInt64?
  var pressure: Int32?
  var gpu: Double?
  var disk: UInt64?
  var usedDisk: UInt64?
  var temperature: Double?
  var battery: Int?
  var batteryTime: String?
  var watts: Double?
  var chargingPower: Double?
  var charging: String?
  var accessory: Int?
  var systemWatts: Double?
  var fanRPM: Int?

  func title(_ metric: PulseMetric) -> String {
    func percent(_ v: Double?) -> String { v.map { String(format: "%.0f%%", $0) } ?? "—" }
    switch metric {
    case .none: return ""
    case .processor: return "CPU " + percent(cpu)
    case .memory: return "RAM " + percent(memory)
    case .swap: return "Swap " + (swap.map(PulseFormat.memory) ?? "—")
    case .pressure:
      return "RAM " + (pressure.flatMap { [1: "Normal", 2: "High", 4: "Critical"][$0] } ?? "—")
    case .gpu: return "GPU " + percent(gpu)
    case .disk: return "Free " + (disk.map(PulseFormat.storage) ?? "—")
    case .usedDisk: return "Used " + (usedDisk.map(PulseFormat.storage) ?? "—")
    case .temperature: return "CPU " + (temperature.map { String(format: "%.0f°C", $0) } ?? "—")
    case .systemPower: return "Sys " + (systemWatts.map { String(format: "%.1f W", $0) } ?? "—")
    case .fanSpeed: return "Fan " + (fanRPM.map { "\($0) RPM" } ?? "—")
    case .battery: return "Bat " + (battery.map { "\($0)%" } ?? "—")
    case .batteryTime: return batteryTime ?? "Time —"
    case .watts: return "Bat " + (watts.map { String(format: "%.1f W", $0) } ?? "—")
    case .charging: return charging ?? "Charge —"
    case .chargingPower: return "In " + (chargingPower.map { String(format: "%.1f W", $0) } ?? "—")
    case .accessory: return "BT " + (accessory.map { "\($0)%" } ?? "—")
    }
  }
}

extension NetworkSpeedDisplay {
  static func readings(
    _ sample: PulseMenuSample?, metrics: [PulseMetric], speed: NetworkSpeed?, withSpeed: Bool,
    trailingIcon: Bool = false, colors: NetworkColors = NetworkColors(),
    layout: PulseLayout = .stacked
  ) -> NSAttributedString {
    let selected = PulseMetric.selected(metrics)
    guard withSpeed || !selected.isEmpty else { return NSAttributedString(string: "") }
    let readings = sample ?? PulseMenuSample()
    let stacked = layout == .stacked
    let multi = withSpeed || (stacked && selected.count > 1)
    var rows = Array(repeating: "", count: multi ? 2 : 1)
    let style = NSMutableParagraphStyle()
    style.tabStops = []
    // vx-bot/NOTE: Fixed column ends keep adjacent status items still as values change.
    var right: CGFloat = 0
    if withSpeed {
      // 999 MB/s is the widest three-digit rate at 9.5 pt.
      right = 46
      style.addTabStop(NSTextTab(textAlignment: .right, location: right))
      rows[0] = "\t" + (speed?.downloadText ?? "—")
      rows[1] = "\t" + (speed?.uploadText ?? "—")
    }
    let perColumn = stacked ? 2 : 1
    let rateWidth = rows[0].utf16.count
    for index in stride(from: 0, to: selected.count, by: perColumn) {
      let pair = selected[index..<min(index + perColumn, selected.count)]
      let compact = pair.allSatisfy {
        [.processor, .memory, .gpu, .battery, .accessory].contains($0)
      }
      right += (compact ? 56 : 77) * (multi && stacked ? 1 : 1.25)
      style.addTabStop(NSTextTab(textAlignment: .right, location: right))
      for (row, metric) in pair.enumerated() {
        rows[row] += "\t" + readings.title(metric)
      }
    }
    if trailingIcon {
      // vx-bot/NOTE: A final tab reserves room before the icon without moving the columns.
      // The first row always reaches the last column, even with an odd number of metrics.
      style.addTabStop(NSTextTab(textAlignment: .left, location: right + 4))
      rows[0] += "\t"
    }
    if multi {
      style.minimumLineHeight = 10
      style.maximumLineHeight = 10
    }
    let title = NSMutableAttributedString(
      string: rows.joined(separator: "\n"),
      attributes: [
        .font: NSFont.monospacedDigitSystemFont(ofSize: multi ? 9.5 : 12, weight: .medium),
        .paragraphStyle: style, .baselineOffset: multi ? -4.25 : 0.0,
      ])
    if withSpeed, !stacked, !selected.isEmpty {
      // vx-bot/NOTE: Center one row of metrics next to the two stacked network rates.
      title.addAttributes(
        [
          .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
          .baselineOffset: -8.5,
        ],
        range: NSRange(location: rateWidth, length: rows[0].utf16.count - rateWidth))
    }
    if withSpeed, colors.useInMenuBar, let speed {
      // vx-bot/NOTE: Each row begins with one tab. Use the row offsets even when
      // both rates have the same text, and keep the other menu readings untinted.
      title.addAttribute(
        .foregroundColor, value: colors.download.native,
        range: NSRange(location: 1, length: speed.downloadText.utf16.count))
      title.addAttribute(
        .foregroundColor, value: colors.upload.native,
        range: NSRange(location: rows[0].utf16.count + 2, length: speed.uploadText.utf16.count))
    }
    return title
  }
}
