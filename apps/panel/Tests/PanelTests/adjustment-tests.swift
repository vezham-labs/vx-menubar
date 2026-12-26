import DisplayKit
import Testing

@testable import Panel

@Test func heldMediaKeysRepeatLevelsButToggleMuteOnlyOnce() throws {
  for code in [0, 1, 2, 3, 7] {
    let press = try #require(LinkMediaKey(data: (code << 16) | 0xA00))
    let held = try #require(LinkMediaKey(data: (code << 16) | 0xA01))
    let release = try #require(LinkMediaKey(data: (code << 16) | 0xB00))
    #expect(press.shouldAdjust)
    #expect(held.shouldAdjust == (code != 7))
    #expect(!release.shouldAdjust)
  }
}

@Test(arguments: BrightnessScale.percentages)
func separateBrightnessKeysUseOneScalePerRange(percent: Int) {
  let scale = BrightnessScale(percent: percent)
  let boundary = scale.threshold
  for count in [16, 64] {
    let step = 1 / Double(count)
    var value = 0.0
    for stop in [boundary, 1, boundary, 0] {
      let delta = value < stop ? step : -step
      for _ in 0..<count {
        value = Control.brightness.keyboardValue(from: value, step: delta, scale: scale)
      }
      #expect(value == stop)
    }
  }
}

@Test func brightnessKeysStopAtCrossoverOnlyForSeparateScales() {
  let scale = BrightnessScale(percent: 75)
  let step = 1.0 / 16
  #expect(Control.brightness.keyboardValue(from: 0.749, step: step, scale: scale) == 0.75)
  #expect(Control.brightness.keyboardValue(from: 0.751, step: -step, scale: scale) == 0.75)
  #expect(Control.brightness.keyboardValue(from: 0.75, step: step, scale: nil) == 0.75 + step)
  #expect(Control.contrast.keyboardValue(from: 0.75, step: step, scale: scale) == 0.75 + step)
}

@Test func brightnessRampCrossesBoundaryAndReverses() {
  var value = 0.98
  for target in [0.12, 0.88] {
    var steps = [Double]()
    for _ in 0..<20 where value != target {
      let next = BrightnessRamp.next(from: value, to: target, boundary: 0.5, smooth: true)
      #expect(abs(next - target) < abs(value - target))
      steps.append(next)
      value = next
    }
    #expect(steps.contains(0.5))
    #expect(steps.last == target)
  }
  #expect(BrightnessRamp.next(from: 0.7, to: 0, boundary: 0.5, smooth: false) == 0)
  #expect(BrightnessRamp.next(from: 0.51, to: 0.5, boundary: 0.5, smooth: true) == 0.5)
}

@Test func volumeOnlyMonitorRestoresAudibleVolume() {
  var sound = MonitorSound(volume: 0.43, muted: nil)
  let initial = sound
  sound.adjust(.mute, to: 1, nativeMute: false)
  #expect(sound.volume == 0 && sound.muted)
  #expect(sound.writes(from: initial, nativeMute: false).map(\.0) == [.volume])
  sound.adjust(.mute, to: 0, nativeMute: false)
  #expect(sound == initial)
  sound.adjust(.volume, to: 0, nativeMute: false)
  sound.adjust(.volume, to: 0.2, nativeMute: false)
  #expect(!sound.muted && sound.lastAudible == 0.2)
}

@Test func lowerVolumeBeforeReleasingMute() {
  let initial = MonitorSound(volume: 0.8, muted: true)
  var next = initial
  next.adjust(.volume, to: 0.2, nativeMute: true)
  let actions = next.writes(from: initial, nativeMute: true)
  #expect(actions.map(\.0) == [.volume, .mute])
  #expect(actions.map(\.1) == [0.2, 0])
  next.adjust(.volume, to: 0, nativeMute: true)
  #expect(next.muted && next.lastAudible == 0.2)
}

@Test func headphonesAndAmbiguousDisplaysStayWithMacOS() {
  let monitors = ["Dell SE2726D", "Dell SE2726H"]
  #expect(AudioRouting.match(output: "EarPods", monitors: monitors) == nil)
  #expect(AudioRouting.match(output: "DELL SE2726D", monitors: monitors) == 0)
  #expect(AudioRouting.match(output: "Dell SE2726H", monitors: monitors) == 1)
  #expect(AudioRouting.match(output: "Dell", monitors: ["Dell", "Dell"]) == nil)
}
