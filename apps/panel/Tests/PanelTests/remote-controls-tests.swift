import DisplayKit
import Foundation
import LinkKit
import Testing

@testable import Panel

@Test func remoteDisplaysKeepIdentityWhenReorderedAndLoseItOnReplug() throws {
  var controls = RemoteControls()
  let a = NSObject()
  let b = NSObject()
  let first = RemoteControls.Source(display: a, name: "Dell", values: [.brightness: 0.65])
  let second = RemoteControls.Source(
    display: b, name: "Dell", values: [.contrast: 0.71, .volume: 0, .mute: 1])
  let original = controls.levels([first, second])
  try #require(original.count == 2)
  #expect(original[0].id != original[1].id)
  #expect(original[0].name != original[1].name)
  #expect(original[0].brightness == 0.65 && original[0].volume == nil)
  #expect(original[1].brightness == nil && original[1].muted == true)
  let reordered = controls.levels([second, first])
  #expect(reordered.map(\.id) == original.reversed().map(\.id))
  let id = original[0].id
  #expect(controls.resolve(id, control: .brightness, amount: 0.5) == .display(ObjectIdentifier(a)))
  #expect(controls.resolve(id, control: .volume, amount: 0.5) == nil)
  controls.detach(.display(ObjectIdentifier(a)))
  #expect(controls.resolve(id, control: .brightness, amount: 1) == nil)
  #expect(controls.levels([first, second]).first?.id != id)
}

@Test func remoteAudioNeverFallsThroughToAnotherDevice() throws {
  var controls = RemoteControls()
  let monitor = NSObject()
  let display = RemoteControls.Source(
    display: monitor, name: "Dell", values: [.volume: 0.25, .mute: 0])
  let output = RemoteControls.Source(output: 41, name: "Dell", volume: 0.6, muted: true)
  let endpoints = controls.levels([display, output])
  try #require(endpoints.count == 2)
  let id = endpoints[1].id
  #expect(endpoints[0].volume == 0.25 && endpoints[0].muted == false)
  #expect(endpoints[1].volume == 0.6 && endpoints[1].muted == true)
  #expect(controls.resolve(id, control: .mute, amount: 0) == .output(41, "Dell"))
  #expect(controls.resolve(id, control: .volume, amount: 0.5) == .output(41, "Dell"))
  #expect(controls.resolve(id, control: .brightness, amount: 0.5) == nil)
  #expect(controls.resolve(id, control: .mute, amount: 0.5) == nil)
  for invalid in [Double.nan, .infinity, -0.1, 1.1] {
    #expect(controls.resolve(id, control: .volume, amount: invalid) == nil)
  }
  let next = controls.levels([display, .init(output: 72, name: "EarPods", volume: 0.5, muted: nil)])
  #expect(next.first?.id == endpoints[0].id)
  #expect(next.last?.id != id)
  #expect(controls.resolve(id, control: .volume, amount: 1) == nil)
  #expect(controls.resolve("unknown", control: .mute, amount: 1) == nil)
}

@Test func remoteControlsReflectOnlyAvailableReadings() throws {
  var controls = RemoteControls()
  let display = NSObject()
  let pending = RemoteControls.Source(display: display, name: "Dell", values: [:])
  let absent = RemoteControls.Source(output: 0, name: "Absent", volume: 1, muted: false)
  #expect(controls.levels([pending, absent]).isEmpty)
  let values = controls.levels([
    .init(display: display, name: "Dell", values: [.brightness: 0, .contrast: .nan]),
    .init(output: 3, name: "Speaker", volume: nil, muted: false),
  ])
  try #require(values.count == 2)
  #expect(values[0].brightness == 0 && values[0].contrast == nil)
  #expect(values[1].muted == false && values[1].volume == nil)
  #expect(controls.resolve(values[1].id, control: .volume, amount: 0.5) == nil)
  let encoded = try JSONEncoder().encode(values)
  #expect(try JSONDecoder().decode([RemoteLevels].self, from: encoded) == values)
  #expect(controls.levels([]).isEmpty)
  #expect(controls.resolve(values[0].id, control: .brightness, amount: 1) == nil)
}

@Test func linkVolumeFollowsTheActiveOutputPerControl() {
  let dell = "DELL SE2726D"
  func destination(
    _ control: Control, _ output: String, volume: Double?, muted: Bool?, screens: [String]
  ) -> AudioRouting.Destination? {
    AudioRouting.destination(
      for: control, output: output, volume: volume, muted: muted, monitors: screens)
  }
  for action in [Control.volume, .mute] {
    #expect(
      destination(action, "Mac mini Speakers", volume: 0.4, muted: false, screens: [dell])
        == .system)
    #expect(
      destination(action, "Mac mini Speakers", volume: nil, muted: nil, screens: [dell]) == nil)
    #expect(
      destination(action, dell, volume: nil, muted: nil, screens: ["Other", dell]) == .monitor(1))
    #expect(destination(action, dell, volume: nil, muted: nil, screens: [dell, dell]) == nil)
  }
  #expect(destination(.mute, dell, volume: 0.5, muted: nil, screens: [dell]) == .monitor(0))
  #expect(destination(.volume, dell, volume: 0.5, muted: nil, screens: [dell]) == .system)
  #expect(destination(.mute, dell, volume: nil, muted: false, screens: [dell]) == .system)
  #expect(destination(.volume, dell, volume: nil, muted: false, screens: [dell]) == .monitor(0))
}

@Test func separateSystemSoundDoesNotDependOnSelectedMonitor() throws {
  var controls = RemoteControls()
  let display = NSObject()
  let levels = controls.levels([
    .init(display: display, name: "Dell", values: [.brightness: 0.2, .volume: 1]),
    .init(output: 24, name: "Mac mini Speakers", volume: 0.4, muted: false),
  ])
  let selected = levels.first(where: \.isSystemOutput)
  let sound = try #require(selected)
  #expect(levels.filter { !$0.isSystemOutput }.map(\.name) == ["Dell"])
  #expect(sound.volume == 0.4)
  #expect(
    controls.resolve(sound.id, control: .volume, amount: 0.3) == .output(24, "Mac mini Speakers"))
}
