import DisplayKit
import Testing

@testable import Panel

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
