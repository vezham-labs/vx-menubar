import AppKit
import DisplayKit
import SwiftUI

extension Control {
  func keyboardValue(from value: Double, step: Double, scale: BrightnessScale?) -> Double {
    if self == .mute { return value > 0 ? 0 : 1 }
    guard self == .brightness, let scale, scale.percent > 0 else {
      return min(1, max(0, value + step))
    }
    // Land on the crossover before entering the next range, even after 64 fine steps.
    let boundary = scale.threshold
    let dimming = value < boundary || (value == boundary && step < 0)
    let lower = dimming ? 0 : boundary
    let upper = dimming ? boundary : 1
    let next = value + step * (upper - lower)
    let tolerance = 64 * Double.ulpOfOne
    if next <= lower + tolerance { return lower }
    if next >= upper - tolerance { return upper }
    return next
  }
}

struct MediaAdjustment {
  let action: ShortcutAction
  let reverseFine: Bool

  init?(_ key: Int, modifiers: NSEvent.ModifierFlags) {
    switch key {
    case 2: action = modifiers.contains(.control) ? .contrastUp : .brightnessUp
    case 3: action = modifiers.contains(.control) ? .contrastDown : .brightnessDown
    case 0: action = .volumeUp
    case 1: action = .volumeDown
    case 7: action = .mute
    default: return nil
    }
    reverseFine = modifiers.contains([.shift, .option])
  }
}

extension ShortcutAction {
  func step(fineBrightness: Bool, fineVolume: Bool, reverseFine: Bool) -> Double {
    let fine = (isVolume ? fineVolume : fineBrightness) != reverseFine
    return (increase ? 1.0 : -1.0) / (fine ? 64 : 16)
  }
}

extension PanelModel {
  func handleMedia(_ command: MediaAdjustment, pressed: Bool, remote: Bool) -> Bool {
    let action = command.action
    if !remote && !(action.isVolume ? shortcuts.volumeKeys : shortcuts.brightnessKeys) {
      return false
    }
    return adjust(
      action, pressed: pressed, remote: remote, physicalKey: !remote,
      reverseFine: command.reverseFine)
  }

  func handleShortcut(_ action: ShortcutAction) {
    if cleaner.active {
      if action == .cleanScreen { cleaner.stop() }
      return
    }
    guard link.state != .controlling else { return }
    if action == .showPulse {
      togglePulse()
      return
    }
    if action == .toggleAwake {
      toggleAwake()
      return
    }
    if action == .cleanScreen {
      toggleCleaning()
      return
    }
    _ = adjust(action, pressed: true, remote: false, physicalKey: false, reverseFine: false)
  }

  private func adjust(
    _ action: ShortcutAction, pressed: Bool, remote: Bool, physicalKey: Bool, reverseFine: Bool
  ) -> Bool {
    let control = action.control
    let step = action.step(
      fineBrightness: shortcuts.fineBrightness, fineVolume: shortcuts.fineVolume,
      reverseFine: reverseFine)
    let target = remote && action.isVolume ? KeyTarget.activeOutput : action.target(options)
    var targets: [Screen]
    if remote && !action.isVolume {
      targets = screens.filter { $0.id == CGMainDisplayID() }
    } else {
      var current: CGDirectDisplayID?
      switch target {
      case .pointer:
        current =
          NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }?.cgDirectDisplayID
      case .focused:
        current = KeyTarget.focusedDisplay() ?? CGMainDisplayID()
      case .activeOutput:
        let output = OutputAudio()
        switch AudioRouting.destination(
          for: control, output: output.name, volume: output.volume, muted: output.muted,
          monitors: screens.map(\.audioName))
        {
        case .system:
          guard !physicalKey else { return false }
          guard pressed else { return true }
          return adjustOutput(output, control: control, step: step)
        case .monitor(let index): current = screens[index].id
        case nil: return false
        }
      default: break
      }
      let candidates = screens.map {
        KeyTarget.Candidate(
          id: $0.id, group: Mirroring.group(for: $0.id), builtIn: $0.builtIn,
          enabled: $0.profile.keyboard)
      }
      let selected = target.select(candidates, current: current)
      targets = screens.filter { selected.contains($0.id) }
    }
    targets = targets.filter { $0.values[control] != nil }
    guard !targets.isEmpty else { return false }
    guard pressed else { return true }
    for screen in targets {
      guard let value = screen.values[control] else { continue }
      let scale =
        control == .brightness && options.separateScale && screen.isCombined
        ? screen.scale : nil
      let next = control.keyboardValue(from: value, step: step, scale: scale)
      screen.change(control, next)
      if !screen.profile.hideIndicator, let applied = screen.values[control] {
        hud.show(
          control, applied, Mirroring.group(for: screen.id), style: options.indicator,
          scale: scale)
      }
    }
    return true
  }

  private func adjustOutput(_ output: OutputAudio, control: Control, step: Double) -> Bool {
    audio = output
    if control == .volume, let value = output.volume {
      volume(min(1, max(0, value + step)))
    } else if control == .mute, output.muted != nil {
      mute()
    } else {
      return false
    }
    guard audio.id == output.id, audio.name == output.name else { return false }
    let level = control == .volume ? audio.volume : audio.muted.map { $0 ? 1.0 : 0.0 }
    guard let level else { return false }
    hud.show(control, level, CGMainDisplayID(), style: options.indicator, scale: nil)
    return true
  }
}

@MainActor
final class LevelHUD {
  private let system = SystemIndicator()
  private var panels: [CGDirectDisplayID: NSPanel] = [:]
  private var dismiss: [CGDirectDisplayID: Task<Void, Never>] = [:]

  func show(
    _ key: Control, _ value: Double, _ id: CGDirectDisplayID, style: IndicatorStyle,
    scale: BrightnessScale?
  ) {
    let reading = IndicatorReading(value: value, scale: scale)
    switch style {
    case .hidden: break
    case .panel: present(key, reading, id)
    case .system:
      system.show(key, value: reading.amount, display: id) { [weak self] in
        self?.present(key, reading, id)
      }
    }
  }

  private func present(_ key: Control, _ reading: IndicatorReading, _ id: CGDirectDisplayID) {
    let value = reading.amount
    guard let screen = NSScreen.screens.first(where: { $0.cgDirectDisplayID == id }) else { return }
    dismiss[id]?.cancel()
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
      panels[id]
      ?? NSPanel(
        contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
        defer: false)
    window.isReleasedWhenClosed = false
    window.backgroundColor = .clear
    window.isOpaque = false
    window.level = .popUpMenu
    window.ignoresMouseEvents = true
    window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    window.contentView = NSHostingView(
      rootView: HStack(spacing: 10) {
        Image(systemName: icon)
        if let phase = reading.phase { Text(phase).font(.caption) }
        if key == .mute {
          Text(value == 1 ? "Muted" : "Unmuted")
        } else {
          ProgressView(value: value).progressViewStyle(.linear)
          Text(value, format: .percent.precision(.fractionLength(0))).monospacedDigit()
        }
      }.padding(.horizontal, 16).frame(width: 250, height: 46).glassEffect(.regular, in: .capsule))
    window.setFrame(frame, display: true)
    window.orderFrontRegardless()
    panels[id] = window
    dismiss[id] = Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(1000))
      guard !Task.isCancelled else { return }
      self?.panels.removeValue(forKey: id)?.close()
      self?.dismiss[id] = nil
    }
  }
}
