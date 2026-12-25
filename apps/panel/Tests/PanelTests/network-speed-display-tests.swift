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

  @Test func speedAndEveryLinkBadgeFitWithoutChangingTheOuterInsets() throws {
    for rate in [0.0, 999, 999_000, 9_990_000, 999_000_000, 999_000_000_000] {
      let speed = NetworkSpeed(download: rate, upload: 0)
      let title = NetworkSpeedDisplay.readings(
        nil, metrics: [], speed: speed, withSpeed: true, trailingIcon: true)
      let font = try #require(title.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
      let width = (speed.downloadText as NSString).size(withAttributes: [.font: font]).width
      #expect(width <= 46)
      #expect(abs(title.size().width - 50) < 0.1)
      for mode: LinkMenuState.Mode in [.connected, .controlling, .receiving] {
        for lock: KeyboardLock? in [nil, .local, .remote, .both] {
          let state = LinkMenuState(mode: mode, lock: lock)
          let length = NetworkSpeedDisplay.length(readings: title.size().width, icon: state.width)
          let base: CGFloat = mode == .receiving ? 102 : 82
          #expect(length == (lock == nil ? base : base + 14))
        }
      }
    }
    #expect(NetworkSpeed(download: 9_999_999, upload: 0).downloadText == "10 MB/s")
    #expect(NetworkSpeedDisplay.length(readings: 46, icon: nil) == 58)
    #expect(NetworkSpeedDisplay.length(readings: 0, icon: 18) == NSStatusItem.variableLength)
  }

  @Test func trailingIconAddsFourPointsWithoutChangingColumns() throws {
    for metrics: [PulseMetric] in [
      [], [.processor], [.processor, .memory], [.processor, .memory, .gpu],
    ] {
      for withSpeed in [false, true] where withSpeed || !metrics.isEmpty {
        for speed in [nil, NetworkSpeed(download: 999_000_000, upload: 0)] {
          func title(_ icon: Bool) -> NSAttributedString {
            NetworkSpeedDisplay.readings(
              .init(cpu: 99, memory: 91, gpu: 100), metrics: metrics, speed: speed,
              withSpeed: withSpeed, trailingIcon: icon)
          }
          let plain = title(false)
          let padded = title(true)
          #expect(abs(padded.size().width - plain.size().width - 4) < 0.1)
          #expect(padded.size().height == plain.size().height)
          let before = try #require(
            plain.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
          let after = try #require(
            padded.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
          #expect(Array(after.tabStops.dropLast()) == before.tabStops)
        }
      }
    }
    #expect(
      NetworkSpeedDisplay.readings(
        nil, metrics: [], speed: nil, withSpeed: false, trailingIcon: true
      ).length == 0)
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
