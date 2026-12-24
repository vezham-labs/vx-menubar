import Darwin

// vx-bot/NOTE: These XPC services have launchd as their parent. For
// display totals only, require both kernel IDs and one eligible app. A
// resource coalition alone can contain several unrelated processes.
struct PulseResourceGroup: Hashable {
  let resource: UInt64
  let jetsam: UInt64

  private static let dock = "/System/Library/CoreServices/Dock.app/Contents/MacOS/Dock"
  // vx-bot/NOTE: launchd can start DockHelper separately from the tile
  // services. Resolve each by its exact binary and both Dock coalition IDs.
  private static let dockServices = Set(
    [
      "DockHelper",
      "com.apple.dock.extra",
      "com.apple.dock.external.extra.arm64",
      "com.apple.dock.external.extra.x86-64",
    ].map { name in
      "/System/Library/CoreServices/Dock.app/Contents/XPCServices/\(name).xpc/Contents/MacOS/\(name)"
    })

  private static let services = dockServices.union([
    "/System/Library/Frameworks/QuickLookUI.framework/Versions/A/XPCServices/QuickLookUIService.xpc/Contents/MacOS/QuickLookUIService",
    "/System/Library/Frameworks/AppKit.framework/Versions/C/XPCServices/com.apple.appkit.xpc.openAndSavePanelService.xpc/Contents/MacOS/com.apple.appkit.xpc.openAndSavePanelService",
    "/System/Library/Frameworks/AppKit.framework/Versions/C/XPCServices/ThemeWidgetControlViewService.xpc/Contents/MacOS/ThemeWidgetControlViewService",
    "/System/Volumes/Preboot/Cryptexes/OS/System/Library/PrivateFrameworks/SafariPlatformSupport.framework/Versions/A/XPCServices/com.apple.SafariPlatformSupport.Helper.xpc/Contents/MacOS/com.apple.SafariPlatformSupport.Helper",
    "/System/Library/Frameworks/Metal.framework/Versions/A/XPCServices/MTLCompilerService.xpc/Contents/MacOS/MTLCompilerService",
    "/System/Library/PrivateFrameworks/CascadeSets.framework/Versions/A/XPCServices/SetStoreUpdateService.xpc/Contents/MacOS/SetStoreUpdateService",
  ])

  // vx-bot/REF: Apple's XNU bsd/sys/proc_info_private.h, proc_pidcoalitioninfo.
  // Keep the read-only request isolated. Reject a different layout, a
  // disappearing process or an identity change during sampling.
  static func read(_ pid: Int32, start: UInt64) -> Self? {
    let pidCoalitionInfo: Int32 = 20
    var record: (UInt64, UInt64, UInt64, UInt64, UInt64) = (0, 0, 0, 0, 0)
    let size = Int32(MemoryLayout.size(ofValue: record))
    guard pid > 1, start > 0,
      proc_pidinfo(pid, pidCoalitionInfo, 0, &record, size) == size,
      record.0 > 0, record.1 > 0,
      PulseProcesses.usage(pid)?.ri_proc_start_abstime == start
    else { return nil }
    return Self(resource: record.0, jetsam: record.1)
  }

  static func clients(
    readings: [Int32: PulseProcesses.Reading], appPaths: [Int32: String],
    user: uid_t, lookup: (Int32, UInt64) -> Self? = read
  ) -> [Int32: Int32] {
    guard user != 0 else { return [:] }
    var helpers = [(Int32, Self)]()
    for (pid, record) in readings where record.parent == 1 && record.ownerID == user {
      guard let path = record.executable, services.contains(path), record.start > 0,
        let group = lookup(pid, record.start)
      else { continue }
      helpers.append((pid, group))
    }
    guard !helpers.isEmpty else { return [:] }

    var clients = [Self: [Int32]]()
    for (pid, package) in appPaths {
      guard let record = readings[pid], record.ownerID == user, record.start > 0,
        package.hasSuffix(".app"), package.hasPrefix("/"),
        record.executable?.hasPrefix(package + "/Contents/MacOS/") == true,
        let group = lookup(pid, record.start)
      else { continue }
      clients[group, default: []].append(pid)
    }
    // Dock is an accessory. Only its own embedded services can join it.
    var docks = [Self: [Int32]]()
    for (pid, record) in readings where record.executable == dock && record.ownerID == user {
      guard record.start > 0, let group = lookup(pid, record.start) else { continue }
      docks[group, default: []].append(pid)
    }
    var result = [Int32: Int32]()
    for (pid, group) in helpers {
      guard let helper = readings[pid], let path = helper.executable else { continue }
      let matches = dockServices.contains(path) ? docks[group] : clients[group]
      guard let matches, matches.count == 1, let app = matches.first,
        let start = readings[app]?.start, start <= helper.start
      else { continue }
      result[pid] = app
    }
    return result
  }
}
