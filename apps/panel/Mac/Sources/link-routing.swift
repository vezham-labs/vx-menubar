import DisplayKit
import Foundation
import LinkKit

enum Routes {
  static func suggestion(_ peers: [TrustedPeer]) -> Edge {
    let used = peers.filter { $0.enabled && !$0.receiving && $0.input }.map(\.edge)
    if used.contains(.full) { return .lower }
    return Edge.allCases.first { edge in !used.contains(where: edge.overlaps) } ?? .full
  }

  // vx-bot/NOTE: Adding a second right-hand Mac splits the edge evenly. A
  // manual change between halves swaps the two without creating a dead zone.
  static func reassigning(_ new: TrustedPeer, among peers: [TrustedPeer]) -> [TrustedPeer]? {
    guard new.enabled && new.input && !new.receiving else { return [] }
    let existing = peers.filter {
      $0.id != new.id && $0.enabled && $0.input && !$0.receiving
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
