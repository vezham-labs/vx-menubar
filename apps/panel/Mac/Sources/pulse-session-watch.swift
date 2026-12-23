import Darwin

// vx-bot/NOTE: A login helper has the signed-in user's real UID even while
// its effective UID is root. Use only the PID list as a change hint. Readings
// and ownership still come from the normal, independently validated sampler.
struct PulseSessionWatch: Sendable {
  private var buffer = [Int32](repeating: 0, count: 1024)
  private var previous: Set<Int32>?
  private var sessions = Set<Int32>()
  private var started = false
  private var followUp = false

  // Record the PID set before enumeration. A launch during the full scan
  // must still be eligible for detection on the following CPU tick.
  mutating func beginSample() {
    if let ids = current() { previous = ids }
  }

  mutating func track(logins: Set<Int32>) {
    // The first reading can land between login and the shell's first allocation.
    // Take just one more reading on the next tick, even if no PID changed.
    followUp = started && !logins.isSubset(of: sessions)
    sessions = logins
    started = true
  }

  mutating func changed() -> Bool {
    guard let ids = current() else { return false }
    return observe(ids, loginID: Self.loginID)
  }

  mutating func observe(_ ids: Set<Int32>, loginID: (Int32) -> Int32?) -> Bool {
    defer { previous = ids }
    if followUp {
      followUp = false
      return true
    }
    guard let previous, ids != previous else { return false }
    if sessions.contains(where: { previous.contains($0) && !ids.contains($0) }) { return true }
    return ids.contains { pid in
      guard !previous.contains(pid), let login = loginID(pid) else { return false }
      return !sessions.contains(login)
    }
  }

  private mutating func current() -> Set<Int32>? {
    while true {
      let bytes = buffer.withUnsafeMutableBytes {
        proc_listpids(UInt32(PROC_RUID_ONLY), getuid(), $0.baseAddress, Int32($0.count))
      }
      guard bytes > 0, Int(bytes).isMultiple(of: MemoryLayout<Int32>.stride) else { return nil }
      let count = Int(bytes) / MemoryLayout<Int32>.stride
      if count < buffer.count { return Set(buffer.prefix(count)) }
      guard buffer.count < 65_536 else { return nil }
      buffer = [Int32](repeating: 0, count: buffer.count * 2)
    }
  }

  // vx-bot/NOTE: Check the helper or its first shell, including the race
  // where login was visible before it had a child. Commands spawned by an
  // existing shell must not trigger additional full process enumerations.
  private static func loginID(_ pid: Int32) -> Int32? {
    let user = getuid()
    guard let info = PulseProcessSystem.Metadata.read(pid), info.realUID == user,
      info.uid == 0 || info.uid == user
    else { return nil }
    let candidate = info.uid == 0 ? pid : info.parent
    guard candidate > 1,
      PulseProcessSystem.Identity.reader(user: user)(candidate)?.sessionParent != nil
    else { return nil }
    return candidate
  }
}
