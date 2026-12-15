import Testing

@testable import Panel

@Test func displayTargetsCoverFocusGroupsAndExclusions() {
  let screens = [
    KeyTarget.Candidate(id: 1, group: 1, builtIn: true, enabled: true),
    KeyTarget.Candidate(id: 2, group: 2, builtIn: false, enabled: true),
    KeyTarget.Candidate(id: 3, group: 2, builtIn: false, enabled: true),
    KeyTarget.Candidate(id: 4, group: 4, builtIn: false, enabled: false),
  ]
  #expect(KeyTarget.all.select(screens, current: nil) == [1, 2, 3])
  #expect(KeyTarget.external.select(screens, current: nil) == [2, 3])
  #expect(KeyTarget.builtIn.select(screens, current: nil) == [1])
  #expect(KeyTarget.focused.select(screens, current: 2) == [2, 3])
  #expect(KeyTarget.pointer.select(screens, current: 4) == [])
  #expect(KeyTarget.activeOutput.select(screens, current: 3) == [3])
  #expect(KeyTarget.activeOutput.select(screens, current: nil) == [])
}

@Test func directedShortcutsOverrideStandardTargets() {
  let options = PanelOptions()
  #expect(ShortcutAction.brightnessDown.target(options) == .pointer)
  #expect(ShortcutAction.externalUp.target(options) == .external)
  #expect(ShortcutAction.builtInDown.target(options) == .builtIn)
  #expect(ShortcutAction.mute.target(options) == .activeOutput)
}
