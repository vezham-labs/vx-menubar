import Foundation
import Testing

@testable import Panel

struct PulseSensorTests {
  @Test func batteryRetainsChargeDirectionAndConvertsMilliscaleUnits() {
    var sample = PulseSensors()
    sample.updateBattery(
      millivolts: 10903, milliamps: NSNumber(value: UInt64.max - 809), milliwatts: 8935)
    #expect(sample.batteryVolts == 10.903)
    #expect(sample.batteryAmps == -0.810)
    #expect(sample.systemWatts == 8.935)
    sample.updateBattery(millivolts: nil, milliamps: 1200, milliwatts: nil)
    #expect(sample.batteryVolts == nil && sample.batteryAmps == 1.2 && sample.systemWatts == nil)
  }

  @Test func frequencyTablesRequireOrderedCompleteStates() {
    let table = Data([
      0x00, 0x46, 0xc3, 0x23, 0x03, 0x03, 0, 0, 0x00, 0x8b, 0xef, 0x39, 0x03, 0x03, 0, 0,
    ])
    #expect(PulseEnergyReport.frequencies(table) == [0.6, 0.972])
    #expect(PulseEnergyReport.frequencies(table.dropLast()).isEmpty)
    #expect(PulseEnergyReport.frequencies(table + table).isEmpty)
    #expect(PulseEnergyReport.frequencies(Data(count: 8)).isEmpty)
  }

  @Test func convertsOnlyKnownEnergyUnits() {
    #expect(PulseEnergyReport.joules(800_000_000, unit: "nJ") == 0.8)
    #expect(PulseEnergyReport.joules(800_000, unit: "uJ") == 0.8)
    #expect(PulseEnergyReport.joules(800, unit: "mJ") == 0.8)
    #expect(PulseEnergyReport.joules(-1, unit: "mJ") == nil)
    #expect(PulseEnergyReport.joules(100, unit: "unknown") == nil)
  }

  @Test func averagesActiveClocksAndConvertsEnergyUsingElapsedTime() {
    let first = PulseCounters(
      efficiency: [1: 100, 2: 100], performance: [2: 20, 3: 80], gpuJoules: 120)
    let last = PulseCounters(
      time: first.time + .milliseconds(1500), efficiency: [1: 110, 2: 130],
      performance: [2: 20, 3: 100], gpuJoules: 123)
    var sample = PulseSensors()
    last.apply(since: first, to: &sample)
    #expect(sample.efficiencyGHz == 1.75)
    #expect(sample.performanceGHz == 3)
    #expect(sample.gpuWatts == 2)
  }

  @Test func ignoresIdleClocksResetsAndLongGaps() {
    let first = PulseCounters(efficiency: [1: 10], performance: [3: 50], gpuJoules: 5)
    var sample = PulseSensors()
    let reset = PulseCounters(
      time: first.time + .seconds(2), efficiency: [1: 10], performance: [3: 0], gpuJoules: 2)
    reset.apply(since: first, to: &sample)
    #expect(sample.efficiencyGHz == nil && sample.performanceGHz == nil && sample.gpuWatts == nil)
    let late = PulseCounters(
      time: first.time + .seconds(25), efficiency: [1: 15], performance: [3: 60], gpuJoules: 7)
    late.apply(since: first, to: &sample)
    #expect(sample.efficiencyGHz == nil && sample.performanceGHz == nil && sample.gpuWatts == nil)
  }
}
