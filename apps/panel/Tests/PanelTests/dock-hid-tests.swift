import AppKit
import Testing

@testable import Panel

@Suite struct DockHIDTests {
  // vx-bot/NOTE: Construct the same in-memory HID records that Quartz serializes.
  // Never route these fixtures through the system event queue.
  private func symbol<T>(_ name: String, as type: T.Type) throws -> T {
    let address = try #require(dlsym(UnsafeMutableRawPointer(bitPattern: -2), name))
    return unsafeBitCast(address, to: type)
  }

  private func swipe(
    type: UInt32 = 23, motion: Int = 2, phase: UInt16 = 4, progress: Double = -0.875,
    flavor: Int = 3, speed: (Double, Double)? = nil
  ) throws -> CGEvent {
    let create = try symbol(
      "IOHIDEventCreate",
      as: (@convention(c) (CFAllocator?, UInt32, UInt64, UInt32) -> Unmanaged<CFTypeRef>?).self)
    let setInteger = try symbol(
      "IOHIDEventSetIntegerValue", as: (@convention(c) (CFTypeRef, UInt32, Int) -> Void).self)
    let setDouble = try symbol(
      "IOHIDEventSetDoubleValue", as: (@convention(c) (CFTypeRef, UInt32, Double) -> Void).self)
    let setPhase = try symbol(
      "IOHIDEventSetPhase", as: (@convention(c) (CFTypeRef, UInt16) -> Void).self)
    let attach = try symbol(
      "SLEventSetIOHIDEvent", as: (@convention(c) (CGEvent, CFTypeRef) -> Void).self)

    let record = try #require(create(nil, type, 1, 0)?.takeRetainedValue())
    setInteger(record, (type << 16) + 1, motion)
    setDouble(record, (type << 16) + 2, progress)
    setInteger(record, (type << 16) + 5, flavor)
    setPhase(record, phase)
    if let speed {
      let append = try symbol(
        "IOHIDEventAppendEvent", as: (@convention(c) (CFTypeRef, CFTypeRef, UInt32) -> Void).self)
      let velocity = try #require(create(nil, 9, 1, 0)?.takeRetainedValue())
      setDouble(velocity, 9 << 16, speed.0)
      setDouble(velocity, (9 << 16) + 1, speed.1)
      append(record, velocity, 0)
    }
    let event = try #require(CGEvent(source: nil))
    event.type = CGEventType(rawValue: 30)!
    attach(event, record)
    return event
  }

  @Test func verticalSwipeKeepsItsSignAndVelocityAcrossSerialization() throws {
    let original = try swipe(speed: (1.875, -2.75))
    let copy = try #require(original.copy())
    #expect(DockHID.normalize(copy))
    #expect(original.getIntegerValueField(CGEventField(rawValue: 110)!) == 0)
    let bytes = try #require(copy.data)
    let event = try #require(CGEvent(withDataAllocator: nil, data: bytes))
    for (key, expected): (UInt32, Int64) in [
      (110, 23), (123, 2), (165, 2), (132, 4), (134, 4), (135, Int64(Float(-0.875).bitPattern)),
    ] {
      #expect(event.getIntegerValueField(CGEventField(rawValue: key)!) == expected)
    }
    #expect(event.getDoubleValueField(CGEventField(rawValue: 124)!) == -0.875)
    #expect(event.getDoubleValueField(CGEventField(rawValue: 129)!) == 1.875)
    #expect(event.getDoubleValueField(CGEventField(rawValue: 130)!) == -2.75)
  }

  @Test func horizontalPhasesIncludeAStationaryBeginAndCancellation() throws {
    for (phase, offset): (UInt16, Double) in [(1, 0), (2, 0.5), (8, 0.125)] {
      let event = try swipe(motion: 1, phase: phase, progress: offset)
      #expect(DockHID.normalize(event))
      #expect(event.getIntegerValueField(CGEventField(rawValue: 123)!) == 1)
      #expect(event.getIntegerValueField(CGEventField(rawValue: 132)!) == phase)
      #expect(event.getDoubleValueField(CGEventField(rawValue: 124)!) == offset)
      #expect(event.getDoubleValueField(CGEventField(rawValue: 130)!) == 0)
    }
  }

  @Test func unrelatedAndMalformedEventsStayUntouched() throws {
    let empty = try #require(CGEvent(source: nil))
    empty.type = CGEventType(rawValue: 30)!
    let wrongType = try swipe()
    wrongType.type = CGEventType(rawValue: 29)!
    let field = CGEventField(rawValue: 110)!
    for event in try [
      empty, wrongType, swipe(type: 16), swipe(motion: 5), swipe(motion: 17), swipe(phase: 0),
      swipe(phase: 3), swipe(progress: 33), swipe(flavor: 1), swipe(speed: (5000, 0)),
    ] {
      #expect(!DockHID.normalize(event))
      #expect(event.getIntegerValueField(field) == 0)
    }
    let existing = try swipe()
    existing.setIntegerValueField(field, value: 23)
    #expect(!DockHID.normalize(existing))
    #expect(existing.getIntegerValueField(field) == 23)
  }
}
