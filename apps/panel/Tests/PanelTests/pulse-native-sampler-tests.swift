import Foundation
import IOKit.ps
import Testing

@testable import Panel

struct PulseNativeSamplerTests {
  private typealias Counters = PulseNativeCounters

  private let first = Counters(
    time: .now,
    cores: [.init(busy: 50, idle: 70), .init(busy: 30, idle: 10)],
    drives: [1: .init(read: 1000, written: 2000), 2: .init(read: 500, written: 100)])

  @Test func cpuUsesRecentActivityWeightedByTicks() throws {
    let next = Counters(
      time: first.time + .seconds(1),
      cores: [.init(busy: 60, idle: 100), .init(busy: 50, idle: 10)], drives: [:])
    let load = try #require(next.cpuUsage(since: first))
    #expect(load.usage == 50)
    #expect(load.perCore == [25, 100])
    #expect(first.cpuUsage(since: nil) == nil)
    #expect(first.diskIO(since: nil) == nil)
  }

  @Test func rollingCPUFollowsBurstsAndRecoveryWithoutJumpingTwoBands() {
    let start = ContinuousClock.now
    var sampler = PulseNativeSampler()
    var busy: UInt64 = 0
    var idle: UInt64 = 0
    var step = 0
    func advance(_ load: UInt64) -> PulseSnapshot.CPU {
      busy += load
      idle += 100 - load
      step += 1
      let counters = Counters(
        time: start + .milliseconds(step * 300),
        cores: [.init(busy: busy, idle: idle)], drives: [:])
      return sampler.sampleCPU(counters)
    }
    #expect(advance(20).usage == nil)
    for _ in 1...8 { _ = advance(20) }
    for expected in [20, 59, 59, 72, 85, 98] {
      let cpu = advance(98)
      #expect(cpu.displayedUsage == expected)
      #expect(cpu.perCore == [Double(expected)])
    }
    for _ in 1...2 { _ = advance(98) }
    for expected in [98, 78, 69, 59, 49, 40, 20, 20] {
      let cpu = advance(20)
      #expect(cpu.displayedUsage == expected)
    }

    // A single dashboard interval at peak load must register and then clear.
    for _ in 1...4 { _ = advance(98) }
    for expected in [72, 72, 59, 59, 49, 40, 20] {
      let cpu = advance(20)
      #expect(cpu.displayedUsage == expected)
    }
  }

  @Test func singleIntervalNoiseDoesNotChangeTheScoreButSustainedActivityDoes() throws {
    var window = PulseCPUWindow()
    let start = ContinuousClock.now
    var tick = 0
    var busy: UInt64 = 0
    func advance(_ load: UInt64) -> (usage: Double, perCore: [Double])? {
      tick += 1
      busy += load
      let total = UInt64(tick) * 100
      return window.append(
        Counters(
          time: start + .milliseconds(tick * 300),
          cores: [.init(busy: busy, idle: total - busy)], drives: [:]))
    }

    for _ in 1...9 { _ = advance(49) }
    // One overlapping measurement reaches 50.75%, then drops back to 49%.
    for load: UInt64 in [56, 42, 49, 49, 49, 55] {
      let sample = try #require(advance(load))
      #expect(sample.usage == 49)
      #expect(sample.perCore == [49])
      #expect(PulseHealth(.sample(cpu: sample.usage))?.score == 100)
    }
    let sustained = try #require(advance(55))
    #expect(sustained.usage == 50.5)
    #expect(sustained.perCore == [50.5])
    #expect(PulseHealth(.sample(cpu: sustained.usage))?.score == 90)
  }

  @Test func rollingWindowWeightsRealTicksAndDropsStaleOrResetCores() {
    let start = ContinuousClock.now
    var window = PulseCPUWindow()
    func sample(_ ms: Int, _ busy: UInt64, _ idle: UInt64, extraCore: Bool = false) -> Double? {
      var cores = [Counters.Core(busy: busy, idle: idle)]
      if extraCore { cores.append(.init(busy: 0, idle: 0)) }
      return window.append(Counters(time: start + .milliseconds(ms), cores: cores, drives: [:]))?
        .usage
    }
    #expect(sample(0, 0, 0) == nil)
    #expect(sample(300, 0, 100) == 0)
    #expect(sample(1200, 300, 100) == 75)
    #expect(sample(1809, 300, 300) == 50)
    #expect(sample(2100, 300, 400) == 50)
    #expect(sample(2400, 250, 500) == nil)
    #expect(sample(2700, 270, 580) == 20)
    #expect(sample(3000, 300, 650, extraCore: true) == nil)
    #expect(sample(3300, 320, 730) == nil)
    #expect(sample(10_000, 500, 900) == nil)
    #expect(sample(10_300, 560, 940) == 60)
  }

  @Test func diskRatesIgnoreHotPlugAndUseActualElapsedSeconds() throws {
    let next = Counters(
      time: first.time + .seconds(2), cores: [],
      drives: [
        1: .init(read: 2_501_000, written: 5_002_000),
        3: .init(read: 7_000_000_000, written: 3_000_000_000),
      ])
    let io = try #require(next.diskIO(since: first))
    #expect(io.readRate == 1.25)
    #expect(io.writeRate == 2.5)
    #expect(next.cpuUsage(since: first) == nil)
  }

  @Test func resetsAndLongGapsRequireFreshBaselines() {
    let reset = Counters(
      time: first.time + .seconds(1),
      cores: [.init(busy: 20, idle: 80), .init(busy: 35, idle: 20)],
      drives: [2: .init(read: 0, written: 999)])
    #expect(reset.cpuUsage(since: first) == nil)
    #expect(reset.diskIO(since: first) == nil)
    let stale = Counters(
      time: first.time + .seconds(10),
      cores: [.init(busy: 60, idle: 80), .init(busy: 55, idle: 12)],
      drives: first.drives)
    #expect(stale.cpuUsage(since: first) == nil)
    #expect(stale.diskIO(since: first) == nil)
  }

  @Test func batterySeparatesCurrentChargeFromEstimatedMaximumCapacity() throws {
    let battery = try #require(
      PulseNativeBattery(
        keys: [
          kIOPSCurrentCapacityKey: 75.0, kIOPSMaxCapacityKey: 100.0,
          kIOPSIsChargingKey: true, kIOPSTimeToFullChargeKey: 78,
        ],
        data: ["DesignCapacity": 4382.0, "NominalChargeCapacity": 3071.0],
        cycles: 1619, centidegrees: 3175))
    #expect(battery.info.percent == 75)
    #expect(battery.info.capacity == 70)
    #expect(battery.info.cycleCount == 1619)
    #expect(battery.info.timeEstimate == "1:18 to full")
    #expect(battery.temperature == 31.75)
  }

  @Test func invalidBatteryReadingsStayUnavailable() throws {
    let battery = try #require(
      PulseNativeBattery(
        keys: [
          kIOPSCurrentCapacityKey: 40.0, kIOPSMaxCapacityKey: 80.0,
          kIOPSPowerSourceStateKey: kIOPSBatteryPowerValue, kIOPSTimeToEmptyKey: 65535,
        ],
        data: ["DesignCapacity": 0.0, "NominalChargeCapacity": 3400.0],
        cycles: -1, centidegrees: 65535))
    #expect(battery.info.percent == 50)
    #expect(battery.info.status == "discharging")
    #expect(battery.info.capacity == nil)
    #expect(battery.info.cycleCount == nil)
    #expect(battery.info.timeEstimate == nil)
    #expect(battery.temperature == nil)
    #expect(PulseNativeBattery(keys: [:], data: nil, cycles: nil, centidegrees: nil) == nil)
  }
}
