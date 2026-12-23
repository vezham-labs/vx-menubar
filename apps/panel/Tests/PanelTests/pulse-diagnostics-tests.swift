import Foundation
import Testing

@testable import Panel

struct PulseDiagnosticsTests {
  @Test func driveRequiresExplicitStatus() throws {
    func parse(_ value: String) throws -> PulseDriveHealth? {
      PulseDriveHealth.parse(try PropertyListEncoder().encode(["SMARTStatus": value]))
    }
    #expect(try parse("Verified") == .verified)
    #expect(try parse("Failing") == .failing)
    #expect(try parse("Not Supported") == nil)
    #expect(PulseDriveHealth.parse(Data()) == nil)
  }

  @Test func onlyContinuousHighThroughputCounts() {
    var load = PulseDiskLoad()
    let high = PulseSnapshot.IO(readRate: 40, writeRate: 60)
    let start = ContinuousClock.now
    for i in [0, 1, 6, 7, 8, 9, 10] {
      load.append(high, at: start + .seconds(i))
      #expect(!load.heavy)
    }
    load.append(high, at: start + .seconds(11))
    #expect(load.heavy)
    load.append(nil, at: start + .seconds(12))
    #expect(!load.heavy)
  }

  @Test func additionalWarningsNeverChangeTheScore() {
    var sample = PulseSnapshot.sample()
    let baseline = PulseHealth(sample)
    #expect(baseline != nil)
    #expect(PulseSnapshot.advisories(drive: nil, heavy: false, uptimeMinutes: nil).isEmpty)
    sample.driveHealth = .failing
    sample.uptimeMinutes = 14 * 1440
    #expect(
      PulseSnapshot.advisories(
        drive: sample.driveHealth, heavy: true, uptimeMinutes: sample.uptimeMinutes
      ).count == 3)
    #expect(PulseHealth(sample) == baseline)
  }
}
