import DisplayKit
import Testing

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
