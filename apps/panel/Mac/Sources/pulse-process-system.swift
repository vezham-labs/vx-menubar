import Darwin
import Foundation

struct PulseProcessSystem: Sendable {
  struct Identity: Equatable, Sendable {
    let uid: uid_t
    let name: String
    let started: UInt64
    var sessionParent: Int32?
    var parentStarted: UInt64?

    static func read(_ pid: Int32) -> Self? {
      guard let process = Metadata.read(pid), process.uid < 500, process.savedUID == 0 else {
        return nil
      }
      if process.realUID == 0 {
        return Self(uid: process.uid, name: process.name, started: process.started)
      }
      guard process.uid == 0, process.realUID == getuid(), process.name == "login",
        let parent = Metadata.read(process.parent)
      else { return nil }
      return session(process, parent: parent, path: PulseProcessControl.path(pid), user: getuid())
    }

    // vx-bot/NOTE: login runs as root between a terminal and its shell.
    // Require the system binary and same-user owner, never just the process name.
    static func session(_ child: Metadata, parent: Metadata, path: String?, user: uid_t) -> Self? {
      guard user != 0, child.pid > 1, child.parent > 1, child.pid != child.parent,
        child.uid == 0, child.savedUID == 0, child.realUID == user,
        child.name == "login", path == "/usr/bin/login",
        parent.pid == child.parent, parent.uid == user, parent.realUID == user,
        parent.savedUID == user, parent.started > 0, parent.started <= child.started
      else { return nil }
      return Self(
        uid: child.uid, name: child.name, started: child.started,
        sessionParent: parent.pid, parentStarted: parent.started)
    }
  }

  struct Metadata {
    let pid: Int32
    let parent: Int32
    let name: String
    let uid: uid_t
    let realUID: uid_t
    let savedUID: uid_t
    let started: UInt64

    static func read(_ pid: Int32) -> Self? {
      var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
      var info = kinfo_proc()
      var size = MemoryLayout<kinfo_proc>.stride
      guard pid > 1, sysctl(&mib, 4, &info, &size, nil, 0) == 0,
        size == MemoryLayout<kinfo_proc>.stride, info.kp_proc.p_pid == pid,
        info.kp_proc.p_stat != SZOMB, info.kp_proc.p_stat != 0
      else { return nil }
      let time = info.kp_proc.p_un.__p_starttime
      guard time.tv_sec > 0, (0..<1_000_000).contains(time.tv_usec) else { return nil }
      let name = withUnsafeBytes(of: info.kp_proc.p_comm) {
        String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
      }
      guard !name.isEmpty else { return nil }
      return Self(
        pid: pid, parent: info.kp_eproc.e_ppid, name: name,
        uid: info.kp_eproc.e_ucred.cr_uid, realUID: info.kp_eproc.e_pcred.p_ruid,
        savedUID: info.kp_eproc.e_pcred.p_svuid,
        started: UInt64(time.tv_sec) * 1_000_000 + UInt64(time.tv_usec))
    }
  }

  struct Entry: Sendable {
    let pid: Int32
    let identity: Identity
    let bytes: UInt64
    let cpu: Double?
  }

  let entries: [Entry]
  let sampled: ContinuousClock.Instant

  static func parse(_ data: Data, started: Date, includeCPU: Bool) -> Self? {
    decode(data, started: started, includeCPU: includeCPU, identify: Identity.read)
  }

  static func decode(
    _ data: Data, started: Date, includeCPU: Bool, identify: (Int32) -> Identity?
  ) -> Self? {
    let sampled = ContinuousClock.now
    let lines = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline)
    guard
      let header = lines.firstIndex(where: {
        $0.split(whereSeparator: \.isWhitespace) == ["PID", "UID", "MEM", "%CPU"]
      })
    else { return nil }

    var entries: [Entry] = []
    var seen: Set<Int32> = []
    let before = started.timeIntervalSince1970 * 1_000_000
    let maximum = Double(ProcessInfo.processInfo.processorCount) * 100
    for (rank, line) in lines[(header + 1)...].enumerated() {
      let columns = line.split(whereSeparator: \.isWhitespace)
      // vx-bot/NOTE: top sorts by footprint. Beyond the first 32 rows, only
      // verified login sessions can bridge an otherwise hidden parent.
      guard columns.count == 4, let uid = uid_t(columns[1]), uid < 500, rank < 32 || uid == 0,
        let pid = Int32(columns[0]), pid > 1,
        let bytes = footprint(columns[2]), bytes > 0, seen.insert(pid).inserted,
        let identity = identify(pid), identity.uid == uid,
        rank < 32 || (identity.sessionParent != nil && identity.name == "login"),
        identity.started > 0, Double(identity.started) < before
      else { continue }

      // vx-bot/NOTE: The initial CPU column has no preceding interval.
      // Unavailable CPU never invalidates the measured physical footprint.
      var cpu: Double?
      if includeCPU, let percentage = decimal(columns[3]), (0...maximum).contains(percentage) {
        cpu = percentage
      }
      entries.append(Entry(pid: pid, identity: identity, bytes: bytes, cpu: cpu))
    }
    return Self(entries: entries, sampled: sampled)
  }

  private static func decimal(_ value: Substring) -> Double? {
    guard value.utf8.allSatisfy({ (48...57).contains($0) || $0 == 46 }),
      let parsed = Double(value), parsed.isFinite
    else { return nil }
    return parsed
  }

  private static func footprint(_ token: Substring) -> UInt64? {
    let amount = token.last == "+" || token.last == "-" ? token.dropLast() : token
    guard let unit = amount.last, let value = decimal(amount.dropLast()),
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

  func sessionParents(for liveRows: [PulseProcess]) -> [Int32: Int32] {
    let live = Set(
      liveRows.lazy.filter {
        $0.isSystemSnapshot && $0.category == .system && $0.name == "login"
      }.map(\.identity))
    var result: [Int32: Int32] = [:]
    for entry in entries {
      guard let parent = entry.identity.sessionParent, entry.identity.uid == 0,
        live.contains(.init(pid: entry.pid, start: entry.identity.started))
      else { continue }
      result[entry.pid] = parent
    }
    return result
  }

  func rows(
    excluding current: [Int32: PulseProcesses.Reading],
    now: ContinuousClock.Instant = .now, identify: (Int32) -> Identity? = Identity.read
  ) -> [PulseProcess] {
    guard now >= sampled, now - sampled < .seconds(4) else { return [] }
    return entries.compactMap { entry in
      guard current[entry.pid] == nil, identify(entry.pid) == entry.identity else { return nil }
      return PulseProcess(
        id: entry.pid, name: entry.identity.name, bytes: entry.bytes, cpu: entry.cpu,
        start: entry.identity.started, category: .system, isSystemSnapshot: true)
    }
  }
}
