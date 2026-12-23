import AppKit
import Darwin

struct PulseProcess: Sendable, Equatable, Identifiable {
  enum Category: String, Sendable {
    case app = "Application"
    case system = "System process"
    case process = "Background process"
  }

  struct Identity: Hashable, Sendable {
    let pid: Int32
    let start: UInt64
  }

  let id: Int32
  let name: String
  let bytes: UInt64
  let cpu: Double?
  var power: Double?
  var start: UInt64 = 0
  var category: Category = .process
  var helpers = 0
  var bundleID: String?
  var identity: Identity { Identity(pid: id, start: start) }

  var highCPU: Bool { (cpu ?? 0) >= 40 }

  var recommendation: String? {
    if highCPU {
      return "High CPU use. Check for work still in progress before stopping anything."
    }
    if (power ?? 0) >= 35 {
      return "A large share of measured energy came from this process during the last sample."
    }
    return nil
  }

  var explanation: String {
    if category != .app {
      switch name {
      case "WindowServer":
        return
          "Composes windows for your displays. Extra displays and moving windows can increase its load."
      case "mds", "mds_stores", "mdworker", "mdworker_shared":
        return
          "Indexes files for Spotlight. Activity often increases after adding or updating files."
      case "backupd", "backupd-helper":
        return "Handles Time Machine backups. Check backup progress before disconnecting a disk."
      case "photoanalysisd", "photolibraryd":
        return "Organizes your Photos library and processes changes to photos and videos."
      case "bird", "cloudd":
        return "Synchronizes iCloud data. Transfers can increase disk and network use."
      case "coreaudiod": return "Routes audio between apps and sound devices."
      case "launchd": return "Starts and supervises background services for macOS."
      case "trustd": return "Checks certificate trust for macOS and apps."
      default: break
      }
    }
    if category == .app {
      if helpers == 0 {
        return "This app is open. It may keep running after its last window closes."
      }
      return
        "Includes \(helpers) helper \(helpers == 1 ? "process" : "processes") running under this app."
    }
    return category == .system
      ? "Runs as a system user outside a recognized app."
      : "No parent app was identified for this process."
  }

  func matches(startTime: UInt64?, identifier: String?) -> Bool {
    start != 0 && startTime == start && bundleID != nil && bundleID == identifier
  }

  func allowsQuit(ownPID: Int32, regular: Bool) -> Bool {
    category == .app && regular && id > 1 && id != ownPID && start > 0
      && bundleID != nil && bundleID != "com.apple.finder"
  }
}

struct PulseProcessOrder {
  enum Field: String {
    case name = "Name"
    case pid = "PID"
    case memory = "Memory"
    case cpu = "% CPU"
    case power = "Power"
  }

  private(set) var field: Field
  private(set) var descending: Bool
  var pins = Set<PulseProcess.Identity>()

  init(field: Field = .memory) {
    self.field = field
    descending = field != .name && field != .pid
  }

  mutating func sort(by key: Field) {
    descending = field == key ? !descending : key != .name && key != .pid
    field = key
  }

  mutating func togglePin(_ row: PulseProcess) {
    if !pins.insert(row.identity).inserted { pins.remove(row.identity) }
  }

  func rows(_ processes: [PulseProcess], search: String = "") -> [PulseProcess] {
    let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
    let matches =
      query.isEmpty
      ? processes
      : processes.filter {
        $0.name.localizedCaseInsensitiveContains(query) || String($0.id).contains(query)
      }
    return matches.sorted { a, b in
      if !pins.isEmpty {
        let first = pins.contains(a.identity)
        if first != pins.contains(b.identity) { return first }
      }
      switch field {
      case .name:
        let result = a.name.localizedStandardCompare(b.name)
        if result != .orderedSame {
          return descending ? result == .orderedDescending : result == .orderedAscending
        }
      case .pid:
        return descending ? a.id > b.id : a.id < b.id
      case .cpu, .power:
        let x = field == .cpu ? a.cpu : a.power
        let y = field == .cpu ? b.cpu : b.power
        if let x, let y, x != y { return descending ? x > y : x < y }
        if (x == nil) != (y == nil) { return y == nil }
      case .memory:
        if a.bytes != b.bytes { return descending ? a.bytes > b.bytes : a.bytes < b.bytes }
      }
      if a.bytes != b.bytes { return a.bytes > b.bytes }
      return a.id < b.id
    }
  }
}

struct PulseProcesses: Sendable {
  struct Reading: Sendable {
    let parent: Int32
    let name: String
    let start: UInt64
    let bytes: UInt64
    let user: UInt64
    let system: UInt64
    var energy: UInt64 = 0
    var systemOwned = false
  }

  private struct Total {
    var count = 0
    var bytes: UInt64 = 0
    var cpu: Double?
    var energy: Double?
  }

  private var previous: [Int32: Reading] = [:]
  private var lastTime: UInt64 = 0

  mutating func sample() -> [PulseProcess] {
    var apps = [Int32: String]()
    var bundles = [Int32: String]()
    var accessories = Set<Int32>()
    for app in NSWorkspace.shared.runningApplications where app.activationPolicy != .prohibited {
      guard let name = app.localizedName, !name.isEmpty else { continue }
      let pid = app.processIdentifier
      apps[pid] = name
      bundles[pid] = app.bundleIdentifier
      if app.activationPolicy == .accessory { accessories.insert(pid) }
    }
    return sample(
      Self.readProcesses(), apps: apps, now: mach_absolute_time(), bundles: bundles,
      accessories: accessories)
  }

  mutating func sample(
    _ current: [Int32: Reading], apps: [Int32: String], now: UInt64,
    bundles: [Int32: String] = [:], accessories: Set<Int32> = []
  ) -> [PulseProcess] {
    defer {
      previous = current
      lastTime = now
    }
    // vx-bot/NOTE: Group registered helper apps only when both their process
    // ancestry and bundle ID tie them to the parent. A name alone can collide.
    func owner(of pid: Int32) -> Int32 {
      var root: Int32?
      var ancestor = pid
      for _ in 0..<32 {
        if apps[ancestor] != nil {
          if let root, let bundle = bundles[root], let parent = bundles[ancestor],
            bundle.hasPrefix(parent + ".")
          {
            return ancestor
          }
          if root == nil { root = ancestor }
          if !accessories.contains(ancestor) { break }
        }
        guard let child = current[ancestor], child.parent > 1,
          let parent = current[child.parent], parent.start <= child.start
        else { break }
        ancestor = child.parent
      }
      return root ?? pid
    }

    var totals = [Int32: Total]()
    var measuredEnergy = 0.0
    for (pid, process) in current {
      let root = owner(of: pid)
      var total = totals[root] ?? Total()
      defer { totals[root] = total }
      total.count += 1
      total.bytes += process.bytes
      // vx-bot/NOTE: Take deltas before grouping so exiting helpers and
      // recycled PIDs cannot subtract time from other processes.
      guard now > lastTime, let old = previous[pid], old.start == process.start else { continue }
      if process.user >= old.user, process.system >= old.system {
        let ticks = Double(process.user - old.user) + Double(process.system - old.system)
        total.cpu = (total.cpu ?? 0) + ticks * 100 / Double(now - lastTime)
      }
      if process.energy >= old.energy {
        let delta = Double(process.energy - old.energy)
        measuredEnergy += delta
        total.energy = (total.energy ?? 0) + delta
      }
    }
    return totals.compactMap { pid, total in
      guard let process = current[pid] else { return nil }
      let name = apps[pid] ?? process.name
      guard !name.isEmpty else { return nil }
      let power = measuredEnergy > 0 ? total.energy.map { 100 * $0 / measuredEnergy } : nil
      return PulseProcess(
        id: pid, name: name, bytes: total.bytes, cpu: total.cpu, power: power,
        start: process.start,
        category: apps[pid] != nil ? .app : process.systemOwned ? .system : .process,
        helpers: total.count - 1, bundleID: bundles[pid])
    }
  }

  static func usage(_ pid: Int32) -> rusage_info_v6? {
    var usage = rusage_info_v6()
    let status = withUnsafeMutablePointer(to: &usage) {
      proc_pid_rusage(
        pid, RUSAGE_INFO_V6,
        UnsafeMutableRawPointer($0).assumingMemoryBound(to: rusage_info_t?.self))
    }
    return status == 0 && usage.ri_proc_start_abstime != 0 ? usage : nil
  }

  static func info(_ pid: Int32) -> proc_bsdinfo? {
    var info = proc_bsdinfo()
    let size = Int32(MemoryLayout.size(ofValue: info))
    guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
      info.pbi_pid == UInt32(clamping: pid)
    else { return nil }
    return info
  }

  private static func readProcesses() -> [Int32: Reading] {
    let count = proc_listallpids(nil, 0)
    guard count > 0 else { return [:] }
    var ids = [Int32](repeating: 0, count: Int(count) + 128)
    let copied = ids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
    guard copied > 0 else { return [:] }
    var readings = [Int32: Reading]()
    for pid in ids.prefix(Int(copied)) where pid > 1 {
      guard let info = info(pid), let usage = usage(pid) else { continue }
      let name = withUnsafeBytes(of: info.pbi_name) {
        String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
      }
      let fallback =
        name.isEmpty
        ? withUnsafeBytes(of: info.pbi_comm) {
          String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
        } : name
      readings[pid] = Reading(
        parent: Int32(clamping: info.pbi_ppid), name: fallback, start: usage.ri_proc_start_abstime,
        bytes: usage.ri_phys_footprint, user: usage.ri_user_time, system: usage.ri_system_time,
        energy: usage.ri_energy_nj, systemOwned: info.pbi_uid != getuid() || info.pbi_uid == 0)
    }
    return readings
  }
}
