import AppKit
import IOKit.hidsystem

import func Carbon.IsSecureEventInputEnabled

@MainActor
final class MediaKeyTap {
  var media: (Int, Bool) -> Bool = { _, _ in false }
  var canMirror: () -> Bool = { false }
  var mirror: () -> Void = {}
  var interrupted: () -> Void = {}

  private var port: CFMachPort?
  private var source: CFRunLoopSource?

  // vx-bot/NOTE: Only subscribe to local system-defined events for media keys.
  static let eventMask = CGEventMask(NSEvent.EventTypeMask.systemDefined.rawValue)

  func install() -> Bool {
    if port != nil { return true }
    guard
      let tap = CGEvent.tapCreate(
        tap: .cgSessionEventTap, place: .headInsertEventTap,
        options: .defaultTap, eventsOfInterest: Self.eventMask,
        callback: { _, type, event, context in
          guard let context else { return Unmanaged.passUnretained(event) }
          let consumed = MainActor.assumeIsolated {
            let tap = Unmanaged<MediaKeyTap>.fromOpaque(context).takeUnretainedValue()
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
              Task { @MainActor [weak tap] in tap?.interrupted() }
              return false
            }
            return tap.handle(event)
          }
          return consumed ? nil : Unmanaged.passUnretained(event)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque())
    else { return false }
    guard let runSource = CFMachPortCreateRunLoopSource(nil, tap, 0) else {
      CFMachPortInvalidate(tap)
      return false
    }
    CFRunLoopAddSource(CFRunLoopGetMain(), runSource, .commonModes)
    source = runSource
    port = tap
    CGEvent.tapEnable(tap: tap, enable: true)
    return true
  }

  private func handle(_ event: CGEvent) -> Bool {
    guard !IsSecureEventInputEnabled(), let keyEvent = NSEvent(cgEvent: event),
      keyEvent.type == .systemDefined, keyEvent.subtype.rawValue == NX_SUBTYPE_AUX_CONTROL_BUTTONS
    else { return false }
    let key = (keyEvent.data1 >> 16) & 65535
    let pressed = (keyEvent.data1 >> 8) & 255 == 10
    if key == 3,
      keyEvent.modifierFlags.intersection([.command, .option, .control, .shift]) == .command
    {
      guard canMirror() else { return false }
      if pressed && keyEvent.data1 & 1 == 0 {
        Task { @MainActor [weak self] in self?.mirror() }
      }
      return true
    }
    return media(key, pressed)
  }

  isolated deinit { remove() }

  func remove() {
    if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
    if let port { CFMachPortInvalidate(port) }
    source = nil
    port = nil
  }
}
