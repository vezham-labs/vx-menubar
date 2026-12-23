import AppKit
import Symbols

// vx-bot/NOTE: Keep the status button itself responsible for input, layout and accessibility.
@MainActor
final class PulseSymbol: NSImageView {
  private var speed: Double?

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  static func cadence(_ load: Double?) -> Double {
    guard let load, load.isFinite, load > 0 else { return 0.5 }
    switch load {
    case ..<20: return 0.5
    case ..<50: return 1
    case ..<80: return 1.6
    default: return 2.25
    }
  }

  func show(on button: NSStatusBarButton, load: Double?) {
    if superview == nil {
      setAccessibilityElement(false)
      image = NSImage(systemSymbolName: "waveform", accessibilityDescription: nil)
      imageScaling = .scaleProportionallyUpOrDown
      translatesAutoresizingMaskIntoConstraints = false
      button.addSubview(self)
      NSLayoutConstraint.activate([
        trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -6),
        centerYAnchor.constraint(equalTo: button.centerYAnchor),
        widthAnchor.constraint(equalToConstant: 18),
        heightAnchor.constraint(equalToConstant: 16),
      ])
    }
    if button.image?.accessibilityDescription != "Panel Pulse" {
      let spacer = NSImage(size: NSSize(width: 18, height: 16))
      spacer.accessibilityDescription = "Panel Pulse"
      button.image = spacer
    }
    let next = Self.cadence(load)
    guard next != speed else { return }
    speed = next
    removeAllSymbolEffects(animated: false)
    addSymbolEffect(.variableColor.iterative, options: .repeating.speed(next))
  }

  func hide() {
    guard superview != nil else { return }
    removeAllSymbolEffects(animated: false)
    removeFromSuperview()
    speed = nil
  }
}
