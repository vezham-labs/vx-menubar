import AppKit
import Testing

@testable import Panel

@MainActor
struct PulseSymbolTests {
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
}
