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
