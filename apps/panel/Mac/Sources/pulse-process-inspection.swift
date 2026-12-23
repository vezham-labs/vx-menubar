import Darwin
import Foundation

struct PulseProcessInspection: Sendable {
  struct Relative: Sendable, Identifiable {
    let id: Int32
    let name: String
    var executable: String?

    var label: String { "\(name) · \(id)" }
  }

  struct Files: Sendable {
    let count: Int
    let truncated: Bool
    let paths: [String]
  }

  let identity: PulseProcess.Identity
  let started: Date?
  let owner: String
  let executable: String?
  let directory: String?
  let threads: Int32?
  let bytesRead: UInt64
  let bytesWritten: UInt64
  let parents: [Relative]
  let children: [Relative]
  let origin: PulseProcessOrigin
  let assertions: PulseSleepAssertions?
  let agent: PulseLaunchAgent?
  let files: Files?
  let sampledAt: Date

  static func read(_ process: PulseProcess, includePaths: Bool) -> Self? {
    let pid = process.id
    guard !process.isExecutableGroup, pid > 1, process.start > 0,
      let usage = PulseProcesses.usage(pid), usage.ri_proc_start_abstime == process.start,
      let info = PulseProcesses.info(pid)
    else { return nil }
    let owned =
      getuid() != 0 && info.pbi_uid == getuid() && info.pbi_ruid == getuid()
      && info.pbi_svuid == getuid()
    let owner = owned ? "you" : (info.pbi_uid == 0 ? "system" : "UID \(info.pbi_uid)")
    let start = Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1_000_000
    let path = PulseProcessControl.path(pid)
    var task = proc_taskinfo()
    let size = Int32(MemoryLayout.size(ofValue: task))
    let hasTask = proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &task, size) == size
    let parents = ancestors(of: info)
    let origin = PulseProcessOrigin(parents: parents)
    let agent =
      owned && origin == .launchd
      ? path.flatMap { PulseLaunchAgent.matching($0, bundleID: process.bundleID) } : nil
    let details = Self(
      identity: process.identity, started: start > 0 ? Date(timeIntervalSince1970: start) : nil,
      owner: owner, executable: path, directory: owned ? workingDirectory(pid) : nil,
      threads: hasTask ? task.pti_threadnum : nil,
      bytesRead: usage.ri_diskio_bytesread, bytesWritten: usage.ri_diskio_byteswritten,
      parents: parents, children: descendants(of: info),
      origin: origin, assertions: PulseSleepAssertions.read(pid), agent: agent,
      files: owned ? openFiles(pid, includePaths: includePaths) : nil, sampledAt: Date())
    guard PulseProcesses.usage(pid)?.ri_proc_start_abstime == process.start,
      let latest = PulseProcesses.info(pid), latest.pbi_uid == info.pbi_uid,
      latest.pbi_ruid == info.pbi_ruid, latest.pbi_svuid == info.pbi_svuid,
      latest.pbi_ppid == info.pbi_ppid,
      path == PulseProcessControl.path(pid)
    else { return nil }
    return details
  }

  private static func relative(_ info: proc_bsdinfo) -> Relative {
    let name = withUnsafeBytes(of: info.pbi_name) {
      String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
    }
    let command = withUnsafeBytes(of: info.pbi_comm) {
      String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
    }
    return Relative(id: Int32(clamping: info.pbi_pid), name: name.isEmpty ? command : name)
  }

  private static func precedes(_ parent: proc_bsdinfo, _ child: proc_bsdinfo) -> Bool {
    parent.pbi_pid == child.pbi_ppid
      && (parent.pbi_start_tvsec, parent.pbi_start_tvusec) <= (
        child.pbi_start_tvsec, child.pbi_start_tvusec
      )
  }

  private static func ancestors(of info: proc_bsdinfo) -> [Relative] {
    var chain = [Relative]()
    var child = info
    var visited: Set<UInt32> = [info.pbi_pid]
    while child.pbi_ppid > 0, visited.insert(child.pbi_ppid).inserted, chain.count < 32 {
      let parentID = Int32(clamping: child.pbi_ppid)
      guard let parent = PulseProcesses.info(parentID) else {
        chain.append(Relative(id: parentID, name: parentID == 1 ? "launchd" : "unavailable"))
        break
      }
      guard precedes(parent, child) else { break }
      var entry = relative(parent)
      entry.executable = PulseProcessControl.path(parentID)
      guard let current = PulseProcesses.info(parentID),
        current.pbi_start_tvsec == parent.pbi_start_tvsec,
        current.pbi_start_tvusec == parent.pbi_start_tvusec,
        current.pbi_ppid == parent.pbi_ppid
      else { break }
      chain.append(entry)
      child = parent
    }
    return chain
  }

  private static func descendants(of info: proc_bsdinfo) -> [Relative] {
    let pid = Int32(clamping: info.pbi_pid)
    let estimate = proc_listchildpids(pid, nil, 0)
    guard estimate > 0 else { return [] }
    var pids = [Int32](repeating: 0, count: Int(estimate) + 16)
    let count = pids.withUnsafeMutableBytes {
      proc_listchildpids(pid, $0.baseAddress, Int32($0.count))
    }
    guard count > 0 else { return [] }
    return pids.prefix(Int(count)).compactMap { childID -> Relative? in
      guard childID > 1, let child = PulseProcesses.info(childID), precedes(info, child) else {
        return nil
      }
      return relative(child)
    }.sorted { $0.id < $1.id }
  }

  private static func path(_ vnode: vnode_info_path) -> String? {
    let value = withUnsafeBytes(of: vnode.vip_path) {
      String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
    }
    return value.hasPrefix("/") ? value : nil
  }

  private static func workingDirectory(_ pid: Int32) -> String? {
    var cwd = proc_vnodepathinfo()
    let size = Int32(MemoryLayout.size(ofValue: cwd))
    guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &cwd, size) == size else { return nil }
    return path(cwd.pvi_cdir)
  }

  private static func openFiles(_ pid: Int32, includePaths: Bool) -> Files? {
    let size = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
    guard size > 0 else { return nil }
    let stride = MemoryLayout<proc_fdinfo>.stride
    let capacity = min(65_536, Int(size) / stride + 16)
    var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: capacity)
    let copied = fds.withUnsafeMutableBytes {
      proc_pidinfo(pid, PROC_PIDLISTFDS, 0, $0.baseAddress, Int32($0.count))
    }
    guard copied > 0 else { return nil }
    let filled = Int(copied) / stride
    let targets = fds.prefix(filled).filter { $0.proc_fdtype == PROX_FDTYPE_VNODE }
    var paths = Set<String>()
    // vx-bot/NOTE: File names are only requested on explicit disclosure and
    // never included in the process summary. Avoid unbounded work on large apps.
    if includePaths {
      for fd in targets.prefix(512) {
        var file = vnode_fdinfowithpath()
        let size = Int32(MemoryLayout.size(ofValue: file))
        if proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDVNODEPATHINFO, &file, size) == size,
          let value = path(file.pvip)
        {
          paths.insert(value)
        }
      }
    }
    return Files(
      count: targets.count, truncated: filled >= capacity || targets.count > 512,
      paths: paths.sorted())
  }
}
