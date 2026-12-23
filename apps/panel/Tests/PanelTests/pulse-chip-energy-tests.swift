import Foundation
import Testing

@testable import Panel

struct PulseChipEnergyTests {
  @Test func computesIndependentAveragePowerIncludingMeasuredIdle() {
    let first = PulseCounters(gpuJoules: 20, aneJoules: 10, dramJoules: 40)
    let next = PulseCounters(
      time: first.time + .milliseconds(1500), gpuJoules: 23, aneJoules: 10, dramJoules: 40.75)
    var sample = PulseSensors()
    next.apply(since: first, to: &sample)
    #expect(sample.gpuWatts == 2)
    #expect(sample.aneWatts == 0)
    #expect(sample.dramWatts == 0.5)
  }

  @Test func doesNotInferEnergyWhenAChannelAppearsOrResets() {
    let first = PulseCounters(aneJoules: 5)
    let next = PulseCounters(time: first.time + .seconds(1), aneJoules: 1, dramJoules: 3)
    var sample = PulseSensors()
    next.apply(since: first, to: &sample)
    #expect(sample.aneWatts == nil)
    #expect(sample.dramWatts == nil)
    let last = PulseCounters(time: next.time + .seconds(2), aneJoules: 2)
    last.apply(since: next, to: &sample)
    #expect(sample.aneWatts == 0.5)
    #expect(sample.dramWatts == nil)
  }

  @Test func ignoresNonfiniteReadingsAndStaleOrSimultaneousSamples() {
    let first = PulseCounters(aneJoules: 5, dramJoules: 10)
    var sample = PulseSensors()
    let invalid = PulseCounters(
      time: first.time + .seconds(1), aneJoules: .infinity, dramJoules: .nan)
    invalid.apply(since: first, to: &sample)
    #expect(sample.aneWatts == nil && sample.dramWatts == nil)
    for duration in [Duration.zero, .seconds(7)] {
      let after = PulseCounters(time: first.time + duration, aneJoules: 7, dramJoules: 12)
      after.apply(since: first, to: &sample)
      #expect(sample.aneWatts == nil && sample.dramWatts == nil)
    }
  }

  @Test func recognizesReportedMicrojouleSymbolsAndRejectsOtherUnits() {
    for unit in ["uJ", "µJ", "μJ"] {
      #expect(PulseEnergyReport.joules(750_000, unit: unit) == 0.75)
    }
    #expect(PulseEnergyReport.joules(750, unit: "mW") == nil)
  }
}
