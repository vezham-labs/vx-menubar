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
  var powerScore: Double?
  var partialPowerScore = false
  var start: UInt64 = 0
  var category: Category = .process
  var bundleID: String?
  var members: [PulseProcess] = []
  var isSystemSnapshot = false
  var serviceURL: URL?
  var servicePID: Int32?
  var displayedPID: Int32 { servicePID ?? id }
  var memoryPending = false
  var inOverview = false
  var cpuDuration: Duration?
  var drainDuration: Duration?
  var helpers: Int { max(0, members.count - 1) }
  var isExecutableGroup: Bool { !members.isEmpty && category != .app }
  var individualRows: [PulseProcess] { members.isEmpty ? [self] : members }

  struct MemberTotal {
    let name: String
    let count: Int
    let bytes: UInt64
    let memoryPending: Bool
  }

  var memberBreakdown: [MemberTotal] {
    let tasks = Dictionary(grouping: members, by: \.name)
    var totals = [MemberTotal]()
    for (name, rows) in tasks {
      let bytes = rows.reduce(UInt64(0)) { $0 + $1.bytes }
      totals.append(
        MemberTotal(
          name: name, count: rows.count, bytes: bytes,
          memoryPending: rows.contains(where: \.memoryPending)))
    }
    return totals.sorted { $0.bytes == $1.bytes ? $0.name < $1.name : $0.bytes > $1.bytes }
  }

  static func topDrain(in rows: [Self]) -> Self? {
    rows.lazy.filter { ($0.power ?? 0) > 0 }.max { a, b in
      a.power == b.power ? a.id > b.id : (a.power ?? 0) < (b.power ?? 0)
    }
  }

  var scoreText: String {
    guard let powerScore, powerScore.isFinite, powerScore >= 0 else { return "—" }
    return (partialPowerScore ? "≥" : "") + String(format: "%.1f", powerScore)
  }

  var identity: Identity { Identity(pid: id, start: start) }

  var highCPU: Bool { (cpu ?? 0) >= 40 }

  var recommendation: String? {
    if category == .system {
      guard highCPU || sustainedDrain || bytes >= 2_147_483_648 else { return nil }
      switch name {
      case "WindowServer":
        return "Close unused windows or pause screen sharing, then check CPU and memory again."
      case "mds", "mds_stores", "mdworker", "mdworker_shared":
        return "Give Spotlight time to finish indexing and check again after file transfers end."
      case "backupd", "backupd-helper":
        return "Check Time Machine for an active backup before troubleshooting its resource use."
      default:
        return "Review this system task in Activity Monitor before changing anything."
      }
    }
    if !members.isEmpty && (highCPU || sustainedDrain || bytes >= 2_147_483_648) {
      return "Select a PID to check which task is using resources before closing the whole group."
    }
    if sustainedCPU {
      return "Check whether a long-running job is still making progress before stopping it."
    }
    if sustainedDrain {
      return
        "Pause work you don’t need on battery. The energy share is relative to other measured tasks."
    }
    if highCPU {
      return "High CPU use. Check for work still in progress before stopping anything."
    }
    if (power ?? 0) >= 35 {
      return
        "This task used a large share of measured energy. Pause unneeded work if this continues."
    }
    if bytes >= 2_147_483_648 {
      return
        "This task holds at least 2 GB. Close unused windows or tabs if memory pressure is high."
    }
    return nil
  }

  var explanation: String {
    if isExecutableGroup {
      if serviceURL != nil {
        return
          "Includes \(members.count) processes associated with this app’s installation. Select a PID to inspect a single task."
      }
      return "Totals for \(members.count) related processes. Select a PID to inspect a single task."
    }
    if category == .system {
      switch name {
      case "login" where isSystemSnapshot:
        return
          "Maintains a login session. Closing its terminal can interrupt commands running in that session."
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
      case "powerd": return "Manages sleep, wake and energy settings."
      case "fseventsd": return "Tracks changes to files for macOS and apps."
      case "kernel_task": return "Handles work in the macOS kernel, including thermal management."
      case "softwareupdated": return "Checks for and prepares software updates."
      case "runningboardd": return "Manages app lifetimes and background activity."
      case "trustd": return "Checks certificate trust for macOS and apps."
      default: break
      }
    }
    if isSystemSnapshot { return "Protected system task. macOS limits the available readings." }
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
    case power = "Share"
    case powerScore = "Power"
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
      : processes.flatMap { row -> [PulseProcess] in
        // Preserve a matching app’s totals. A helper can still be found by its own name.
        if row.name.localizedCaseInsensitiveContains(query)
          || String(row.displayedPID).contains(query)
        {
          return [row]
        }
        return row.members.filter {
          $0.name.localizedCaseInsensitiveContains(query) || String($0.id).contains(query)
        }
      }
    return matches.sorted(by: precedes)
  }

  func precedes(_ a: PulseProcess, _ b: PulseProcess) -> Bool {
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
      return descending ? a.displayedPID > b.displayedPID : a.displayedPID < b.displayedPID
    case .cpu, .power, .powerScore:
      let key: KeyPath<PulseProcess, Double?> =
        field == .cpu ? \.cpu : field == .powerScore ? \.powerScore : \.power
      let x = a[keyPath: key]
      let y = b[keyPath: key]
      if let x, let y, x != y { return descending ? x > y : x < y }
      if (x == nil) != (y == nil) { return y == nil }
    case .memory:
      if a.bytes != b.bytes { return descending ? a.bytes > b.bytes : a.bytes < b.bytes }
    }
    if a.bytes != b.bytes { return a.bytes > b.bytes }
    return a.id < b.id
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
    var ownerID: uid_t?
    var executable: String?
    var startedMicros: UInt64?
    var systemOwned: Bool { ownerID.map { $0 != getuid() || $0 == 0 } ?? false }
  }

  private lazy var stream = PulseProcessStream()
  private var watch = PulseSessionWatch()
  private var activity = PulseProcessActivity()
  private var ranking = PulseProcessRanking()
  private var previous: [Int32: Reading] = [:]
  private var lastTime: UInt64 = 0

  mutating func sessionUpdate() -> [PulseProcess]? {
    guard watch.changed() else { return nil }
    // Extra readings must not shorten the regular CPU and power delta window.
    let baseline = previous
    let time = lastTime
    let rows = sample()
    previous = baseline
    lastTime = time
    return rows
  }

  mutating func sample() -> [PulseProcess] {
    let reader = stream
    watch.beginSample()
    var apps = [Int32: String]()
    var bundles = [Int32: String]()
    var accessories = Set<Int32>()
    var appPaths = [Int32: String]()
    for app in NSWorkspace.shared.runningApplications where app.activationPolicy != .prohibited {
      guard let name = app.localizedName, !name.isEmpty else { continue }
      let pid = app.processIdentifier
      apps[pid] = name
      bundles[pid] = app.bundleIdentifier
      if app.activationPolicy == .accessory { accessories.insert(pid) }
      if app.activationPolicy == .regular { appPaths[pid] = app.bundleURL?.path }
    }
    let current = Self.readProcesses()
    let report = reader.current()
    let live = Self.protectedTasks(in: current, report: report)
    watch.track(logins: Set(live.parents.keys))
    var rows = sample(
      current, apps: apps, now: mach_absolute_time(), bundles: bundles,
      accessories: accessories, appPaths: appPaths, protectedRows: live.rows,
      sessionParents: live.parents, report: report)
    let measured = ContinuousClock.now
    activity.update(&rows, readings: current, at: measured, systemSampledAt: report?.sampled)
    ranking.update(&rows, at: measured)
    return rows
  }

  static func protectedTasks(
    in current: [Int32: Reading], report: PulseProcessSystem?,
    identify: (Int32) -> PulseProcessSystem.Identity? = PulseProcessSystem.Identity.reader()
  ) -> (rows: [PulseProcess], parents: [Int32: Int32]) {
    var rows = report?.rows(excluding: current, identify: identify) ?? []
    var parents = report?.sessionParents(for: rows) ?? [:]
    // vx-bot/NOTE: Discover a newly opened shell even before top has measured
    // its protected parent. Keep membership independent of memory availability.
    var checked = Set(rows.map(\.id))
    let user = getuid()
    for child in current.values where child.ownerID == user {
      let pid = child.parent
      guard pid > 1, current[pid] == nil, checked.insert(pid).inserted,
        let login = identify(pid), login.uid == 0, login.name == "login",
        let owner = login.sessionParent, let parent = current[owner],
        parent.ownerID == user, let started = login.parentStarted,
        started > 0, started == parent.startedMicros, started <= login.started
      else { continue }
      parents[pid] = owner
      rows.append(
        PulseProcess(
          id: pid, name: login.name, bytes: 0, cpu: nil, start: login.started, category: .system,
          isSystemSnapshot: true, memoryPending: true))
    }
    return (rows, parents)
  }

  mutating func sample(
    _ current: [Int32: Reading], apps: [Int32: String], now: UInt64,
    bundles: [Int32: String] = [:], accessories: Set<Int32> = [],
    appPaths: [Int32: String] = [:], protectedRows: [PulseProcess] = [],
    sessionParents: [Int32: Int32] = [:], report: PulseProcessSystem? = nil
  ) -> [PulseProcess] {
    defer {
      previous = current
      lastTime = now
    }
    // vx-bot/NOTE: Kernel snapshots use wall time. Keep Mach start times
    // for PID identity and CPU deltas on all directly sampled tasks.
    var sessions: [Int32: PulseProcessGroups.Session] = [:]
    var snapshots: [Int32: PulseProcess] = [:]
    for row in protectedRows
    where (row.id > 1 || (row.id == 1 && row.name == "launchd"))
      && row.isSystemSnapshot && row.category == .system
      && row.start > 0 && current[row.id] == nil && snapshots[row.id] == nil
    {
      snapshots[row.id] = row
      guard row.name == "login", let parentID = sessionParents[row.id],
        let parent = current[parentID], parent.ownerID == getuid(),
        let started = parent.startedMicros, started > 0, started <= row.start
      else { continue }
      sessions[row.id] = .init(parent: parentID, started: row.start)
    }
    let groups = PulseProcessGroups(
      readings: current, apps: apps, bundles: bundles, accessories: accessories, appPaths: appPaths,
      sessions: sessions)
    var rows = [Int32: [PulseProcess]]()
    let scoreTime = ContinuousClock.now
    var measuredEnergy = 0.0
    for (pid, process) in current {
      let name = apps[pid] ?? process.name
      guard !name.isEmpty else { continue }
      var cpu: Double?
      var energy: Double?
      // vx-bot/NOTE: Take deltas before grouping so exiting helpers and
      // recycled PIDs cannot subtract time from other processes.
      if now > lastTime, let old = previous[pid], old.start == process.start,
        old.ownerID == process.ownerID, old.executable == process.executable
      {
        if process.user >= old.user, process.system >= old.system {
          let ticks = Double(process.user - old.user) + Double(process.system - old.system)
          cpu = ticks * 100 / Double(now - lastTime)
        }
        if process.energy >= old.energy {
          let delta = Double(process.energy - old.energy)
          measuredEnergy += delta
          energy = delta
        }
      }
      let row = PulseProcess(
        id: pid, name: name, bytes: process.bytes, cpu: cpu, power: energy,
        powerScore: report?.score(for: pid, reading: process, now: scoreTime), start: process.start,
        category: apps[pid] != nil ? .app : process.systemOwned ? .system : .process,
        bundleID: bundles[pid])
      rows[groups.owner(of: pid), default: []].append(row)
    }
    for row in snapshots.values {
      rows[groups.owner(of: row.id), default: []].append(row)
    }
    return rows.compactMap { owner, entries in
      if entries.count == 1, var row = entries.first {
        row.power = measuredEnergy > 0 ? row.power.map { 100 * $0 / measuredEnergy } : nil
        return row
      }
      var members = entries
      for index in members.indices {
        let energy = members[index].power
        members[index].power = measuredEnergy > 0 ? energy.map { 100 * $0 / measuredEnergy } : nil
      }
      guard !members.isEmpty else { return nil }
      members.sort { $0.id < $1.id }
      let root = members.first { $0.id == owner } ?? members[0]
      let cpu = members.compactMap(\.cpu)
      let power = members.compactMap(\.power)
      let scores = members.compactMap(\.powerScore)
      let serviceURL = groups.serviceURLs[root.id]
      // The sorted list can include younger processes with lower PIDs.
      // Display the lowest service PID, excluding its shell and login helpers.
      // Keep the oldest service identity for pins, selection and activity history.
      let servicePID = serviceURL.flatMap { url in
        members.first { groups.serviceURLs[$0.id] == url }?.id
      }
      return PulseProcess(
        id: root.id, name: serviceURL?.deletingPathExtension().lastPathComponent ?? root.name,
        bytes: members.reduce(0) { $0 + $1.bytes },
        cpu: cpu.isEmpty ? nil : cpu.reduce(0, +),
        power: power.isEmpty ? nil : power.reduce(0, +),
        powerScore: scores.isEmpty ? nil : scores.reduce(0, +),
        partialPowerScore: !scores.isEmpty && scores.count < members.count,
        start: root.start, category: root.category, bundleID: root.bundleID, members: members,
        serviceURL: serviceURL, servicePID: servicePID,
        memoryPending: members.contains(where: \.memoryPending))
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
    readings.reserveCapacity(Int(copied))
    var pathBuffer = [UInt8](repeating: 0, count: Int(4 * MAXPATHLEN))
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
        energy: usage.ri_energy_nj, ownerID: info.pbi_uid,
        executable: PulseProcessControl.path(pid, buffer: &pathBuffer),
        startedMicros: info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec)
    }
    return readings
  }
}
