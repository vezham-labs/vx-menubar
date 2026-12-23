import AppKit
import Carbon.HIToolbox

enum ShortcutAction: String, CaseIterable, Codable {
  case brightnessDown, brightnessUp, contrastDown, contrastUp
  case volumeDown, volumeUp, mute
  case builtInDown, builtInUp, externalDown, externalUp

  case showPulse, toggleAwake, cleanScreen

  var isPulse: Bool { self == .showPulse || self == .toggleAwake || self == .cleanScreen }
  var title: String {
    switch self {
    case .showPulse: "Show or hide Pulse"
    case .toggleAwake: "Toggle Awake"
    case .cleanScreen: "Start or finish Clean Screen"
    case .brightnessDown: "Decrease brightness"
    case .brightnessUp: "Increase brightness"
    case .contrastDown: "Decrease contrast"
    case .contrastUp: "Increase contrast"
    case .volumeDown: "Decrease volume"
    case .volumeUp: "Increase volume"
    case .mute: "Mute or unmute"
    case .builtInDown: "Dim built-in display"
    case .builtInUp: "Brighten built-in display"
    case .externalDown: "Dim external displays"
    case .externalUp: "Brighten external displays"
    }
  }

  var isVolume: Bool { self == .volumeDown || self == .volumeUp || self == .mute }
}

enum ShortcutMode: String, CaseIterable, Codable {
  case both, media, custom, off

  var title: String {
    switch self {
    case .both: "Media keys and shortcuts"
    case .media: "Media keys only"
    case .custom: "Shortcuts only"
    case .off: "Off"
    }
  }

  var usesMediaKeys: Bool { self == .both || self == .media }
  var usesShortcuts: Bool { self == .both || self == .custom }
}

struct ShortcutConfiguration: Codable, Equatable {
  var brightness = ShortcutMode.both
  var volume = ShortcutMode.both
  var fineBrightness = false
  var fineVolume = false
  var functionKeys = false
  var bindings: [ShortcutAction: ShortcutKey] = [:]

  static let alternate: [ShortcutKey: ShortcutAction] = [
    ShortcutKey(UInt16(kVK_F14)): .brightnessDown,
    ShortcutKey(UInt16(kVK_F15)): .brightnessUp,
  ]

  func enabled(_ action: ShortcutAction) -> Bool {
    action.isPulse || (action.isVolume ? volume : brightness).usesShortcuts
  }

  var assigned: [ShortcutKey: ShortcutAction] {
    var result: [ShortcutKey: ShortcutAction] = [:]
    for action in ShortcutAction.allCases where enabled(action) {
      if let key = bindings[action], key.valid {
        result[key] = action
      }
    }
    if functionKeys && brightness.usesShortcuts {
      result.merge(Self.alternate) { _, standard in standard }
    }
    return result
  }
}

@MainActor
final class ShortcutModel: ObservableObject {
  private static let preference = "keyboard.shortcuts"
  private let defaults: UserDefaults
  private let registry: any ShortcutRegistry
  private let secureInput: () -> Bool
  private var active = false
  private var monitor: Any?
  private var held: ShortcutKey?
  private var repeating: Task<Void, Never>?
  var perform: (ShortcutAction) -> Void = { _ in }
  @Published private(set) var recording: ShortcutAction?
  @Published private(set) var warning: String?
  @Published var options: ShortcutConfiguration {
    didSet {
      guard oldValue != options else { return }
      if let data = try? JSONEncoder().encode(options) {
        defaults.set(data, forKey: Self.preference)
      }
      refresh()
    }
  }

  var brightnessKeys: Bool { options.brightness.usesMediaKeys }
  var volumeKeys: Bool { options.volume.usesMediaKeys }
  var fineBrightness: Bool { options.fineBrightness }
  var fineVolume: Bool { options.fineVolume }

  init(
    defaults: UserDefaults = .standard, registry: any ShortcutRegistry = SystemShortcuts(),
    secureInput: @escaping () -> Bool = { IsSecureEventInputEnabled() }
  ) {
    self.defaults = defaults
    self.registry = registry
    self.secureInput = secureInput
    options =
      defaults.data(forKey: Self.preference).flatMap {
        try? JSONDecoder().decode(ShortcutConfiguration.self, from: $0)
      } ?? ShortcutConfiguration()
  }

  func dismissWarning() { warning = nil }

  func activate() {
    active = true
    registry.receive = { [weak self] key, pressed in self?.handle(key, pressed: pressed) }
    refresh()
  }

  func deactivate() {
    active = false
    endRecording()
    releaseKey()
    registry.keep([])
  }

  private func refresh() {
    guard active else { return }
    endRecording()
    releaseKey()
    let assignments = options.assigned
    registry.keep(Set(assignments.keys))
    let unavailable = assignments.keys.filter { !registry.register($0) }.map(\.title).sorted()
    warning =
      unavailable.isEmpty ? nil : "Unavailable shortcuts — " + unavailable.joined(separator: ", ")
  }

  func setFunctionKeys(_ enabled: Bool) {
    if enabled,
      let conflict = options.bindings.values.first(where: {
        ShortcutConfiguration.alternate[$0] != nil
      })
    {
      warning = "Remove the custom \(conflict.title) shortcut first."
      return
    }
    if enabled && active && options.brightness.usesShortcuts,
      let conflict = ShortcutConfiguration.alternate.keys.first(where: { !registry.register($0) })
    {
      registry.keep(Set(options.assigned.keys))
      warning = "\(conflict.title) is unavailable. Check Keyboard Shortcuts in System Settings."
      return
    }
    options.functionKeys = enabled
  }

  func assign(_ key: ShortcutKey?, to action: ShortcutAction) {
    endRecording()
    if let key {
      guard key.valid else {
        warning = "Use Control with another key, Command with another modifier, or a function key."
        return
      }
      if options.functionKeys && ShortcutConfiguration.alternate[key] != nil {
        warning = "\(key.title) is reserved for brightness. Turn off F14 and F15 first."
        return
      }
      if let other = options.bindings.first(where: { $0.value == key && $0.key != action }) {
        warning = "\(key.title) is assigned to \(other.key.title)."
        return
      }
      // vx-bot/NOTE: Secure the new shortcut before releasing an existing assignment.
      if active && options.enabled(action) && !registry.register(key) {
        warning = "\(key.title) is unavailable. Try a different shortcut."
        return
      }
    }
    warning = nil
    options.bindings[action] = key
  }

  func record(_ action: ShortcutAction) {
    let cancel = recording == action
    endRecording()
    guard !cancel else { return }
    releaseKey()
    warning = nil
    recording = action
    monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
      guard let self, recording == action else { return event }
      if event.isARepeat { return nil }
      switch Int(event.keyCode) {
      case kVK_Escape: endRecording()
      case kVK_Tab:
        endRecording()
        return event
      case kVK_Delete, kVK_ForwardDelete: assign(nil, to: action)
      default: assign(ShortcutKey(event.keyCode, flags: event.modifierFlags), to: action)
      }
      return nil
    }
  }

  func endRecording() {
    if let monitor { NSEvent.removeMonitor(monitor) }
    monitor = nil
    recording = nil
  }

  private func releaseKey() {
    repeating?.cancel()
    repeating = nil
    held = nil
  }

  private func handle(_ key: ShortcutKey, pressed: Bool) {
    guard active, let action = options.assigned[key] else { return }
    if !pressed {
      if key == held { releaseKey() }
      return
    }
    if let recording {
      assign(key, to: recording)
      return
    }
    guard key != held, !secureInput() else { return }
    releaseKey()
    held = key
    perform(action)
    guard !action.isPulse, action != .mute, NSEvent.keyRepeatInterval > 0 else { return }
    repeating = Task { [weak self] in
      try? await Task.sleep(for: .seconds(max(0.2, NSEvent.keyRepeatDelay)))
      // vx-bot/NOTE: A lost release during sleep must never leave brightness changing indefinitely.
      for _ in 0..<100 {
        guard !Task.isCancelled, self?.held == key else { return }
        guard self?.secureInput() == false,
          CGEventSource.keyState(.combinedSessionState, key: key.code)
        else { break }
        self?.perform(action)
        try? await Task.sleep(for: .seconds(max(0.04, NSEvent.keyRepeatInterval)))
      }
      if !Task.isCancelled { self?.releaseKey() }
    }
  }
}
