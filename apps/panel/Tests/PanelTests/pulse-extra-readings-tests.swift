import Darwin
import Foundation
import Testing

@testable import Panel

struct PulseExtraReadingsTests {
  @Test func estimateUsesRemainingRangeAndRespectsTheTarget() {
    func estimate(_ charge: Int, _ state: String = "charging", _ time: String = "0:44") -> String? {
      let line =
        #"{"cpu":{"usage":1},"batteries":[{"percent":\#(charge),"status":"\#(state)","time_left":"\#(time)"}]}"#
      return PulseSnapshot.decode(line)?.batteries?.first?.estimate(to: 95)
    }
    #expect(estimate(88) == "95% in 0:26")
    #expect(estimate(94, "charging", "0:01") == "95% in 0:01")
    #expect(estimate(94, "charging", "0:00") == nil)
    #expect(estimate(95) == nil)
    #expect(estimate(100) == nil)
    #expect(estimate(-1) == nil)
    #expect(estimate(75, "discharging") == nil)
    #expect(estimate(70, "charging", "1:89") == nil)
    #expect(estimate(85, "charging", "999999999999999:00") == nil)
  }

  @Test func onlyActiveChargingPoliciesAffectTheTarget() throws {
    func record(_ values: [[String: Any]]) throws -> Data {
      try PropertyListSerialization.data(
        fromPropertyList: ["$objects": values], format: .binary, options: 0)
    }
    let valid = try record([
      ["terminated": true, "soclimit": 80], ["terminated": false, "soclimit": 90],
    ])
    #expect(PulseChargeLimit.limit(in: valid) == 90)
    let invalid = try record([
      ["terminated": false, "soclimit": 1], ["soclimit": 95], ["terminated": true, "soclimit": 95],
    ])
    #expect(PulseChargeLimit.limit(in: invalid) == nil)
    #expect(PulseChargeLimit.limit(in: Data([1, 2])) == nil)
    let line =
      #"{"cpu":{"usage":2},"batteries":[{"percent":80,"status":"charging","time_left":"1:00"}]}"#
    let battery = try #require(PulseSnapshot.decode(line)?.batteries?.first)
    #expect(battery.estimate(to: 90) == "90% in 0:30")
    #expect(battery.estimate(to: 80) == nil)
    #expect(battery.estimate(to: nil) == nil)
  }

  @Test func statusNamesDistinguishPowerSourceFromCharging() {
    func label(_ state: String) -> String? {
      PulseSnapshot.decode(#"{"cpu":{"usage":1},"batteries":[{"status":"\#(state)"}]}"#)?
        .batteries?.first?.stateLabel
    }
    #expect(label("AC") == "on power adapter")
    #expect(label("charging") == "charging")
    #expect(label("discharging") == "on battery")
    #expect(label("") == nil)
  }

  @Test func memoryBreakdownUsesPhysicalPageCounters() {
    var pages = vm_statistics64()
    pages.internal_page_count = 800
    pages.purgeable_count = 200
    pages.wire_count = 77
    pages.compressor_page_count = 120
    let sample = PulseMemoryUsage(pages: pages, pageSize: 16384)
    #expect(sample.app == 600 * 16384)
    #expect(sample.wired == 77 * 16384)
    #expect(sample.compressed == 120 * 16384)
    pages.internal_page_count = 100
    #expect(PulseMemoryUsage(pages: pages, pageSize: 4096).app == 0)
  }

  @Test func storageUsesDecimalUnitsAndRejectsBrokenCounters() {
    let disk = PulseSnapshot.Disk(mount: "/", total: 245_000_000_000, used: 236_000_000_000)
    #expect(disk.usageLabel == "236 GB used · 96%")
    #expect(PulseSnapshot.Disk(mount: "/", total: 0, used: 0).usageLabel == nil)
    #expect(PulseSnapshot.Disk(mount: "/", total: 8, used: 10).usageLabel == nil)
  }

  @Test func gpuClocksSkipOffAndRequireRecognizedResidencies() {
    let bytes = [UInt32(0), 400, 396_000_000, 700, 528_000_000, 750].withUnsafeBytes { Data($0) }
    let clocks = PulseEnergyReport.graphicsFrequencies(bytes)
    #expect(clocks == [0.396, 0.528])
    #expect(PulseEnergyReport.graphicsFrequencies(Data(bytes.dropFirst(8))).isEmpty)
    func residency(_ states: [Int64]) -> [Double: Double] {
      PulseEnergyReport.graphicsResidency(clocks: clocks, states: states)
    }
    #expect(residency([12, 12, 1]).isEmpty)
    #expect(residency([12]).isEmpty)
    #expect(residency([-1, 7]).isEmpty)
    let first = PulseCounters(graphics: residency([3, 2, 0]))
    let next = PulseCounters(time: first.time + .seconds(2), graphics: residency([4, 5, 0]))
    var sample = PulseSensors()
    next.apply(since: first, to: &sample)
    #expect(abs((sample.gpuGHz ?? 0) - 0.495) < 0.0001)
    sample = PulseSensors()
    PulseCounters(time: first.time + .seconds(2), graphics: first.graphics).apply(
      since: first, to: &sample)
    #expect(sample.gpuGHz == nil)
  }
}
