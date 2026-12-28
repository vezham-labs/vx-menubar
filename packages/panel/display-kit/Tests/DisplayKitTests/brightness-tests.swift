import Testing

@testable import DisplayKit

@Test func defaultBoundaryHasOneSharedEndpoint() {
  let scale = BrightnessScale()
  #expect(scale.percent == 50)
  let below = scale.levels(at: 0.49)
  let at = scale.levels(at: 0.50)
  let above = scale.levels(at: 0.51)
  #expect(below.hardware == 0 && below.software == 0.98)
  #expect(at.hardware == 0 && at.software == 1)
  #expect(abs(above.hardware - 0.02) < 1e-10 && above.software == 1)
  #expect(scale.position(hardware: 0.3, software: 1) == 0.65)
}

@Test(arguments: [0] + BrightnessScale.percentages)
func sliderIsMonotoneAndReversible(percent: Int) {
  let scale = BrightnessScale(percent: percent)
  #expect(scale.percent == percent)
  var last = scale.levels(at: -1)
  #expect(last.hardware == 0 && last.software == (percent == 0 ? 1 : 0))
  for step in 0...100 {
    let position = Double(step) / 100
    let levels = scale.levels(at: position)
    #expect(levels.hardware >= last.hardware && levels.software >= last.software)
    #expect(levels.hardware == 0 || levels.software == 1)
    let result = scale.position(hardware: levels.hardware, software: levels.software)
    #expect(abs(result - position) < 1e-10)
    last = levels
  }
  let full = scale.levels(at: 2)
  #expect(full.hardware == 1 && full.software == 1)
}

@Test func switchingThresholdsPreservesBothKindsOfOutput() {
  let original = BrightnessScale()
  for newPoint in [10, 35, 75, 90] {
    let updated = BrightnessScale(percent: newPoint)
    for position in [0.0, 0.15, 0.50, 0.65, 1.0] {
      let output = original.levels(at: position)
      let remapped = updated.position(hardware: output.hardware, software: output.software)
      let result = updated.levels(at: remapped)
      #expect(abs(result.hardware - output.hardware) < 1e-10)
      #expect(abs(result.software - output.software) < 1e-10)
    }
  }
}

@Test func hardwareOnlyUsesFullSliderAndInvalidValuesUseDefault() {
  let scale = BrightnessScale(percent: 0)
  #expect(scale.levels(at: 0).software == 1)
  #expect(scale.levels(at: 0.3).hardware == 0.3)
  #expect(scale.position(hardware: 0, software: 1) == 0)
  for invalid in [-5, 3, 41, 100] {
    #expect(BrightnessScale(percent: invalid) == BrightnessScale())
  }
}

@Test func linearBacklightMatchesMonitorControlAtHalfSteps() {
  let level = Level(current: 20, maximum: 100)
  // vx-bot/REF: MonitorControl 7cfe645, linear 0–100 hardware writes.
  let cases: [(Int, Double, UInt16)] = [
    (0, 0.145, 15), (0, 0.265, 26), (0, 0.285, 29), (0, 0.295, 29),
    (0, 0.525, 52), (0, 0.565, 57), (0, 0.575, 58), (0, 0.585, 58),
    (25, 0.26875, 3), (25, 0.29125, 5), (50, 0.5325, 7), (75, 0.75125, 1),
  ]
  for (percent, position, expected) in cases {
    let output = level.brightness(at: position, scale: BrightnessScale(percent: percent))
    #expect(output.hardware == expected)
    #expect(output.software == 1)
  }
}

@Test(arguments: [0] + BrightnessScale.percentages)
func backlightCommandsRespectCalibrationAndDimming(percent: Int) throws {
  let scale = BrightnessScale(percent: percent)
  var profile = DDCControlSettings()
  profile.minimum = 10
  profile.maximum = 265
  for inverted in [false, true] {
    profile.inverted = inverted
    for curve in [0.25, 1, 4] {
      profile.curve = curve
      let level = try #require(
        Level(current: 100, reportedMaximum: 265, control: .brightness, profile: profile))
      for raw in UInt16(10)...265 {
        let position = scale.position(hardware: level.replacing(current: raw).fraction, software: 1)
        let output = level.brightness(at: position, scale: scale)
        #expect(output.hardware == raw)
        #expect(output.software == 1)
      }
      let below = level.brightness(at: scale.threshold / 2, scale: scale)
      #expect(below.hardware == (inverted ? 265 : 10))
      #expect(below.software == (percent == 0 ? 1 : 0.5))
    }
  }
}
