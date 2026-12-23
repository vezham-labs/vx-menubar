import AppKit
import IOKit.ps
import Testing

@testable import Panel

@MainActor
struct PulseMenuLayoutTests {
  @Test func columnsAlignFourReadingsAndPreserveNetworkRows() throws {
    let name = "test.pulse.layout." + UUID().uuidString
    let store = try #require(UserDefaults(suiteName: name))
    defer { store.removePersistentDomain(forName: name) }
    let preferences = Preferences<PulseLayout>(defaults: store, key: "pulse.layout")
    #expect(preferences.read(or: .stacked) == .stacked)
    preferences.write(.columns)
    #expect(preferences.read(or: .stacked) == .columns)
    let readings: [PulseMetric] = [.processor, .batteryTime, .memory, .usedDisk]
    let sample = PulseMenuSample(
      cpu: 53, memory: 70, usedDisk: 236_000_000_000, batteryTime: "Full in 0:45")
    let values = "\tCPU 53%\tFull in 0:45\tRAM 70%\tUsed 236 GB"
    for rates in [false, true] {
      func title(_ data: PulseMenuSample?) -> NSAttributedString {
        NetworkSpeedDisplay.readings(
          data, metrics: readings, speed: .init(download: 1, upload: 2), withSpeed: rates,
          trailingIcon: true, colors: .init(useInMenuBar: true), layout: .columns)
      }
      let live = title(sample)
      #expect(live.string == (rates ? "\t1 B/s" + values + "\t\n\t2 B/s" : values + "\t"))
      #expect(live.size().height <= 22)
      #expect(abs(live.size().width - title(nil).size().width) < 1)
      if rates {
        #expect(
          live.attribute(.foregroundColor, at: 1, effectiveRange: nil) as? NSColor == .systemGreen)
        #expect(
          live.attribute(.foregroundColor, at: live.length - 1, effectiveRange: nil) as? NSColor
            == .systemRed)
      }
    }
  }

  @Test func usedDiskRejectsStaleValues() {
    #expect(PulseMenuSampler.usedSpace(total: 245, free: 9) == 236)
    #expect(PulseMenuSampler.usedSpace(total: 245, free: 250) == nil)
    #expect(PulseMenuSampler.usedSpace(total: -1, free: 0) == nil)
    #expect(PulseMenuSampler.usedSpace(total: 245, free: nil) == nil)
  }

  @Test func timeEstimateFollowsBatteryState() {
    var keys: [String: Any] = [
      kIOPSIsChargingKey: true, kIOPSPowerSourceStateKey: kIOPSACPowerValue,
      kIOPSTimeToFullChargeKey: 24, kIOPSTimeToEmptyKey: 195,
    ]
    #expect(PulseMenuSampler.batteryTime(in: keys) == "Full in 0:24")
    keys[kIOPSIsChargingKey] = false
    #expect(PulseMenuSampler.batteryTime(in: keys) == nil)
    keys[kIOPSPowerSourceStateKey] = kIOPSBatteryPowerValue
    #expect(PulseMenuSampler.batteryTime(in: keys) == "3:15 left")
    keys[kIOPSTimeToEmptyKey] = -1
    #expect(PulseMenuSampler.batteryTime(in: keys) == nil)
    let sampler = PulseMenuSampler(metrics: [.batteryTime, .usedDisk])
    #expect(sampler.due(.batteryTime, at: 8) && !sampler.due(.usedDisk, at: 8))
  }
}
