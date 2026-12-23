import Foundation

struct PulseProcessGroups {
  private struct Executable: Hashable {
    let uid: uid_t
    let path: String
  }

  private var owners: [Int32: Int32] = [:]

  init(
    readings: [Int32: PulseProcesses.Reading], apps: [Int32: String], bundles: [Int32: String],
    accessories: Set<Int32>, appPaths: [Int32: String]
  ) {
    // vx-bot/NOTE: launchd may start a helper independently of its parent.
    // Only associate an exact package path with one running owner of the same user.
    var packages: [Executable: [Int32]] = [:]
    for (pid, path) in appPaths where path.hasSuffix(".app") && apps[pid] != nil {
      guard let uid = readings[pid]?.ownerID else { continue }
      packages[Executable(uid: uid, path: path), default: []].append(pid)
    }

    // vx-bot/NOTE: WebKit services can be children of launchd. For these
    // specific system executables, Workspace prefixes the service title with
    // its client. Keep the service independent unless the client is unique.
    func webKitClient(_ pid: Int32, service: PulseProcesses.Reading) -> Int32? {
      guard service.parent == 1, accessories.contains(pid), let uid = service.ownerID,
        let bundle = bundles[pid], let title = apps[pid], let path = service.executable,
        path.hasPrefix("/System/"), path.contains("/WebKit.framework/"),
        path.hasSuffix("/XPCServices/\(bundle).xpc/Contents/MacOS/\(bundle)")
      else { return nil }
      let suffix: String
      switch bundle {
      case "com.apple.WebKit.Networking": suffix = " Networking"
      case "com.apple.WebKit.WebContent": suffix = " Web Content"
      case "com.apple.WebKit.GPU": suffix = " Graphics and Media"
      default: return nil
      }
      guard title.hasSuffix(suffix), title.count > suffix.count else { return nil }
      let client = String(title.dropLast(suffix.count))
      let matches = appPaths.keys.filter { owner in
        guard apps[owner] == client, let record = readings[owner], record.ownerID == uid,
          record.start <= service.start, appPaths[owner]?.hasSuffix(".app") == true
        else { return false }
        return !accessories.contains(owner)
      }
      return matches.count == 1 ? matches.first : nil
    }

    func appOwner(_ pid: Int32) -> Int32? {
      var root: Int32?
      var ancestor = pid
      for _ in 0..<32 {
        guard let child = readings[ancestor] else { break }
        if apps[ancestor] != nil {
          if let root, let bundle = bundles[root], let parent = bundles[ancestor],
            bundle.hasPrefix(parent + ".") || bundle == parent
          {
            return ancestor
          }
          if let client = webKitClient(ancestor, service: child) { return client }
          if root == nil { root = ancestor }
          if !accessories.contains(ancestor) { break }
        }
        if let uid = child.ownerID, let path = child.executable,
          let range = path.range(of: ".app/Contents/"),
          let matches = packages[
            Executable(uid: uid, path: String(path[..<range.lowerBound]) + ".app")],
          matches.count == 1
        {
          return matches.first
        }
        guard child.parent > 1, let parent = readings[child.parent],
          parent.ownerID == child.ownerID, parent.start <= child.start
        else { break }
        ancestor = child.parent
      }
      return root
    }

    var tools = [Executable: [Int32]]()
    for (pid, reading) in readings {
      if let app = appOwner(pid) {
        owners[pid] = app
      } else if let uid = reading.ownerID, let path = reading.executable, path.hasPrefix("/") {
        tools[Executable(uid: uid, path: path), default: []].append(pid)
      }
    }
    for pids in tools.values where pids.count > 1 {
      // vx-bot/NOTE: Keep a stable representative for pinning and row selection.
      guard
        let first = pids.min(by: { (readings[$0]?.start ?? 0, $0) < (readings[$1]?.start ?? 0, $1) }
        )
      else { continue }
      for pid in pids { owners[pid] = first }
    }
  }

  func owner(of pid: Int32) -> Int32 { owners[pid] ?? pid }
}
