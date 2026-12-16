import DisplayKit
import Foundation
import LinkKit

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
