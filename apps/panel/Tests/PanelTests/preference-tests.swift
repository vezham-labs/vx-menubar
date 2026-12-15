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
