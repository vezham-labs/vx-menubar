import AppKit
import DisplayKit
import SwiftUI

extension PanelModel {
  func handleMedia(_ key: Int, pressed: Bool, remote: Bool) -> Bool {
    let screen: Screen
    if !remote && [0, 1, 7].contains(key) {
      let output = OutputAudio()
      guard output.volume == nil, key != 7 || output.muted == nil,
        let match = AudioRouting.match(output: output.name, monitors: screens.map(\.audioName))
      else { return false }
      screen = screens[match]
    } else {
      let id =
        remote
        ? CGMainDisplayID()
        : NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }?.cgDirectDisplayID
      guard let target = screens.first(where: { $0.id == id }) else { return false }
      screen = target
    }
    let step = 1.0 / 16
    let fine = !remote && NSEvent.modifierFlags.contains([.shift, .option])
    let increment = (key == 2 || key == 0 ? step : -step) / (fine ? 4 : 1)
    let control: Control =
      switch key {
      case 2, 3:
        (!remote && !fine && NSEvent.modifierFlags.contains(.control)) ? .contrast : .brightness
      case 7: .mute
      default: .volume
      }
    if let value = screen.values[control] {
      if pressed {
        let next = control == .mute ? (value > 0 ? 0.0 : 1.0) : min(1, max(0, value + increment))
        screen.change(control, next)
        if let applied = screen.values[control] { hud.show(control, applied, screen.id) }
      }
      return true
    }
    if remote && pressed {
      audio = OutputAudio()
      if control == .volume, let value = audio.volume { volume(value + increment) }
      if control == .mute { mute() }
      return true
    }
    return false
  }
}

@MainActor
final class LevelHUD {
  private var panel: NSPanel?
  private var dismiss: Task<Void, Never>?
  func show(_ key: Control, _ value: Double, _ id: CGDirectDisplayID) {
    guard let screen = NSScreen.screens.first(where: { $0.cgDirectDisplayID == id }) else { return }
    dismiss?.cancel()
    let icon =
      switch key {
      case .brightness: "sun.max.fill"
      case .volume: "speaker.wave.2.fill"
      case .mute: value == 1 ? "speaker.slash.fill" : "speaker.wave.2.fill"
      case .contrast: "circle.lefthalf.filled"
      }
    let frame = NSRect(
      x: screen.frame.midX - 125, y: screen.visibleFrame.minY + 56, width: 250, height: 46)
    let window =
      panel
      ?? NSPanel(
        contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
        defer: false)
    window.backgroundColor = .clear
    window.isOpaque = false
    window.level = .popUpMenu
    window.ignoresMouseEvents = true
    window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    window.contentView = NSHostingView(
      rootView: HStack(spacing: 10) {
        Image(systemName: icon)
        if key == .mute {
          Text(value == 1 ? "Muted" : "Unmuted")
        } else {
          ProgressView(value: value).progressViewStyle(.linear)
          Text(value, format: .percent.precision(.fractionLength(0))).monospacedDigit()
        }
      }.padding(.horizontal, 16).frame(width: 250, height: 46).glassEffect(.regular, in: .capsule))
    window.setFrame(frame, display: true)
    window.orderFrontRegardless()
    panel = window
    dismiss = Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(1000))
      guard !Task.isCancelled else { return }
      self?.panel?.orderOut(nil)
    }
  }
}
