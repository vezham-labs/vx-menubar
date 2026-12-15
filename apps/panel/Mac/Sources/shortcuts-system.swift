import AppKit
import Carbon.HIToolbox

struct ShortcutKey: Hashable, Codable {
  let code: UInt16
  let modifiers: UInt32

  private static let functionCodes = [
    kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
    kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20,
  ]
  private static let flags: [(NSEvent.ModifierFlags, Int, String)] = [
    (.control, controlKey, "⌃"), (.option, optionKey, "⌥"), (.shift, shiftKey, "⇧"),
    (.command, cmdKey, "⌘"),
  ]

  init(_ code: UInt16, flags: NSEvent.ModifierFlags = []) {
    self.code = code
    modifiers = Self.flags.reduce(0) { $0 | (flags.contains($1.0) ? UInt32($1.1) : 0) }
  }

  var valid: Bool {
    // vx-bot/NOTE: Keep unmodified typing and standard single-Command app shortcuts local.
    guard code < 128, modifiers & ~UInt32(controlKey | optionKey | shiftKey | cmdKey) == 0 else {
      return false
    }
    if Self.functionCodes.contains(Int(code)) { return true }
    guard
      modifiers & UInt32(controlKey) != 0
        || (modifiers & UInt32(cmdKey) != 0 && modifiers != UInt32(cmdKey))
    else { return false }
    return ![
      kVK_Escape, kVK_Delete, kVK_ForwardDelete, kVK_Tab, kVK_CapsLock, kVK_ANSI_KeypadEnter,
      kVK_Return,
    ].contains(Int(code))
  }

  @MainActor var title: String {
    let prefix = Self.flags.filter { modifiers & UInt32($0.1) != 0 }.map(\.2).joined()
    return prefix + keyName
  }

  @MainActor private var keyName: String {
    if let index = Self.functionCodes.firstIndex(of: Int(code)) { return "F\(index + 1)" }
    switch Int(code) {
    case kVK_Space: return "Space"
    case kVK_UpArrow: return "↑"
    case kVK_DownArrow: return "↓"
    case kVK_LeftArrow: return "←"
    case kVK_RightArrow: return "→"
    case kVK_Home: return "Home"
    case kVK_End: return "End"
    case kVK_PageUp: return "Page Up"
    case kVK_PageDown: return "Page Down"
    default: break
    }
    guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
      let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
    else { return "Key \(code)" }
    let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue()
    defer { withExtendedLifetime(data) {} }
    guard let bytes = CFDataGetBytePtr(data) else { return "Key \(code)" }
    let layout = UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self)
    var state: UInt32 = 0
    var count = 0
    var chars = [UniChar](repeating: 0, count: 8)
    guard
      UCKeyTranslate(
        layout, code, UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
        OptionBits(kUCKeyTranslateNoDeadKeysMask), &state, chars.count, &count, &chars) == noErr,
      count > 0
    else { return "Key \(code)" }
    return String(decoding: chars.prefix(count), as: UTF16.self).uppercased()
  }
}

@MainActor
protocol ShortcutRegistry: AnyObject {
  var receive: (ShortcutKey, Bool) -> Void { get set }
  func register(_ key: ShortcutKey) -> Bool
  func keep(_ keys: Set<ShortcutKey>)
}

@MainActor
final class SystemShortcuts: ShortcutRegistry {
  private static let signature: OSType = 0x5658_504E
  private var handler: EventHandlerRef?
  private var registrations: [ShortcutKey: (id: UInt32, reference: EventHotKeyRef)] = [:]
  private var nextID: UInt32 = 0
  var receive: (ShortcutKey, Bool) -> Void = { _, _ in }

  private func attach() -> Bool {
    if handler != nil { return true }
    var types = [kEventHotKeyPressed, kEventHotKeyReleased].map {
      EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
    }
    return InstallEventHandler(
      GetApplicationEventTarget(),
      { _, event, context in
        guard let event, let context else { return OSStatus(eventNotHandledErr) }
        var id = EventHotKeyID()
        guard
          GetEventParameter(
            event, EventParamName(kEventParamDirectObject),
            EventParamType(typeEventHotKeyID), nil, MemoryLayout.size(ofValue: id), nil, &id)
            == noErr
        else { return OSStatus(eventNotHandledErr) }
        return MainActor.assumeIsolated {
          let registry = Unmanaged<SystemShortcuts>.fromOpaque(context).takeUnretainedValue()
          guard id.signature == SystemShortcuts.signature,
            let key = registry.registrations.first(where: { $0.value.id == id.id })?.key
          else { return OSStatus(eventNotHandledErr) }
          registry.receive(key, GetEventKind(event) == kEventHotKeyPressed)
          return noErr
        }
      }, types.count, &types, Unmanaged.passUnretained(self).toOpaque(), &handler) == noErr
  }

  private static func reserved(_ shortcut: ShortcutKey) -> Bool {
    var data: Unmanaged<CFArray>?
    guard CopySymbolicHotKeys(&data) == noErr,
      let keys = data?.takeRetainedValue() as? [[String: Any]]
    else { return false }
    return keys.contains {
      $0[kHISymbolicHotKeyEnabled as String] as? Bool == true
        && $0[kHISymbolicHotKeyCode as String] as? UInt16 == shortcut.code
        && $0[kHISymbolicHotKeyModifiers as String] as? UInt32 == shortcut.modifiers
    }
  }

  func register(_ key: ShortcutKey) -> Bool {
    if registrations[key] != nil { return true }
    guard key.valid, !Self.reserved(key), attach() else { return false }
    nextID &+= 1
    var reference: EventHotKeyRef?
    let id = EventHotKeyID(signature: Self.signature, id: nextID)
    guard
      RegisterEventHotKey(
        UInt32(key.code), key.modifiers, id, GetApplicationEventTarget(),
        OptionBits(kEventHotKeyExclusive), &reference) == noErr, let reference
    else { return false }
    registrations[key] = (nextID, reference)
    return true
  }

  func keep(_ keys: Set<ShortcutKey>) {
    for key in registrations.keys where !keys.contains(key) {
      if let entry = registrations.removeValue(forKey: key) {
        UnregisterEventHotKey(entry.reference)
      }
    }
    if registrations.isEmpty, let handler {
      RemoveEventHandler(handler)
      self.handler = nil
    }
  }

  isolated deinit { keep([]) }
}
