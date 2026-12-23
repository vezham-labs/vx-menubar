import Foundation
import IOKit.ps
import Testing

@testable import Panel

struct PulseBatteryCapacityTests {
  @Test func extractsOnlyReportedHealthFromThePowerReport() {
    func parse(_ value: String) -> Int? {
      PulseBatteryCapacity.parse(
        Data(
          #"{"SPPowerDataType":[{},{"sppower_battery_health_info":{"sppower_battery_health_maximum_capacity":"\#(value)"}}]}"#
            .utf8))?.capacity
    }
    #expect(parse("69%") == 69)
    #expect(parse("100%") == 100)
    #expect(parse("101%") == nil)
    #expect(parse("0%") == nil)
    #expect(parse("69") == nil)
    #expect(PulseBatteryCapacity.parse(Data(#"{"SPPowerDataType":[{}]}"#.utf8)) == nil)
    #expect(PulseBatteryCapacity.parse(Data("invalid".utf8)) == nil)
  }

  @Test func cachedValueRefreshesOnlyOnceAndFailuresBackOff() {
    let start = ContinuousClock.now
    var cache = PulseSystemReport<Int>.Cache(interval: .seconds(3600))
    let first = cache.begin(at: start)
    let duplicate = cache.begin(at: start + .seconds(2))
    #expect(first && !duplicate)
    cache.finish(69, at: start + .seconds(3))
    let early = cache.begin(at: start + .seconds(3600))
    #expect(!early && cache.value == 69)
    let refresh = cache.begin(at: start + .seconds(3603))
    #expect(refresh && cache.value == 69)
    cache.finish(nil, at: start + .seconds(3604))
    let repeatFailure = cache.begin(at: start + .seconds(3605))
    #expect(!repeatFailure && cache.value == nil)
    let retry = cache.begin(at: start + .seconds(3904))
    #expect(retry)
  }

  @Test func systemValueTakesPrecedenceForDisplayAndScoring() throws {
    func sample(_ reported: Int?) throws -> PulseSnapshot.Battery {
      try #require(
        PulseNativeBattery(
          keys: [kIOPSCurrentCapacityKey: 95.0, kIOPSMaxCapacityKey: 100.0],
          data: ["DesignCapacity": 4382.0, "NominalChargeCapacity": 3071.0], cycles: 1619,
          centidegrees: nil, reportedCapacity: reported)
      ).info
    }
    let actual = try sample(69)
    #expect(actual.capacity == 69)
    #expect(!actual.capacityIsEstimate)
    let estimated = try sample(nil)
    #expect(estimated.capacity == 70)
    #expect(estimated.capacityIsEstimate)
  }
}
