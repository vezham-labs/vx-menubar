import DisplayKit
import Foundation
import Testing

@testable import Panel

@Test func dimmingThresholdFollowsMonitorAcrossPorts() throws {
  let suite = "app.vezham.panel.tests.\(UUID().uuidString)"
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }

  func monitor(_ id: UInt32, serial: UInt32, port: String) -> BrightnessPreference {
    let identity = ScreenIdentity(id: id, name: "Dell", serial: serial, location: port)
    return BrightnessPreference(identity: identity, vendor: 10, model: 20, defaults: defaults)
  }

  let first = monitor(1, serial: 101, port: "A")
  #expect(first.scale.percent == 50)
  first.scale = BrightnessScale(percent: 35)
  #expect(monitor(2, serial: 101, port: "B").scale.percent == 35)
  #expect(monitor(1, serial: 102, port: "A").scale.percent == 50)

  let anonymous = monitor(3, serial: 0, port: "C")
  anonymous.scale = BrightnessScale(percent: 0)
  #expect(monitor(4, serial: 0, port: "C").scale.percent == 0)
  #expect(monitor(5, serial: 0, port: "D").scale.percent == 50)
  #expect(first.scale.percent == 35)
}

@Test func identicalFactorySerialsKeepSeparateProfilesAfterUnplugging() throws {
  let suite = "app.vezham.panel.tests.\(UUID().uuidString)"
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  func monitor(_ id: UInt32, _ port: String, duplicate: Bool) -> BrightnessPreference {
    BrightnessPreference(
      identity: ScreenIdentity(id: id, name: "Dell", serial: 42, location: port),
      vendor: 10, model: 20, defaults: defaults, duplicateSerial: duplicate)
  }
  let first = monitor(1, "A", duplicate: true)
  let second = monitor(2, "B", duplicate: true)
  first.scale = BrightnessScale(percent: 75)
  second.scale = BrightnessScale(percent: 25)
  #expect(monitor(3, "A", duplicate: false).scale.percent == 75)
  #expect(monitor(4, "B", duplicate: false).scale.percent == 25)
}
