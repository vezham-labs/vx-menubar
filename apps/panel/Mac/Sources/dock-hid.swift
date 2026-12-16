import CoreGraphics
import Darwin
import Foundation
import IOKit

// vx-bot/NOTE: A Dock swipe can arrive with its motion and phase stored only in
// the attached HID record. Read it before forwarding the copied Quartz event.
enum DockHID {
  private static let dockSwipe: UInt32 = 23
  private static let velocity: UInt32 = 9

  private static func symbol<T>(_ name: String, as type: T.Type) -> T? {
    guard let address = dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) else { return nil }
    return unsafeBitCast(address, to: type)
  }

  private static let copyHID = symbol(
    "CGEventCopyIOHIDEvent", as: (@convention(c) (CGEvent) -> Unmanaged<CFTypeRef>?).self)
  private static let eventType = symbol(
    "IOHIDEventGetType", as: (@convention(c) (CFTypeRef) -> UInt32).self)
  private static let phase = symbol(
    "IOHIDEventGetPhase", as: (@convention(c) (CFTypeRef) -> UInt16).self)
  private static let integer = symbol(
    "IOHIDEventGetIntegerValue", as: (@convention(c) (CFTypeRef, UInt32) -> Int).self)
  private static let value = symbol(
    "IOHIDEventGetDoubleValue", as: (@convention(c) (CFTypeRef, UInt32) -> Double).self)
  private static let child = symbol(
    "IOHIDEventGetEvent", as: (@convention(c) (CFTypeRef, UInt32) -> Unmanaged<CFTypeRef>?).self)

  static func normalize(_ event: CGEvent) -> Bool {
    let subtype = CGEventField(rawValue: 110)!
    guard event.type.rawValue == 30, event.getIntegerValueField(subtype) == 0,
      let record = copyHID?(event)?.takeRetainedValue(), eventType?(record) == dockSwipe,
      let phase = phase?(record), [1, 2, 4, 8].contains(phase),
      let integer, let value, let child
    else { return false }

    let base = dockSwipe << 16
    let motion = integer(record, base + 1)
    let progress = value(record, base + 2)
    let flavor = integer(record, base + 5)
    guard [1, 2, 3].contains(motion), [0, 3, 4].contains(flavor), abs(progress) <= 32 else {
      return false
    }
    var x = 0.0
    var y = 0.0
    if let speed = child(record, velocity)?.takeUnretainedValue() {
      guard eventType?(speed) == velocity else { return false }
      x = value(speed, velocity << 16)
      y = value(speed, (velocity << 16) + 1)
      guard abs(x) <= 4096, abs(y) <= 4096 else { return false }
    }

    event.setIntegerValueField(subtype, value: Int64(dockSwipe))
    event.setIntegerValueField(CGEventField(rawValue: 123)!, value: Int64(motion))
    event.setIntegerValueField(CGEventField(rawValue: 165)!, value: Int64(motion))
    event.setDoubleValueField(CGEventField(rawValue: 124)!, value: progress)
    event.setDoubleValueField(CGEventField(rawValue: 129)!, value: x)
    event.setDoubleValueField(CGEventField(rawValue: 130)!, value: y)
    event.setIntegerValueField(CGEventField(rawValue: 132)!, value: Int64(phase))
    event.setIntegerValueField(CGEventField(rawValue: 134)!, value: Int64(phase))
    // vx-bot/NOTE: Quartz stores a second copy of the progress as the raw Float bits.
    event.setIntegerValueField(
      CGEventField(rawValue: 135)!, value: Int64(Float(progress).bitPattern))
    return true
  }
}
