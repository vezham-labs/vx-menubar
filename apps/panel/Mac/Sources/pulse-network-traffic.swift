import AppKit

struct PulseNetworkCounter: Sendable {
  struct App: Hashable, Sendable {
    let name: String
    var url: URL?
  }

  let pid: Int32
  let start: UInt64?
  let app: App
  let received: UInt64
  let sent: UInt64

  static func parse(
    _ data: Data, identify: (Int32, String) -> (UInt64?, App) = identify
  ) throws -> [Int32: Self] {
    let rows = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline)
    let header = rows.first?.split(separator: ",")
    guard header == ["bytes_in", "bytes_out"] || header == ["bytes_out", "bytes_in"] else {
      throw POSIXError(.ENODATA)
    }
    var result = [Int32: Self]()
    for row in rows.dropFirst() {
      // vx-bot/NOTE: nettop writes unescaped process names. Split the two
      // numeric columns from the right to preserve commas and dots in names.
      let fields = row.dropLast(row.last == "," ? 1 : 0).split(
        separator: ",", omittingEmptySubsequences: false)
      guard fields.count >= 3,
        let first = UInt64(fields[fields.count - 2]), let second = UInt64(fields[fields.count - 1])
      else { continue }
      let process = fields.dropLast(2).joined(separator: ",")
      guard let dot = process.lastIndex(of: "."), dot != process.startIndex,
        let pid = Int32(process[process.index(after: dot)...]), pid > 0
      else { continue }
      let (start, app) = identify(pid, String(process[..<dot]))
      result[pid] = Self(
        pid: pid, start: start, app: app, received: header?.first == "bytes_in" ? first : second,
        sent: header?.first == "bytes_in" ? second : first)
    }
    return result
  }

  private static func identify(_ pid: Int32, name: String) -> (UInt64?, App) {
    let start = PulseProcesses.usage(pid)?.ri_proc_start_abstime
    var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
    let size = proc_pidpath(pid, &path, UInt32(path.count))
    guard size > 0 else { return (start, App(name: name)) }
    let location = String(
      decoding: path.prefix(Int(size)).map(UInt8.init(bitPattern:)), as: UTF8.self)
    // vx-bot/NOTE: Attribute embedded helpers to the outer application bundle.
    guard let boundary = location.range(of: ".app/Contents/") else {
      return (start, App(name: name))
    }
    let app = URL(
      fileURLWithPath: String(location[..<boundary.lowerBound]) + ".app", isDirectory: true)
    return (start, App(name: app.deletingPathExtension().lastPathComponent, url: app))
  }
}

struct PulseNetworkHistory: Sendable {
  enum Window: Int, CaseIterable {
    case live = 0
    case fifteenSeconds = 15
    case minute = 60
    case fiveMinutes = 300

    var title: String {
      switch self {
      case .live: "Live"
      case .fifteenSeconds: "15 sec"
      case .minute: "1 min"
      case .fiveMinutes: "5 min"
      }
    }
  }

  struct Row: Identifiable {
    let id: PulseNetworkCounter.App
    let rate: NetworkSpeed
    var total: Double { rate.download + rate.upload }
  }

  private struct Bytes {
    var received = 0.0
    var sent = 0.0
  }

  private struct Sample {
    let start: ContinuousClock.Instant
    let end: ContinuousClock.Instant
    let bytes: [PulseNetworkCounter.App: Bytes]
  }

  private var samples = [Sample]()
  private var previous: (rows: [Int32: PulseNetworkCounter], time: ContinuousClock.Instant)?

  var ready: Bool { !samples.isEmpty }

  mutating func append(
    _ rows: [Int32: PulseNetworkCounter], at now: ContinuousClock.Instant = .now
  ) {
    defer { previous = (rows, now) }
    guard let previous, now > previous.time, now - previous.time <= .seconds(5) else {
      samples.removeAll()
      return
    }
    var bytes = [PulseNetworkCounter.App: Bytes]()
    for (pid, row) in rows {
      guard let last = previous.rows[pid], last.start == row.start, last.app == row.app,
        row.received >= last.received, row.sent >= last.sent,
        row.received > last.received || row.sent > last.sent
      else { continue }
      bytes[row.app, default: Bytes()].received += Double(row.received - last.received)
      bytes[row.app, default: Bytes()].sent += Double(row.sent - last.sent)
    }
    samples.removeAll { now - $0.end >= .seconds(Window.fiveMinutes.rawValue) }
    samples.append(Sample(start: previous.time, end: now, bytes: bytes))
  }

  func rows(in window: Window) -> [Row] {
    guard let last = samples.last else { return [] }
    let from = window == .live ? last.start : last.end - .seconds(window.rawValue)
    var sum = [PulseNetworkCounter.App: Bytes]()
    var elapsed = 0.0
    for sample in samples.reversed() {
      guard sample.end > from else { break }
      let covered = seconds(sample.end - max(from, sample.start))
      let fraction = covered / seconds(sample.end - sample.start)
      elapsed += covered
      for (app, bytes) in sample.bytes {
        sum[app, default: Bytes()].received += bytes.received * fraction
        sum[app, default: Bytes()].sent += bytes.sent * fraction
      }
    }
    return sum.map { app, bytes in
      Row(
        id: app,
        rate: NetworkSpeed(download: bytes.received / elapsed, upload: bytes.sent / elapsed))
    }.sorted {
      if $0.total != $1.total { return $0.total > $1.total }
      return $0.id.name.localizedStandardCompare($1.id.name) == .orderedAscending
    }
  }

  private func seconds(_ duration: Duration) -> Double {
    let parts = duration.components
    return Double(parts.seconds) + Double(parts.attoseconds) / 1e18
  }
}
