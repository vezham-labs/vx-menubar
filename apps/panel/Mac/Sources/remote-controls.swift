import DisplayKit
import Foundation
import LinkKit

extension RemoteLevels {
  var isSystemOutput: Bool { id.hasPrefix("audio:") }
}

struct RemoteControls {
  enum Target: Hashable {
    case display(ObjectIdentifier)
    case output(UInt32, String)

    var prefix: String {
      switch self {
      case .display: "display:"
      case .output: "audio:"
      }
    }
  }

  struct Source {
    let target: Target
    let name: String
    let values: [Control: Double]

    init(display: AnyObject, name: String, values: [Control: Double]) {
      target = .display(ObjectIdentifier(display))
      self.name = Self.label(name, fallback: "Display")
      self.values = values
    }

    init(output: UInt32, name: String, volume: Double?, muted: Bool?) {
      target = .output(output, name)
      self.name = "Sound · " + Self.label(name, fallback: "Default output")
      var controls: [Control: Double] = [:]
      if output != 0 {
        controls[.volume] = volume
        controls[.mute] = muted.map { $0 ? 1 : 0 }
      }
      values = controls
    }

    private static func label(_ name: String, fallback: String) -> String {
      let clean = name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
      let label = String(decoding: clean.utf8.prefix(76), as: UTF8.self)
      return label.isEmpty ? fallback : label
    }
  }

  private struct Attachment {
    let id: String
    let controls: Set<Control>
  }

  private var advertised: [Target: Attachment] = [:]

  mutating func detach(_ target: Target) {
    advertised[target] = nil
  }

  mutating func levels(_ sources: [Source]) -> [RemoteLevels] {
    var next: [Target: Attachment] = [:]
    var result: [RemoteLevels] = []
    let names = Dictionary(grouping: sources, by: \.name)
    var occurrences: [String: Int] = [:]
    for source in sources {
      let values = source.values.filter { key, value in
        (0...1).contains(value) && (key != .mute || value == 0 || value == 1)
      }
      guard !values.isEmpty, next[source.target] == nil else { continue }
      // vx-bot/NOTE: Model names can repeat and macOS can recycle display IDs on replug.
      // Keep the token for this attachment only. Hardware identifiers stay on the host.
      let id = advertised[source.target]?.id ?? source.target.prefix + UUID().uuidString
      next[source.target] = Attachment(id: id, controls: Set(values.keys))
      var name = source.name
      if names[name, default: []].count > 1 {
        occurrences[name, default: 0] += 1
        name += " \(occurrences[name, default: 1])"
      }
      result.append(
        RemoteLevels(
          id: id, name: name, brightness: values[.brightness], contrast: values[.contrast],
          volume: values[.volume], muted: values[.mute].map { $0 == 1 }))
    }
    advertised = next
    return result
  }

  func resolve(_ id: String, control: Control, amount: Double) -> Target? {
    guard (0...1).contains(amount), control != .mute || amount == 0 || amount == 1 else {
      return nil
    }
    return advertised.first { $0.value.id == id && $0.value.controls.contains(control) }?.key
  }
}
