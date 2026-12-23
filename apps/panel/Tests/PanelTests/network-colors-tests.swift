import SwiftUI
import Testing

@testable import Panel

@MainActor
struct NetworkColorTests {
  @Test func graphStartsGreenAndRedWithMonochromeMenu() {
    let colors = NetworkColors()
    #expect(colors.download.native == NSColor.systemGreen)
    #expect(colors.upload.native == NSColor.systemRed)
    #expect(!colors.useInMenuBar)
    let title = NetworkSpeedDisplay.readings(
      nil, metrics: [], speed: NetworkSpeed(download: 17, upload: 8), withSpeed: true)
    #expect(title.attribute(.foregroundColor, at: 1, effectiveRange: nil) == nil)
    #expect(title.attribute(.foregroundColor, at: title.length - 1, effectiveRange: nil) == nil)
  }

  @Test func separatePicksPersistWithoutChangingSpeedVisibilityOrOtherPreferences() throws {
    let suite = "app.vezham.panel.colors.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let model = PanelModel(defaults: defaults)
    model.showNetworkSpeed = false
    model.pulseOptions.choose(.processor, at: 0)
    model.networkColors.download.color = Color(.sRGB, red: 0.25, green: 0.5, blue: 0.75)
    let download = model.networkColors.download
    #expect(download != .green && model.networkColors.upload == .red)
    model.networkColors.upload.color = Color(.sRGB, red: 0.8, green: 0.2, blue: 0.3)
    #expect(model.networkColors.download == download && model.networkColors.upload != .red)
    #expect(!model.networkColors.useInMenuBar)
    model.networkColors.useInMenuBar = true
    let restored = PanelModel(defaults: defaults)
    #expect(restored.networkColors == model.networkColors)
    #expect(restored.networkColors.download.native.alphaComponent == 1)
    #expect(abs(restored.networkColors.download.native.greenComponent - 0.5) < 0.01)
    #expect(!restored.showNetworkSpeed && restored.pulseOptions.metrics == [.processor])
    restored.networkColors.resetColors()
    #expect(restored.networkColors == NetworkColors(useInMenuBar: true))
    #expect(PanelModel(defaults: defaults).networkColors == restored.networkColors)
  }

  @Test func onlyTheTwoRatesAreColoredEvenWhenTheyMatch() {
    let speed = NetworkSpeed(download: 0, upload: 0)
    func title(_ colors: NetworkColors) -> NSAttributedString {
      NetworkSpeedDisplay.readings(
        .init(cpu: 95, memory: 27, temperature: 56),
        metrics: [.temperature, .processor, .memory], speed: speed, withSpeed: true,
        trailingIcon: true, colors: colors)
    }
    let plain = title(NetworkColors())
    var colors = NetworkColors(useInMenuBar: true)
    let colored = title(colors)
    #expect(colored.string == plain.string)
    #expect(colored.size() == plain.size())
    #expect(!plain.isEqual(to: colored))
    let text = colored.string as NSString
    let first = text.range(of: speed.downloadText)
    let second = text.range(of: speed.uploadText, options: .backwards)
    for i in 0..<colored.length {
      let ink = colored.attribute(.foregroundColor, at: i, effectiveRange: nil) as? NSColor
      if NSLocationInRange(i, first) {
        #expect(ink == NSColor.systemGreen)
      } else if NSLocationInRange(i, second) {
        #expect(ink == NSColor.systemRed)
      } else {
        #expect(ink == nil)
      }
    }
    colors.upload = .rgb(0.1, 0.7, 1)
    let changed = title(colors)
    #expect(!changed.isEqual(to: colored))
    #expect(
      changed.attribute(.foregroundColor, at: first.location, effectiveRange: nil) as? NSColor
        == NSColor.systemGreen)
    #expect(
      changed.attribute(.foregroundColor, at: second.location, effectiveRange: nil) as? NSColor
        == colors.upload.native)
    colors.useInMenuBar = false
    #expect(title(colors).isEqual(to: plain))
  }

  @Test func missingAndHiddenSpeedsLeaveTheOtherReadingsAlone() {
    for enabled in [false, true] {
      let title = NetworkSpeedDisplay.readings(
        nil, metrics: [.processor], speed: nil,
        withSpeed: enabled, colors: NetworkColors(useInMenuBar: true))
      for i in 0..<title.length {
        #expect(title.attribute(.foregroundColor, at: i, effectiveRange: nil) == nil)
      }
    }
  }
}
