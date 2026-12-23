import Darwin
import Foundation

struct PulseProcessSystem: Sendable {
  static let report = PulseSystemReport<Self>(
    .topSystem, interval: .seconds(60), parseSample: parse)

  struct Identity: Equatable, Sendable {
    let uid: uid_t
    let name: String
    let started: UInt64

    static func read(_ pid: Int32) -> Self? {
      var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
      var info = kinfo_proc()
      var size = MemoryLayout<kinfo_proc>.stride
      guard pid > 1, sysctl(&mib, 4, &info, &size, nil, 0) == 0,
        size == MemoryLayout<kinfo_proc>.stride, info.kp_proc.p_pid == pid,
        info.kp_proc.p_stat != SZOMB, info.kp_proc.p_stat != 0,
        info.kp_eproc.e_pcred.p_ruid == 0, info.kp_eproc.e_pcred.p_svuid == 0
      else { return nil }
      let time = info.kp_proc.p_un.__p_starttime
      guard time.tv_sec > 0, (0..<1_000_000).contains(time.tv_usec) else { return nil }
      let name = withUnsafeBytes(of: info.kp_proc.p_comm) {
        String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
      }
      guard !name.isEmpty else { return nil }
      return Self(
        uid: info.kp_eproc.e_ucred.cr_uid, name: name,
        started: UInt64(time.tv_sec) * 1_000_000 + UInt64(time.tv_usec))
    }
  }

  struct Entry: Sendable {
    let pid: Int32
    let identity: Identity
    let bytes: UInt64
  }

  struct CPU: Sendable {
    let percentages: [Int32: (Identity, Double)]
    let sampled: ContinuousClock.Instant

    static func decode(_ data: Data, entries: [Entry]) -> Self? {
      var values: [Int32: (Identity, Double)] = [:]
      let maximum = Double(ProcessInfo.processInfo.processorCount) * 100
      for line in String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline) {
        let fields = line.split(whereSeparator: \.isWhitespace)
        guard fields.count == 3, let pid = Int32(fields[0]), let uid = uid_t(fields[1]),
          let entry = entries.first(where: { $0.pid == pid && $0.identity.uid == uid }),
          let percentage = Double(fields[2]), percentage.isFinite,
          (0...maximum).contains(percentage)
        else { continue }
        values[pid] = (entry.identity, percentage)
      }
      return values.isEmpty ? nil : Self(percentages: values, sampled: .now)
    }

    func percentage(for entry: Entry, at now: ContinuousClock.Instant) -> Double? {
      guard now >= sampled, now - sampled <= .seconds(5),
        let (identity, value) = percentages[entry.pid], entry.identity == identity
      else { return nil }
      return value
    }
  }

  let entries: [Entry]
  let sampled: ContinuousClock.Instant
  private let cpuReport: PulseSystemReport<CPU>?

  private init(entries: [Entry], sampled: ContinuousClock.Instant) {
    self.entries = entries
    self.sampled = sampled
    self.cpuReport =
      entries.isEmpty
      ? nil
      : PulseSystemReport(.systemCPU(entries), interval: .seconds(2)) {
        CPU.decode($0, entries: entries)
      }
  }

  static func parse(_ data: Data, started: Date) -> Self? {
    decode(data, started: started, identify: Identity.read)
  }

  static func decode(_ data: Data, started: Date, identify: (Int32) -> Identity?) -> Self? {
    let lines = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline)
    guard
      let header = lines.firstIndex(where: {
        $0.split(whereSeparator: \.isWhitespace) == ["PID", "UID", "MEM"]
      })
    else { return nil }
    var entries: [Entry] = []
    var seen: Set<Int32> = []
    let before = started.timeIntervalSince1970 * 1_000_000
    for line in lines[(header + 1)...].prefix(32) {
      let columns = line.split(whereSeparator: \.isWhitespace)
      // vx-bot/NOTE: Only accept system-owned tasks that predate the report.
      // Process names come from the kernel after verifying ownership.
      guard columns.count == 3, let pid = Int32(columns[0]), pid > 1,
        let uid = uid_t(columns[1]), uid < 500,
        let bytes = footprint(columns[2]), bytes > 0,
        let identity = identify(pid), identity.uid == uid,
        identity.started > 0, Double(identity.started) < before,
        seen.insert(pid).inserted
      else { continue }
      entries.append(Entry(pid: pid, identity: identity, bytes: bytes))
    }
    return Self(entries: entries, sampled: .now)
  }

  private static func footprint(_ token: Substring) -> UInt64? {
    guard let unit = token.last, let value = Double(token.dropLast()), value.isFinite,
      value > 0, value < 1_000_000
    else { return nil }
    let multiplier: Double
    switch unit {
    case "B": multiplier = 1
    case "K": multiplier = 1024
    case "M": multiplier = 1_048_576
    case "G": multiplier = 1_073_741_824
    case "T": multiplier = 1_099_511_627_776
    default: return nil
    }
    return UInt64(value * multiplier)
  }

  func liveRows(excluding current: [Int32: PulseProcesses.Reading]) -> [PulseProcess] {
    guard ContinuousClock.now - sampled <= .seconds(65),
      entries.contains(where: { current[$0.pid] == nil })
    else { return [] }
    return rows(excluding: current, cpu: cpuReport?.current())
  }

  func rows(
    excluding current: [Int32: PulseProcesses.Reading], cpu: CPU? = nil,
    now: ContinuousClock.Instant = .now, identify: (Int32) -> Identity? = Identity.read
  ) -> [PulseProcess] {
    // vx-bot/NOTE: Revalidate identity on every frame. Allow a bounded refresh
    // to finish, but don't show an old snapshot after a long sleep or menu closure.
    guard now - sampled <= .seconds(65) else { return [] }
    return entries.compactMap { entry in
      guard current[entry.pid] == nil, identify(entry.pid) == entry.identity else { return nil }
      return PulseProcess(
        id: entry.pid, name: entry.identity.name, bytes: entry.bytes,
        cpu: cpu?.percentage(for: entry, at: now),
        start: entry.identity.started, category: .system, isSystemSnapshot: true)
    }
  }
}
