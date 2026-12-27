import Testing

@testable import DisplayKit

@MainActor
private final class TestDisplay {
  let original = GammaTable(red: [0, 0.4, 1], green: [0, 0.3, 0.9], blue: [0, 0.2, 0.8])
  lazy var current = original
  var readable = true
  var writable = true
  var transform: (GammaTable) -> GammaTable = { $0 }
  var writes = 0

  func controller() -> GammaDimming {
    GammaDimming(
      read: { self.readable ? self.current : nil },
      write: { table in
        guard self.writable else { return false }
        self.current = self.transform(table)
        self.writes += 1
        return true
      })
  }
}

@MainActor
struct GammaTests {
  @Test func scalesOriginalCalibrationWithoutCompounding() {
    let display = TestDisplay()
    let gamma = display.controller()
    #expect(gamma.isAvailable)
    #expect(gamma.set(0))
    #expect(display.current.red.last == 0.15)
    #expect(gamma.set(0.5))
    #expect(gamma.isApplied)
    #expect(display.current.red == display.original.red.map { $0 * 0.575 })
    #expect(display.current.green == display.original.green.map { $0 * 0.575 })
    #expect(display.current.blue == display.original.blue.map { $0 * 0.575 })
    #expect(gamma.set(1))
    #expect(display.current == display.original)
    #expect(gamma.restore())
    #expect(display.writes == 3)
  }

  @Test func optionalBlackCanBeRestoredButNeverAdoptedAsBaseline() {
    let display = TestDisplay()
    let gamma = display.controller()
    #expect(gamma.set(0, allowBlack: true))
    #expect(display.current.red.allSatisfy { $0 == 0 })
    #expect(gamma.isApplied && gamma.isAvailable)
    let other = display.controller()
    #expect(!other.isAvailable)
    #expect(!other.set(0.5))
    #expect(gamma.set(0.5, allowBlack: true))
    #expect(display.current.red.last == 0.5)
    #expect(gamma.set(0, allowBlack: true))
    #expect(gamma.restore())
    #expect(display.current == display.original)
  }

  @Test func failedOrInvalidInputDoesNotDim() {
    let display = TestDisplay()
    let gamma = display.controller()
    for value in [Double.nan, .infinity, -0.1, 1.1] { #expect(!gamma.set(value)) }
    display.readable = false
    #expect(!gamma.isAvailable)
    #expect(!gamma.set(0.5))
    display.readable = true
    display.writable = false
    #expect(!gamma.set(0.5))
    #expect(gamma.restore())
    #expect(display.writes == 0)
  }

  @Test func ignoredWriteRequiresFallback() {
    let display = TestDisplay()
    let original = display.original
    display.transform = { _ in original }
    let gamma = display.controller()
    #expect(!gamma.set(0.6))
    #expect(gamma.restore())
    #expect(display.current == original)
    #expect(display.writes == 1)
  }

  @Test func inaccurateWriteCanBeUndoneBeforeFallback() {
    let display = TestDisplay()
    display.transform = { $0.dimmed(to: 0.99) }
    let gamma = display.controller()
    #expect(!gamma.set(0.5))
    #expect(display.current != display.original)
    display.transform = { $0 }
    #expect(gamma.restore())
    #expect(display.current == display.original)
  }

  @Test func retriesAnInaccurateRestoreUntilTheOriginalIsVerified() {
    let display = TestDisplay()
    let gamma = display.controller()
    #expect(gamma.set(0.5))
    display.transform = { $0.dimmed(to: 0.95) }
    #expect(!gamma.restore())
    display.transform = { $0.dimmed(to: 0.98) }
    #expect(!gamma.restore())
    #expect(display.current != display.original)
    display.transform = { $0 }
    #expect(gamma.restore())
    #expect(display.current == display.original)
    #expect(!gamma.isApplied)
    #expect(display.writes == 4)
  }

  @Test func relinquishesAnInaccurateRestoreWhenAnotherAppAdjustsTheCurve() {
    let display = TestDisplay()
    let gamma = display.controller()
    #expect(gamma.set(0.5))
    display.transform = { $0.dimmed(to: 0.95) }
    #expect(!gamma.restore())
    let external = display.current.dimmed(to: 0.9995)
    display.current = external
    display.transform = { $0 }
    #expect(gamma.restore())
    #expect(display.current == external)
    #expect(display.writes == 2)
  }

  @Test func retainsOwnershipUntilRestorationSucceeds() {
    let display = TestDisplay()
    let gamma = display.controller()
    #expect(gamma.set(0.6))
    display.readable = false
    #expect(!gamma.restore())
    display.readable = true
    display.writable = false
    #expect(!gamma.restore())
    display.writable = true
    #expect(gamma.restore())
    #expect(display.current == display.original)
  }

  @Test func transientReadFailureDoesNotLoseTheOriginal() {
    let display = TestDisplay()
    let gamma = display.controller()
    display.transform = { [weak display] value in
      display?.readable = false
      return value
    }
    #expect(!gamma.set(0.6))
    #expect(!gamma.restore())
    display.transform = { $0 }
    display.readable = true
    #expect(gamma.restore())
    #expect(display.current == display.original)
  }

  @Test(arguments: [true, false])
  func preservesAnotherAppsAdjustment(adjustAgain: Bool) {
    let display = TestDisplay()
    let gamma = display.controller()
    #expect(gamma.set(0.6))
    let external = display.current.dimmed(to: 0.9995)
    display.current = external
    #expect(!gamma.isApplied)
    if adjustAgain { #expect(!gamma.set(0.1)) }
    #expect(gamma.restore())
    #expect(display.current == external)
    #expect(display.writes == 1)
  }
}
