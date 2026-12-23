import Foundation

struct PulseProcessGroups {
  private struct Executable: Hashable {
    let uid: uid_t
    let path: String
  }

  struct Session {
    let parent: Int32
    let started: UInt64
  }

  private var owners: [Int32: Int32] = [:]
  private(set) var serviceURLs: [Int32: URL] = [:]

  init(
    readings: [Int32: PulseProcesses.Reading], apps: [Int32: String], bundles: [Int32: String],
    accessories: Set<Int32>, appPaths: [Int32: String], sessions: [Int32: Session] = [:]
  ) {
    // vx-bot/NOTE: launchd may start a helper independently of its parent.
    // Only associate an exact package path with one running owner of the same user.
    var packages: [Executable: [Int32]] = [:]
    for (pid, path) in appPaths where path.hasSuffix(".app") && apps[pid] != nil {
      guard let uid = readings[pid]?.ownerID else { continue }
      packages[Executable(uid: uid, path: path), default: []].append(pid)
    }

    // vx-bot/NOTE: A headless app can launch from another app without
    // registering with Workspace. Keep each exact install path separate.
    let user = getuid()
    var services: [Executable: [Int32]] = [:]
    for (pid, record) in readings where apps[pid] == nil {
      guard let uid = record.ownerID, uid == user, let path = record.executable,
        path.hasPrefix("/"), let boundary = path.range(of: ".app/Contents/"),
        path[boundary.upperBound...].hasPrefix("MacOS/")
      else { continue }
      let binary = path[boundary.upperBound...].dropFirst("MacOS/".count)
      let stem = path[..<boundary.lowerBound]
      let package = String(stem) + ".app"
      guard !binary.isEmpty, !binary.contains("/"), !stem.hasSuffix("/"),
        packages[Executable(uid: uid, path: package)] == nil
      else { continue }
      services[Executable(uid: uid, path: path), default: []].append(pid)
      serviceURLs[pid] = URL(filePath: package, directoryHint: .isDirectory)
    }

    func oldest(_ ids: [Int32]) -> Int32? {
      ids.min { (readings[$0]?.start ?? 0, $0) < (readings[$1]?.start ?? 0, $1) }
    }
    var serviceOwners: [Int32: Int32] = [:]
    for ids in services.values {
      guard let owner = oldest(ids) else { continue }
      for id in ids { serviceOwners[id] = owner }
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

    let systemClients = PulseResourceGroup.clients(
      readings: readings, appPaths: appPaths, user: user)

    func appOwner(_ pid: Int32) -> Int32? {
      if let owner = systemClients[pid] { return owner }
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
        if root == nil, let service = serviceOwners[ancestor] { return service }
        var parentID = child.parent
        if let session = sessions[parentID] {
          guard let started = child.startedMicros, session.started <= started else { break }
          parentID = session.parent
        }
        guard parentID > 1, let parent = readings[parentID],
          parent.ownerID == child.ownerID, parent.start <= child.start
        else { break }
        ancestor = parentID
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
    // vx-bot/NOTE: Sessions can share a host. Reuse its resolved app owner
    // before unrelated tool instances are grouped by executable.
    for (pid, session) in sessions where readings[session.parent] != nil {
      owners[pid] = owners[session.parent]
    }
    for pids in tools.values where pids.count > 1 {
      // vx-bot/NOTE: Keep a stable representative for pinning and row selection.
      guard let first = oldest(pids) else { continue }
      for pid in pids { owners[pid] = first }
    }
  }

  func owner(of pid: Int32) -> Int32 { owners[pid] ?? pid }
}
