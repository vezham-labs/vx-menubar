import AppKit
import Carbon.HIToolbox
import Testing

@testable import Panel

@MainActor
private final class TestShortcutRegistry: ShortcutRegistry {
  var receive: (ShortcutKey, Bool) -> Void = { _, _ in }
  var keys: Set<ShortcutKey> = []
  var unavailable: Set<ShortcutKey> = []

  func register(_ key: ShortcutKey) -> Bool {
    guard !unavailable.contains(key) else { return false }
    keys.insert(key)
    return true
  }

  func keep(_ keys: Set<ShortcutKey>) { self.keys.formIntersection(keys) }
}

@MainActor
struct ShortcutTests {
  private let up = ShortcutKey(UInt16(kVK_UpArrow), flags: [.control, .option])
  private let down = ShortcutKey(UInt16(kVK_DownArrow), flags: [.control, .option])
  private let f14 = ShortcutKey(UInt16(kVK_F14))
  private let f15 = ShortcutKey(UInt16(kVK_F15))

  private func withModel(_ run: (ShortcutModel, TestShortcutRegistry, UserDefaults) -> Void) throws
  {
    let suite = "app.vezham.panel.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let registry = TestShortcutRegistry()
    let model = ShortcutModel(defaults: defaults, registry: registry, secureInput: { false })
    model.activate()
    defer { model.deactivate() }
    run(model, registry, defaults)
  }

  @Test func shortcutsRequireIntentionalInput() {
    let key = UInt16(kVK_ANSI_A)
    for flags: NSEvent.ModifierFlags in [[], .shift, .option, .command, .capsLock] {
      #expect(!ShortcutKey(key, flags: flags).valid)
    }
    #expect(ShortcutKey(key, flags: [.command, .option]).valid)
    #expect(
      ShortcutKey(key, flags: [.command, .control, .capsLock])
        == ShortcutKey(key, flags: [.command, .control]))
    #expect(!ShortcutKey(UInt16(kVK_Tab), flags: [.control]).valid)
    #expect(f14.valid && f15.valid)
    #expect(up.title == "⌃⌥↑")
  }

  @Test func keyboardModesAndBindingsPersistIndependently() throws {
    try withModel { model, registry, defaults in
      #expect(registry.keys.isEmpty)
      #expect(model.brightnessKeys && model.volumeKeys)
      model.assign(up, to: .externalUp)
      model.assign(down, to: .volumeDown)
      model.options.brightness = .custom
      model.options.volume = .media
      model.options.fineBrightness = true
      #expect(registry.keys == [up])
      let restored = ShortcutModel(defaults: defaults, registry: TestShortcutRegistry())
      #expect(restored.options == model.options)
      #expect(!restored.brightnessKeys && restored.volumeKeys)
      #expect(restored.fineBrightness && !restored.fineVolume)
      model.options.brightness = .off
      #expect(registry.keys.isEmpty)
      model.options.volume = .both
      #expect(registry.keys == [down])
      model.assign(nil, to: .volumeDown)
      #expect(registry.keys.isEmpty)
      #expect(model.options.bindings[.volumeDown] == nil)
    }
  }

  @Test func conflictKeepsOriginalKeyAndFunctionPairIsAtomic() throws {
    try withModel { model, registry, _ in
      model.assign(up, to: .externalUp)
      model.assign(up, to: .builtInUp)
      #expect(model.warning != nil)
      #expect(model.options.bindings[.builtInUp] == nil)
      registry.unavailable = [down, f14]
      model.assign(down, to: .externalUp)
      #expect(model.options.bindings[.externalUp] == up)
      model.setFunctionKeys(true)
      #expect(!model.options.functionKeys)
      #expect(registry.keys == [up])
      registry.unavailable = []
      model.setFunctionKeys(true)
      model.assign(f14, to: .mute)
      #expect(model.options.bindings[.mute] == nil)
      #expect(registry.keys == [up, f14, f15])
      model.setFunctionKeys(false)
      model.assign(f15, to: .contrastUp)
      model.setFunctionKeys(true)
      #expect(!model.options.functionKeys)
      #expect(model.options.bindings[.contrastUp] == f15)
    }
  }

  @Test func repeatedMuteAndStaleKeyEventsAreIgnored() throws {
    try withModel { model, registry, _ in
      var actions: [ShortcutAction] = []
      model.perform = { actions.append($0) }
      model.assign(up, to: .mute)
      registry.receive(up, true)
      registry.receive(up, true)
      registry.receive(up, false)
      #expect(actions == [.mute])
      model.setFunctionKeys(true)
      registry.receive(f15, true)
      registry.receive(f15, false)
      registry.receive(f14, true)
      registry.receive(f14, false)
      model.deactivate()
      registry.receive(up, true)
      #expect(registry.keys.isEmpty)
      #expect(actions == [.mute, .brightnessUp, .brightnessDown])
    }
  }
}
