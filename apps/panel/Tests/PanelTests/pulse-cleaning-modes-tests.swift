import Foundation
import Testing

@testable import Panel

struct PulseCleaningModeTests {
  @Test func manualCleaningDisablesOnlyTimeout() {
    let start = ContinuousClock.now
    #expect(CleaningDuration.manual.deadline(from: start) == nil)
    #expect(CleaningDuration.manual.help.contains("Esc"))
    #expect(!CleaningDuration.manual.help.contains("0 seconds"))
    for duration in CleaningDuration.allCases where duration != .manual {
      #expect(duration.deadline(from: start) == start + .seconds(duration.rawValue))
      #expect(duration.help.contains("Hold") && duration.help.contains("Esc"))
    }
  }
}
