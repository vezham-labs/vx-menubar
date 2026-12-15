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

@Test func mutedMonitorNeverRestoresAudibleVolumeWithoutMute() {
  var saved = SavedLevels()
  saved.muted = true
  saved.audibleVolume = 0.9
  #expect(saved.audioRestore(hasVolume: true, hasMute: false).isEmpty)
  #expect(saved.audioRestore(hasVolume: false, hasMute: true).map(\.0) == [.mute])
  #expect(saved.audioRestore(hasVolume: true, hasMute: true).map(\.1) == [0.9, 1.0])
  saved.muted = false
  #expect(saved.audioRestore(hasVolume: false, hasMute: true).isEmpty)
  saved.muted = nil
  #expect(saved.audioRestore(hasVolume: true, hasMute: false).map(\.0) == [.volume])
}
