import AppKit
import DisplayKit

enum KeyTarget: String, CaseIterable, Codable {
  case activeOutput = "Active audio output"
  case pointer = "Under the pointer"
  case focused = "Focused window"
  case all = "All displays"
  case builtIn = "Built-in only"
  case external = "External displays"

  struct Candidate: Equatable {
    let id: CGDirectDisplayID
    let group: CGDirectDisplayID
    let builtIn: Bool
    let enabled: Bool
  }

  func select(_ screens: [Candidate], current: CGDirectDisplayID?) -> [CGDirectDisplayID] {
    let group = screens.first { $0.id == current }?.group ?? current
    return screens.filter {
      guard $0.enabled else { return false }
      switch self {
      case .all: return true
      case .builtIn: return $0.builtIn
      case .external: return !$0.builtIn
      case .activeOutput: return $0.id == current
      case .pointer, .focused: return $0.group == group
      }
    }.map(\.id)
  }

  @MainActor
  static func focusedDisplay() -> CGDirectDisplayID? {
    // vx-bot/NOTE: Compare the front application's window and displays in Core Graphics coordinates.
    guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
      let windows = CGWindowListCopyWindowInfo(
        [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
    else { return nil }
    for window in windows
    where window[kCGWindowOwnerPID as String] as? pid_t == pid
      && window[kCGWindowLayer as String] as? Int == 0
    {
      guard let bounds = window[kCGWindowBounds as String] as? NSDictionary,
        let rect = CGRect(dictionaryRepresentation: bounds), !rect.isEmpty
      else { continue }
      let matches = NSScreen.screens.compactMap(\.cgDirectDisplayID).compactMap {
        id -> (CGDirectDisplayID, CGFloat)? in
        let overlap = CGDisplayBounds(id).intersection(rect)
        return overlap.isEmpty ? nil : (id, overlap.width * overlap.height)
      }
      if let best = matches.max(by: { $0.1 < $1.1 }) { return best.0 }
    }
    return nil
  }
}

extension ShortcutAction {
  var control: Control {
    switch self {
    case .contrastUp, .contrastDown: .contrast
    case .volumeUp, .volumeDown: .volume
    case .mute: .mute
    default: .brightness
    }
  }

  var increase: Bool {
    switch self {
    case .brightnessUp, .contrastUp, .volumeUp, .builtInUp, .externalUp: true
    default: false
    }
  }

  func target(_ options: PanelOptions) -> KeyTarget {
    switch self {
    case .builtInDown, .builtInUp: .builtIn
    case .externalDown, .externalUp: .external
    default: isVolume ? options.volumeTarget : options.brightnessTarget
    }
  }
}
