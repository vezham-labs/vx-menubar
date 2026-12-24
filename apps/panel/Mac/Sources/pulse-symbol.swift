import AppKit
import SwiftUI

@MainActor
enum PanelMenuIcon {
  private static let panel = Bundle.main.url(forResource: "MenuBarTemplate", withExtension: "svg")
    .flatMap { loadTemplate($0) }
  private static let transferIcon = NSImage(
    systemSymbolName: "tray.and.arrow.down.fill", accessibilityDescription: "Panel transfer")
  private static let awakeIcon = NSImage(
    systemSymbolName: "cup.and.saucer.fill", accessibilityDescription: "Panel Awake")

  static func loadTemplate(_ url: URL) -> NSImage? {
    guard let image = NSImage(contentsOf: url), image.isValid else { return nil }
    image.isTemplate = true
    image.accessibilityDescription = "Panel"
    return image
  }

  static func image(transfer: Bool, awake: Bool) -> NSImage? {
    if transfer { return transferIcon }
    if awake { return awakeIcon }
    return panel
  }
}

enum PulseCharacter: String, CaseIterable, Codable {
  case waveform = "Waveform"
  case hare = "Hare"
  case bird = "Bird"
  case runner = "Runner"
  case fan = "Fan"

  var symbol: String {
    switch self {
    case .waveform: "waveform"
    case .hare: "hare.fill"
    case .bird: "bird.fill"
    case .runner: "figure.run"
    case .fan: "fanblades.fill"
    }
  }
}

private struct PulseGlyph: View, Equatable {
  let character: PulseCharacter
  let reversed: Bool
  let speed: Double?

  var body: some View {
    let options = SymbolEffectOptions.repeating.speed(speed ?? 1)
    let glyph = Image(systemName: character.symbol).resizable().scaledToFit()
    Group {
      switch character {
      case .waveform:
        glyph.symbolEffect(.variableColor.iterative, options: options, isActive: speed != nil)
      case .fan:
        glyph.symbolEffect(.rotate, options: options, isActive: speed != nil)
      case .hare, .bird, .runner:
        glyph.symbolEffect(.wiggle.forward, options: options, isActive: speed != nil)
      }
    }
    .scaleEffect(x: reversed ? -1 : 1, y: 1)
    .symbolRenderingMode(.monochrome)
    .frame(width: 18, height: 16)
    .accessibilityHidden(true)
  }
}

struct PulseCharacterSettings: View {
  @Binding var options: PulseOptions
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    Picker(
      "Menu bar icon",
      selection: Binding(
        get: { options.menuCharacter },
        set: {
          options.menuCharacter = $0
          options.animateIcon = $0 != nil
        })
    ) {
      Label {
        Text("Panel")
      } icon: {
        if let image = PanelMenuIcon.image(transfer: false, awake: false) {
          Image(nsImage: image)
        }
      }.tag(PulseCharacter?.none)
      ForEach(PulseCharacter.allCases, id: \.self) { icon in
        Label(icon.rawValue, systemImage: icon.symbol).tag(Optional(icon))
      }
    }
    if let icon = options.menuCharacter {
      HStack {
        PulseGlyph(
          character: icon, reversed: options.reverseIcon == true,
          speed: options.animateIcon && !reduceMotion ? 1 : nil)
        Text(icon.rawValue)
        Spacer()
        Button {
          options.reverseIcon = options.reverseIcon != true
        } label: {
          Image(systemName: "arrow.left.and.right")
        }.accessibilityLabel("Flip direction").help("Flip direction")
        Button {
          options.animateIcon.toggle()
        } label: {
          Label(
            options.animateIcon ? "Pause" : "Play",
            systemImage: options.animateIcon ? "pause.fill" : "play.fill")
        }.disabled(reduceMotion)
      }.buttonStyle(.glass).controlSize(.small)
      Text(
        reduceMotion
          ? "Reduce Motion keeps the icon still." : "The icon moves faster as CPU usage rises."
      ).supporting()
    }
  }
}

// vx-bot/NOTE: Keep the status button itself responsible for input, layout and accessibility.
@MainActor
final class PulseSymbol: NSView {
  private var host: NSHostingView<PulseGlyph>?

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

  func show(
    on button: NSStatusBarButton, character: PulseCharacter, reversed: Bool,
    playing: Bool, load: Double?
  ) {
    let glyph = PulseGlyph(
      character: character, reversed: reversed, speed: playing ? Self.cadence(load) : nil)
    if superview == nil {
      setAccessibilityElement(false)
      let view = NSHostingView(rootView: glyph)
      view.frame = bounds
      view.autoresizingMask = [.width, .height]
      view.sizingOptions = []
      addSubview(view)
      host = view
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
    if host?.rootView != glyph { host?.rootView = glyph }
  }

  func hide() {
    host?.removeFromSuperview()
    host = nil
    removeFromSuperview()
  }
}
