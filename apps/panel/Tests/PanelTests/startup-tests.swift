import DisplayKit
import Foundation
import Testing

@testable import Panel

@Test func restoreMaintainsTheSameBacklightAcrossThresholdChanges() {
  var levels = SavedLevels()
  #expect(levels.position(for: BrightnessScale()) == nil)
  levels.hardware = 0.3
  levels.software = 1
  #expect(levels.position(for: BrightnessScale()) == 0.65)
  levels.hardware = 0
  levels.software = 0.4
  #expect(levels.position(for: BrightnessScale()) == 0.2)
  #expect(levels.position(for: BrightnessScale(percent: 25)) == 0.1)
}

@Test func settingsRoundTripWithMonitorIsolation() throws {
  let suite = "app.vezham.panel.\(UUID().uuidString)"
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  let first = BrightnessPreference(
    identity: ScreenIdentity(id: 1, name: "D", serial: 12), vendor: 1, model: 2, defaults: defaults)
  let second = BrightnessPreference(
    identity: ScreenIdentity(id: 2, name: "D", serial: 13), vendor: 1, model: 2, defaults: defaults)
  var profile = DisplayProfile()
  profile.preferSoftware = true
  profile.name = "Studio"
  first.store("profile").write(profile)
  #expect(first.store("profile").read(or: DisplayProfile()) == profile)
  #expect(second.store("profile").read(or: DisplayProfile()) == DisplayProfile())
  let config = Preferences<PanelOptions>(defaults: defaults, key: "panel.options")
  #expect(config.read(or: PanelOptions()).startup == .read)
  var options = PanelOptions()
  options.startup = .restore
  config.write(options)
  #expect(config.read(or: PanelOptions()) == options)
}
