import AppKit
import DisplayKit
import Testing

@testable import Panel

extension PanelWindowTests {
  @Test func periodicAudioReadDoesNotBlockOrOverwriteAnAdjustment() async {
    _ = NSApplication.shared
    let model = PanelModel()
    var newer = model.audio
    newer.volume = 0.75
    var original = model.audio
    original.volume = 0.1
    let stale = original
    let first = model.pollAudio { stale }
    let other = model.pollAudio {
      Issue.record("Started a second simultaneous audio poll")
      return stale
    }
    #expect(first == other)
    model.audio = newer
    await first.value
    #expect(model.audio == newer)
    var changed = newer
    changed.volume = 0.25
    let updated = changed
    await model.pollAudio { updated }.value
    #expect(model.audio == updated)
  }
}
