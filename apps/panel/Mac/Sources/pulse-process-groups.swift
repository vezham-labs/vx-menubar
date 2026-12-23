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
