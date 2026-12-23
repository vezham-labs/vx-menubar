import AppKit
import Darwin

struct PulseProcess: Sendable, Equatable, Identifiable {
  let id: Int32
  let name: String
  let bytes: UInt64
  let cpu: Double?
}

struct PulseProcesses: Sendable {
  struct Reading: Sendable {
    let parent: Int32
    let name: String
    let start: UInt64
    let bytes: UInt64
    let user: UInt64
    let system: UInt64
  }

  private var previous: [Int32: Reading] = [:]
  private var lastTime: UInt64 = 0

  mutating func sample() -> [PulseProcess] {
    var apps = [Int32: String]()
    for app in NSWorkspace.shared.runningApplications where app.activationPolicy != .prohibited {
      if let name = app.localizedName, !name.isEmpty { apps[app.processIdentifier] = name }
    }
    return sample(Self.readProcesses(), apps: apps, now: mach_absolute_time())
  }

  mutating func sample(_ current: [Int32: Reading], apps: [Int32: String], now: UInt64)
    -> [PulseProcess]
  {
    defer {
      previous = current
      lastTime = now
    }
    var memory = [Int32: UInt64]()
    var cpu = [Int32: Double]()
    for (pid, process) in current {
      var owner = pid
      var ancestor = pid
      for _ in 0..<32 {
        if apps[ancestor] != nil {
          owner = ancestor
          break
        }
        guard let child = current[ancestor], child.parent > 1,
          let parent = current[child.parent], parent.start <= child.start
        else { break }
        ancestor = child.parent
      }
      memory[owner, default: 0] += process.bytes
      // vx-bot/NOTE: Take deltas before grouping so exiting helpers and
      // recycled PIDs cannot subtract time from other processes.
      guard now > lastTime, let old = previous[pid], old.start == process.start,
        process.user >= old.user, process.system >= old.system
      else { continue }
      let ticks = Double(process.user - old.user) + Double(process.system - old.system)
      cpu[owner, default: 0] += ticks * 100 / Double(now - lastTime)
    }
    return memory.compactMap { pid, bytes in
      guard let name = apps[pid] ?? current[pid]?.name, !name.isEmpty else { return nil }
      return PulseProcess(id: pid, name: name, bytes: bytes, cpu: cpu[pid])
    }
  }

  private static func readProcesses() -> [Int32: Reading] {
    let count = proc_listallpids(nil, 0)
    guard count > 0 else { return [:] }
    var ids = [Int32](repeating: 0, count: Int(count) + 128)
    let copied = ids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
    guard copied > 0 else { return [:] }
    var readings = [Int32: Reading]()
    for pid in ids.prefix(Int(copied)) where pid > 1 {
      var info = proc_bsdinfo()
      let size = Int32(MemoryLayout.size(ofValue: info))
      guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { continue }
      var usage = rusage_info_v0()
      let status = withUnsafeMutablePointer(to: &usage) {
        proc_pid_rusage(
          pid, RUSAGE_INFO_V0,
          UnsafeMutableRawPointer($0).assumingMemoryBound(to: rusage_info_t?.self))
      }
      guard status == 0, usage.ri_proc_start_abstime != 0 else { continue }
      let name = withUnsafeBytes(of: info.pbi_name) {
        String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
      }
      readings[pid] = Reading(
        parent: Int32(clamping: info.pbi_ppid), name: name, start: usage.ri_proc_start_abstime,
        bytes: usage.ri_phys_footprint, user: usage.ri_user_time, system: usage.ri_system_time)
    }
    return readings
  }
}
