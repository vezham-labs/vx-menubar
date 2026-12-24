import Darwin
import Foundation

struct PulseProcessSystem: Sendable {
  struct Identity: Equatable, Sendable {
    let uid: uid_t
    let name: String
    let started: UInt64
    var sessionParent: Int32?
    var parentStarted: UInt64?

    // vx-bot/NOTE: Several login helpers can share a parent. Keep this cache
    // within one pass so publishing a report always rechecks process lifetimes.
    static func reader(
      user: uid_t = getuid(),
      metadata: @escaping (Int32) -> Metadata? = Metadata.read,
      path: @escaping (Int32) -> String? = PulseProcessControl.path
    ) -> (Int32) -> Self? {
      var parents = [Int32: Metadata]()
      return { pid in
        guard let process = metadata(pid), process.pid == pid, process.uid < 500 else {
          return nil
        }
        // Dedicated macOS services can run entirely under a service account.
        // A setuid login still needs the separate same-user checks below.
        if (process.realUID == 0 && process.savedUID == 0)
          || (process.realUID == process.uid && process.savedUID == process.uid)
        {
          return Self(uid: process.uid, name: process.name, started: process.started)
        }
        guard process.uid == 0, process.realUID == user, process.name == "login",
          let parent = parents[process.parent] ?? metadata(process.parent),
          let identity = session(process, parent: parent, path: path(pid), user: user)
        else { return nil }
        parents[process.parent] = parent
        return identity
      }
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
      guard pid > 0, sysctl(&mib, 4, &info, &size, nil, 0) == 0,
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
    let powerScore: Double?
  }

  let entries: [Entry]
  let sampled: ContinuousClock.Instant
  private let intervalStart: Double
  private let user: uid_t
  private let scores: [Int32: Double]

  // vx-bot/NOTE: Only join a score to a current process of the same user
  // that already existed before this interval. PIDs alone can be recycled.
  func score(
    for pid: Int32, reading: PulseProcesses.Reading, now: ContinuousClock.Instant = .now
  ) -> Double? {
    guard now >= sampled, now - sampled < .seconds(4), reading.ownerID == user,
      let started = reading.startedMicros, started > 0, Double(started) < intervalStart
    else { return nil }
    return scores[pid]
  }

  static func parse(_ data: Data, started: Date, includeRates: Bool) -> Self? {
    decode(data, started: started, includeRates: includeRates, identify: Identity.reader())
  }

  static func decode(
    _ data: Data, started: Date, includeRates: Bool, user: uid_t = getuid(),
    identify: (Int32) -> Identity?
  ) -> Self? {
    let sampled = ContinuousClock.now
    let before = started.timeIntervalSince1970 * 1_000_000
    let maximum = Double(ProcessInfo.processInfo.processorCount) * 100
    return data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) -> Self? in
      var entries: [Entry] = []
      var scores: [Int32: Double] = [:]
      var seen: Set<Int32> = []
      var readingRows = false
      for line in bytes.split(separator: 10) {
        var fields = Fields(rest: line)
        guard let first = fields.next() else { continue }
        if !readingRows {
          readingRows =
            first.elementsEqual("PID".utf8)
            && fields.next()?.elementsEqual("UID".utf8) == true
            && fields.next()?.elementsEqual("MEM".utf8) == true
            && fields.next()?.elementsEqual("%CPU".utf8) == true
            && fields.next()?.elementsEqual("POWER".utf8) == true
            && fields.next() == nil
          continue
        }

        guard let owner = fields.next(), let uid = integer(owner),
          let pid = integer(first), pid > 0,
          let memory = fields.next(), let cpuField = fields.next(),
          let powerField = fields.next(), fields.next() == nil
        else { continue }

        // vx-bot/NOTE: A first report has no interval for POWER or CPU.
        // Keep top's index distinct from the energy share computed from rusage.
        let score = includeRates ? decimal(powerField) : nil
        if uid == user, user != 0 {
          if let score, scores[pid] == nil { scores[pid] = score }
          continue
        }
        // Rank after grouping. Even a small service can be a CPU or power leader.
        guard uid < 500, pid != 1 || uid == 0,
          let size = footprint(memory), size > 0, seen.insert(pid).inserted,
          let identity = identify(pid), identity.uid == uid_t(uid),
          pid != 1 || identity.name == "launchd",
          identity.started > 0, Double(identity.started) < before
        else { continue }

        // Invalid activity readings never remove a measured physical footprint.
        var cpu: Double?
        if includeRates, let usage = decimal(cpuField), (0...maximum).contains(usage) {
          cpu = usage
        }
        entries.append(
          Entry(pid: pid, identity: identity, bytes: size, cpu: cpu, powerScore: score))
      }
      guard readingRows else { return nil }
      return Self(
        entries: entries, sampled: sampled, intervalStart: before, user: user, scores: scores)
    }
  }

  // vx-bot/NOTE: top runs in the C locale. Borrow slices of that one input
  // buffer instead of creating an array of Unicode substrings for every row.
  private typealias Bytes = UnsafeRawBufferPointer.SubSequence

  private struct Fields {
    var rest: Bytes

    mutating func next() -> Bytes? {
      func space(_ byte: UInt8) -> Bool { byte == 32 || (9...13).contains(byte) }
      var cursor = rest.startIndex
      while cursor < rest.endIndex && space(rest[cursor]) { cursor += 1 }
      let start = cursor
      guard start < rest.endIndex else { return nil }
      while cursor < rest.endIndex && !space(rest[cursor]) { cursor += 1 }
      let field = rest[start..<cursor]
      rest = rest[cursor...]
      return field
    }
  }

  private static func integer(_ token: Bytes) -> Int32? {
    var value = 0
    for byte in token {
      guard (48...57).contains(byte) else { return nil }
      value = value * 10 + Int(byte - 48)
      guard value <= Int32.max else { return nil }
    }
    return Int32(value)
  }

  private static func decimal(_ token: Bytes) -> Double? {
    guard !token.isEmpty, token.count > 1 || token.first != 46 else { return nil }
    // vx-bot/NOTE: Preserve Double's rounding for unusually long mantissas.
    if token.count > 15 {
      guard token.allSatisfy({ (48...57).contains($0) || $0 == 46 }),
        let value = Double(String(decoding: token, as: UTF8.self)), value.isFinite
      else { return nil }
      return value
    }
    var value = 0.0
    var divisor = 0.0
    for byte in token {
      if byte == 46 && divisor == 0 {
        divisor = 1
      } else {
        guard (48...57).contains(byte) else { return nil }
        value = value * 10 + Double(byte - 48)
        divisor *= 10
      }
    }
    return divisor == 0 ? value : value / divisor
  }

  private static func footprint(_ token: Bytes) -> UInt64? {
    let amount =
      token.last == UInt8(ascii: "+") || token.last == UInt8(ascii: "-")
      ? token.dropLast() : token
    guard let unit = amount.last, let value = decimal(amount.dropLast()),
      value > 0, value < 1_000_000
    else { return nil }
    let multiplier: Double
    switch unit {
    case UInt8(ascii: "B"): multiplier = 1
    case UInt8(ascii: "K"): multiplier = 1024
    case UInt8(ascii: "M"): multiplier = 1_048_576
    case UInt8(ascii: "G"): multiplier = 1_073_741_824
    case UInt8(ascii: "T"): multiplier = 1_099_511_627_776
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
    now: ContinuousClock.Instant = .now, identify: (Int32) -> Identity? = Identity.reader()
  ) -> [PulseProcess] {
    guard now >= sampled, now - sampled < .seconds(4) else { return [] }
    return entries.compactMap { entry in
      guard current[entry.pid] == nil, identify(entry.pid) == entry.identity else { return nil }
      return PulseProcess(
        id: entry.pid, name: entry.identity.name, bytes: entry.bytes, cpu: entry.cpu,
        powerScore: entry.powerScore, start: entry.identity.started, category: .system,
        isSystemSnapshot: true)
    }
  }
}
