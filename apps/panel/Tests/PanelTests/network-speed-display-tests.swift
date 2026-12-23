import AppKit
import Testing

@testable import Panel

@Suite @MainActor struct NetworkSpeedDisplayTests {
  @Test func ratesKeepTheSameMenuBarWidth() {
    func rates(_ speed: NetworkSpeed?) -> NSAttributedString {
      NetworkSpeedDisplay.readings(nil, metrics: [], speed: speed, withSpeed: true)
    }
    let sample = rates(NetworkSpeed(download: 1_200_000, upload: 325_000))
    #expect(sample.string == "\t1.2 MB/s\n\t325 KB/s")
    let waiting = rates(nil)
    #expect(waiting.string == "\t—\n\t—")
    let idle = rates(NetworkSpeed(download: 0, upload: 0))
    let high = rates(NetworkSpeed(download: 999_000_000, upload: 999_000))
    for title in [waiting, idle, high] {
      #expect(abs(title.size().width - sample.size().width) < 1)
      #expect(title.size().height <= 22)
    }
  }

  @Test func voiceOverNamesDirectionsAndKeepsOptionalMetrics() {
    let speed = NetworkSpeed(download: 1_200_000, upload: 325_000)
    #expect(
      NetworkSpeedDisplay.spokenReadings(
        .init(cpu: 23), metrics: [.processor], speed: speed, withSpeed: true)
        == "Download 1.2 MB/s, Upload 325 KB/s, CPU 23%")
    #expect(
      NetworkSpeedDisplay.spokenReadings(nil, metrics: [], speed: nil, withSpeed: true)
        == "Download unavailable, Upload unavailable")
    #expect(
      NetworkSpeedDisplay.spokenReadings(
        .init(memory: 56), metrics: [.memory], speed: speed, withSpeed: false) == "RAM 56%")
  }

  @Test func speedPreferenceIsIndependentOfDisplayPreferences() throws {
    let suite = "app.vezham.panel.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let model = PanelModel(defaults: defaults)
    #expect(model.showNetworkSpeed)
    model.options.showSystemAudio = false
    let options = defaults.data(forKey: "panel.options")
    model.showNetworkSpeed = false
    #expect(defaults.data(forKey: "panel.options") == options)
    #expect(!PanelModel(defaults: defaults).showNetworkSpeed)
  }
}
