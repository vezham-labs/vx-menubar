import DisplayKit
import Testing

@testable import Panel

@Test func optionalSnappingHasNarrowQuarterTargets() {
  var options = SliderOptions()
  #expect(options.drag(0.24) == 0.24)
  options.snap = true
  #expect(options.drag(0.24) == 0.25)
  #expect(options.drag(0.52) == 0.50)
  #expect(options.drag(0.74) == 0.75)
  #expect(options.drag(0.70) == 0.70)
  #expect(options.drag(0.99) == 1)
}

@Test func separateIndicatorFollowsConfiguredCrossover() {
  let scale = BrightnessScale(percent: 75)
  let software = IndicatorReading(value: 0.375, scale: scale)
  let boundary = IndicatorReading(value: 0.75, scale: scale)
  let hardware = IndicatorReading(value: 0.875, scale: scale)
  #expect(software.phase == "Dimming" && software.amount == 0.5)
  #expect(boundary.phase == "Backlight" && boundary.amount == 0)
  #expect(hardware.phase == "Backlight" && hardware.amount == 0.5)
  #expect(IndicatorReading(value: 0.3, scale: nil).amount == 0.3)
  #expect(IndicatorReading(value: 0.3, scale: BrightnessScale(percent: 0)).phase == nil)
}

@Test func iconVisibilityKeepsLinkAndDeferredDiscoveryReachable() {
  func shown(
    _ option: MenuIcon, linked: Bool = false, waiting: Bool = false,
    external: Bool = false, sliders: Bool = false
  ) -> Bool {
    option.visible(linked: linked, waiting: waiting, external: external, sliders: sliders)
  }
  #expect(shown(.always))
  #expect(!shown(.external, sliders: true))
  #expect(shown(.external, external: true))
  #expect(shown(.external, waiting: true))
  #expect(!shown(.sliders, external: true))
  #expect(shown(.sliders, sliders: true))
  #expect(shown(.sliders, waiting: true))
  #expect(!shown(.hidden, external: true, sliders: true))
  for mode in MenuIcon.allCases { #expect(shown(mode, linked: true)) }
}
