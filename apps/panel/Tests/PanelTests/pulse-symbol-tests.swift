import AppKit
import Testing

@testable import Panel

@MainActor
struct PulseSymbolTests {
  @Test func panelUsesMonochromeMenuArtwork() throws {
    let source = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
      .appending(path: "Mac/Resources/MenuBarTemplate.svg")
    let icon = try #require(PanelMenuIcon.loadTemplate(source))
    #expect(icon.size == NSSize(width: 18, height: 18))
    #expect(icon.isTemplate)
    #expect(icon.accessibilityDescription == "Panel")
  }

  @Test func transferTakesPriorityOverAwake() {
    #expect(
      PanelMenuIcon.image(transfer: true, awake: true)?.accessibilityDescription == "Panel transfer"
    )
    #expect(
      PanelMenuIcon.image(transfer: false, awake: true)?.accessibilityDescription == "Panel Awake")
  }

  @Test func animationTracksLoadInStableSpeedBands() {
    #expect(PulseSymbol.cadence(nil) == PulseSymbol.cadence(0))
    #expect(PulseSymbol.cadence(5) == PulseSymbol.cadence(15))
    #expect(PulseSymbol.cadence(15) < PulseSymbol.cadence(30))
    #expect(PulseSymbol.cadence(45) < PulseSymbol.cadence(70))
    #expect(PulseSymbol.cadence(70) < PulseSymbol.cadence(90))
    #expect(PulseSymbol.cadence(90) == PulseSymbol.cadence(100))
  }

  @Test func symbolsRenderOnMacAndPausePreservesChoice() throws {
    var options = PulseOptions()
    #expect(options.menuCharacter == nil)
    for icon in PulseCharacter.allCases {
      #expect(NSImage(systemSymbolName: icon.symbol, accessibilityDescription: nil) != nil)
      options.menuCharacter = icon
      options.reverseIcon = true
      options.animateIcon = false
      let data = try JSONEncoder().encode(options)
      let saved = try JSONDecoder().decode(PulseOptions.self, from: data)
      #expect(saved.menuCharacter == icon && saved.reverseIcon == true && !saved.animateIcon)
    }
  }

  @Test func theMenuKeepsOneGlyphAndTheButtonOwnsAllClicks() {
    let button = NSStatusBarButton(frame: NSRect(x: 0, y: 0, width: 90, height: 24))
    let symbol = PulseSymbol()
    for character in PulseCharacter.allCases {
      symbol.show(on: button, character: character, reversed: false, playing: true, load: 50)
      symbol.show(on: button, character: character, reversed: true, playing: false, load: nil)
      button.layoutSubtreeIfNeeded()
      #expect(symbol.superview === button)
      #expect(symbol.hitTest(.zero) == nil)
      #expect(symbol.subviews.count == 1)
      #expect(symbol.subviews.first?.frame.size == NSSize(width: 18, height: 16))
    }
    symbol.hide()
    #expect(symbol.superview == nil && symbol.subviews.isEmpty)
  }
}
