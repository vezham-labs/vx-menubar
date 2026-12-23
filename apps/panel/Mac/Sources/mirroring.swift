import AppKit
import DisplayKit

@MainActor
enum Mirroring {
  typealias ID = CGDirectDisplayID

  struct Display {
    let displayID: ID
    let name: String
    let host: NSScreen
  }

  struct Endpoint: Equatable {
    let id: ID
    let source: ID
    let physical: Bool
    let adjustable: Bool
    let mirrored: Bool
  }

  struct Route: Equatable {
    let id: ID
    let host: ID
  }

  struct Plan: Equatable {
    let source: ID
    let targets: [ID]
  }

  enum Failure: LocalizedError, Equatable {
    case unavailable
    case changed
    case rejected(CGError)

    var errorDescription: String? {
      switch self {
      case .unavailable:
        "Mirroring needs two available physical displays. Check System Settings → Displays."
      case .changed:
        "The display arrangement changed. Refresh devices and try again."
      case .rejected(let reason):
        "macOS couldn’t change mirroring (\(reason.rawValue)). Exit full screen or use System Settings → Displays."
      }
    }
  }

  static func group(for id: ID) -> ID {
    let source = CGDisplayMirrorsDisplay(id)
    return source == kCGNullDirectDisplay ? id : source
  }

  // vx-bot/NOTE: Hardware mirrors can be online without an NSScreen of their own.
  // Only share a window host within one mirror set. Each display keeps its physical control ID.
  static func routes(_ endpoints: [Endpoint], visible: [ID]) -> [Route] {
    var result = visible.map { Route(id: $0, host: $0) }
    for peer in endpoints.sorted(by: { $0.id < $1.id }) where peer.physical && peer.mirrored {
      guard !visible.contains(peer.id) else { continue }
      if let host = visible.first(where: { id in
        endpoints.contains { $0.id == id && $0.source == peer.source }
      }) {
        result.append(Route(id: peer.id, host: host))
      }
    }
    return result
  }

  static func displays() -> [Display] {
    let screens = NSScreen.screens
    let visible = screens.compactMap(\.cgDirectDisplayID)
    let endpoints = (try? snapshot()) ?? []
    return routes(endpoints, visible: visible).compactMap { route in
      guard let host = screens.first(where: { $0.cgDirectDisplayID == route.host }) else {
        return nil
      }
      let fallback = route.id == route.host ? host.localizedName : "Display \(route.id)"
      let mirrored = endpoints.contains { $0.id == route.id && $0.mirrored }
      let name = mirrored ? ApplePanel.productName(route.id) ?? fallback : fallback
      return Display(displayID: route.id, name: name, host: host)
    }
  }

  static func plan(_ endpoints: [Endpoint], main: ID) throws -> Plan {
    let mirrors = endpoints.filter(\.mirrored)
    if !mirrors.isEmpty {
      guard mirrors.allSatisfy({ $0.physical && $0.adjustable }) else { throw Failure.unavailable }
      let sources = Set(mirrors.filter { $0.id == $0.source }.map(\.id))
      let peers = mirrors.filter { $0.id != $0.source }
      guard !sources.isEmpty, sources == Set(peers.map(\.source)) else { throw Failure.changed }
      return Plan(source: kCGNullDirectDisplay, targets: peers.map(\.id).sorted())
    }
    let eligible = endpoints.filter { $0.physical && $0.adjustable }.map(\.id)
    guard eligible.contains(main), eligible.count >= 2 else { throw Failure.unavailable }
    return Plan(source: main, targets: eligible.filter { $0 != main }.sorted())
  }

  static var isMirrored: Bool {
    (try? onlineIDs().contains {
      CGDisplayIsInMirrorSet($0) != 0 || CGDisplayIsInHWMirrorSet($0) != 0
    }) ?? false
  }

  static var hasExternalDisplay: Bool {
    (try? snapshot().contains { $0.physical && CGDisplayIsBuiltin($0.id) == 0 }) ?? false
  }

  static var canToggle: Bool {
    (try? plan(snapshot(), main: CGMainDisplayID())) != nil
  }

  private static func onlineIDs() throws -> [ID] {
    var count: UInt32 = 0
    guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else {
      throw Failure.changed
    }
    var ids = [ID](repeating: 0, count: Int(count) + 1)
    var found: UInt32 = 0
    guard CGGetOnlineDisplayList(count + 1, &ids, &found) == .success, found == count else {
      throw Failure.changed
    }
    return Array(ids.prefix(Int(found))).sorted()
  }

  private static func snapshot() throws -> [Endpoint] {
    try onlineIDs().map { id in
      let name = ApplePanel.productName(id) ?? ""
      let identity = ApplePanel.identity(id, name: name)
      let physical =
        !identity.isVirtual && CGDisplayVendorNumber(id) != 0xF0F0
        && !name.localizedCaseInsensitiveContains("dummy")
      let source = group(for: id)
      let mirrored =
        source != id || CGDisplayIsInMirrorSet(id) != 0 || CGDisplayIsInHWMirrorSet(id) != 0
      let adjustable =
        CGDisplayIsAlwaysInMirrorSet(id) == 0
        && (mirrored || (CGDisplayIsActive(id) != 0 && CGDisplayIsAsleep(id) == 0))
      return Endpoint(
        id: id, source: source, physical: physical, adjustable: adjustable, mirrored: mirrored)
    }
  }

  private struct Placement {
    let id: ID
    let uuid: CFUUID
    let x: Int32
    let y: Int32
    let mode: CGDisplayMode

    init(_ id: ID) throws {
      let origin = CGDisplayBounds(id).origin
      guard let x = Int32(exactly: origin.x), let y = Int32(exactly: origin.y),
        let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue(),
        let mode = CGDisplayCopyDisplayMode(id)
      else { throw Failure.changed }
      self.id = id
      self.uuid = uuid
      self.x = x
      self.y = y
      self.mode = mode
    }

    var stillConnected: Bool {
      guard let current = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else {
        return false
      }
      return CFEqual(current, uuid)
    }
  }

  private static var previous: [Placement] = []

  static func canRestore(_ saved: [ID], in endpoints: [Endpoint]) -> Bool {
    let members = endpoints.filter(\.mirrored)
    return Set(saved) == Set(members.map(\.id)) && Set(members.map(\.source)).count == 1
  }

  static func toggle() throws {
    let endpoints = try snapshot()
    let change = try plan(endpoints, main: CGMainDisplayID())
    let stopping = change.source == kCGNullDirectDisplay
    let save = stopping ? [] : try ([change.source] + change.targets).map(Placement.init)
    let restore =
      stopping && canRestore(previous.map(\.id), in: endpoints)
        && previous.allSatisfy(\.stillConnected) ? previous : []

    var transaction: CGDisplayConfigRef?
    let result = CGBeginDisplayConfiguration(&transaction)
    guard result == .success, let transaction else { throw Failure.rejected(result) }
    do {
      guard try snapshot() == endpoints else { throw Failure.changed }
      for target in change.targets {
        try check(CGConfigureDisplayMirrorOfDisplay(transaction, target, change.source))
      }
      // vx-bot/NOTE: A second stop attempt must still work if macOS rejected a saved mode.
      if stopping { previous = [] }
      for screen in restore {
        try check(CGConfigureDisplayWithDisplayMode(transaction, screen.id, screen.mode, nil))
        try check(
          CGConfigureDisplayOrigin(
            transaction, screen.id, screen.x, screen.y))
      }
    } catch {
      CGCancelDisplayConfiguration(transaction)
      throw error
    }
    // vx-bot/NOTE: Completion consumes the configuration on both success and failure.
    try check(CGCompleteDisplayConfiguration(transaction, .forSession))
    previous = save
  }

  private static func check(_ result: CGError) throws {
    if result != .success { throw Failure.rejected(result) }
  }
}
