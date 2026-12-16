import DisplayKit
import Foundation
import LinkKit

extension TrustedPeer {
  // vx-bot/NOTE: The pairing role determines who listens, not who may send input.
  func sendsInput(_ reverse: Set<UUID>) -> Bool {
    receiving ? reverse.contains(id) : input
  }

  func acceptsInput(_ reverse: Set<UUID>) -> Bool {
    receiving ? input : reverse.contains(id)
  }
}

// vx-bot/NOTE: Keep both permissions and the edge together by pairing ID, so
// a Mac with the same name never inherits permission after re-pairing.
struct InputRoutes {
  private struct Route: Codable {
    let edge: Edge
    let input: Bool
    let reverse: Bool
  }

  private let preferences: Preferences<[String: Route]>

  init(defaults: UserDefaults) {
    preferences = Preferences(defaults: defaults, key: "panel.link.inputRoutes")
  }

  func load(_ peers: [TrustedPeer]) -> (peers: [TrustedPeer], reverse: Set<UUID>) {
    let saved = preferences.read(or: [:])
    var reverse = Set<UUID>()
    let configured = peers.map { value in
      var peer = value
      let route = saved[value.id.uuidString]
      peer.edge = route?.edge ?? .full
      peer.input = route?.input == true
      if route?.reverse == true { reverse.insert(peer.id) }
      return peer
    }
    return (configured, reverse)
  }

  func hasRoute(for id: UUID) -> Bool {
    preferences.read(or: [:])[id.uuidString] != nil
  }

  func store(_ peers: [TrustedPeer], reverse: Set<UUID>) {
    var saved = preferences.read(or: [:])
    for peer in peers {
      saved[peer.id.uuidString] = Route(
        edge: peer.edge, input: peer.input, reverse: reverse.contains(peer.id))
    }
    preferences.write(saved)
  }

  func remove(_ id: UUID) {
    var saved = preferences.read(or: [:])
    saved[id.uuidString] = nil
    preferences.write(saved)
  }
}

enum Routes {
  static func suggestion(_ peers: [TrustedPeer], reverse: Set<UUID> = []) -> Edge {
    let used = peers.filter { $0.enabled && $0.sendsInput(reverse) }.map(\.edge)
    if used.contains(.full) { return .lower }
    return Edge.allCases.first { edge in !used.contains(where: edge.overlaps) } ?? .full
  }

  // vx-bot/NOTE: Adding a second right-hand Mac splits the edge evenly. A
  // manual change between halves swaps the two without creating a dead zone.
  static func reassigning(_ new: TrustedPeer, among peers: [TrustedPeer], reverse: Set<UUID> = [])
    -> [TrustedPeer]?
  {
    guard new.enabled && new.sendsInput(reverse) else { return [] }
    let existing = peers.filter {
      $0.id != new.id && $0.enabled && $0.sendsInput(reverse)
    }
    let conflicts = existing.filter { $0.edge.overlaps(new.edge) }
    guard var other = conflicts.first else { return [] }
    guard conflicts.count == 1, new.edge == .upper || new.edge == .lower else { return nil }
    other.edge = new.edge == .upper ? .lower : .upper
    guard !existing.contains(where: { $0.id != other.id && $0.edge.overlaps(other.edge) }) else {
      return nil
    }
    return [other]
  }
}

extension RemoteLevels {
  static func valid(_ values: [RemoteLevels]) -> Bool {
    values.count <= 64 && Set(values.map(\.id)).count == values.count
      && values.allSatisfy { level in
        !level.id.isEmpty && level.id.utf8.count <= 96 && level.name.utf8.count <= 128
          && [level.brightness, level.contrast, level.volume].compactMap { $0 }
            .allSatisfy { (0...1).contains($0) }
      }
  }

  func supports(_ control: Control) -> Bool {
    switch control {
    case .brightness: brightness != nil
    case .contrast: contrast != nil
    case .volume: volume != nil
    case .mute: muted != nil
    }
  }

  func changing(_ control: Control, to value: Double) -> RemoteLevels {
    RemoteLevels(
      id: id, name: name, brightness: control == .brightness ? value : brightness,
      contrast: control == .contrast ? value : contrast,
      volume: control == .volume ? value : volume,
      muted: control == .mute ? value == 1 : muted)
  }
}
