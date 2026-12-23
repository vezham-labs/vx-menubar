import AppKit
import Testing

@testable import Panel

@Suite @MainActor struct NetworkSpeedDisplayTests {
  @Test func ratesKeepTheSameMenuBarWidth() {
    let sample = NetworkSpeedDisplay.title(for: NetworkSpeed(download: 1_200_000, upload: 325_000))
    #expect(sample.string == "↓\t1.2 MB/s\n↑\t325 KB/s")
    let waiting = NetworkSpeedDisplay.title(for: nil)
    #expect(waiting.string == "↓\t—\n↑\t—")
    let idle = NetworkSpeedDisplay.title(for: NetworkSpeed(download: 0, upload: 0))
    let high = NetworkSpeedDisplay.title(for: NetworkSpeed(download: 999_000_000, upload: 999_000))
    for title in [waiting, idle, high] {
      #expect(abs(title.size().width - sample.size().width) < 1)
      #expect(title.size().height <= 22)
    }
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
