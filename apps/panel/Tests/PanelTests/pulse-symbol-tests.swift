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
}
