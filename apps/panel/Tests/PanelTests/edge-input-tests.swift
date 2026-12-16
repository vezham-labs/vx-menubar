import CoreGraphics
import IOKit.hidsystem
import LinkKit
import Testing

@testable import Panel

private let remoteArea = CGRect(x: -300, y: 90, width: 901, height: 601)

@Test(arguments: Edge.allCases)
func returnUsesWholeOppositeSide(_ edge: Edge) throws {
  var cursor = RemoteCursor()
  for fraction in [0.0, 0.25, 0.5, 0.75, 1.0] {
    cursor.enter(at: edge.remote(edge.home(fraction)), from: edge, in: remoteArea)
    #expect((cursor.point.x > remoteArea.midX) == edge.isLeft)
    let outward = edge.isLeft ? 1 : -1
    #expect(cursor.move(-100 * outward, 0, in: remoteArea) == nil)
    let returnedValue = cursor.move(200 * outward, 0, in: remoteArea)
    let returned = try #require(returnedValue)
    #expect(returned == fraction)
    #expect(edge.home(returned) == edge.home(fraction))
  }
}

@Test func cursorResistsJitterAndEdgeDrags() throws {
  var cursor = RemoteCursor()
  cursor.enter(at: 0.5, from: .upper, in: remoteArea)
  let leftValue = cursor.press(right: false, down: true, count: 2)
  let left = try #require(leftValue)
  #expect(cursor.press(right: false, down: true, count: 1) == nil)
  #expect(cursor.move(-2000, -1000, in: remoteArea) == nil)
  #expect(cursor.point == remoteArea.origin)
  let rightValue = cursor.press(right: true, down: true, count: 1)
  let right = try #require(rightValue)
  #expect(right.number != left.number)
  let upValue = cursor.press(right: false, down: false, count: 0)
  let up = try #require(upValue)
  #expect(up.number == left.number && up.count == 2)
  #expect(cursor.move(-10, 0, in: remoteArea) == nil)
  _ = cursor.press(right: true, down: false, count: 0)
  #expect(cursor.buttons.isEmpty)
  #expect(cursor.move(-3, 0, in: remoteArea) == nil)
  #expect(cursor.move(-3, 150, in: remoteArea) == nil)
  #expect(cursor.move(-3, 0, in: remoteArea) == nil)
  #expect(cursor.move(-2, 0, in: remoteArea) == 0.25)
}

@Test func independentModifierReleasesAndKeyRepeats() throws {
  var keyboard = RemoteKeys()
  let shift = CGEventFlags.maskShift
  let rightOnly = CGEventFlags(rawValue: shift.rawValue | UInt64(NX_DEVICERSHIFTKEYMASK))
  #expect(RemotePointer.modifierDown(56, flags: rightOnly) == false)
  #expect(RemotePointer.modifierDown(60, flags: rightOnly) == true)
  #expect(RemotePointer.modifierDown(56, flags: shift) == true)
  #expect(RemotePointer.modifierDown(12, flags: shift) == nil)

  _ = keyboard.change(56, down: true, mask: 0, repeating: false)
  _ = keyboard.change(60, down: true, mask: 0, repeating: false)
  let releaseValue = keyboard.change(56, down: false, mask: 0, repeating: false)
  let release = try #require(releaseValue)
  #expect(release.modifier && release.flags == rightOnly)
  #expect(keyboard.change(12, down: true, mask: 0, repeating: true) == nil)
  let keyValue = keyboard.change(
    12, down: true, mask: CGEventFlags.maskNumericPad.rawValue, repeating: false)
  let key = try #require(keyValue)
  #expect(key.flags.contains(.maskNumericPad))
  #expect(!keyboard.flags.contains(.maskNumericPad))
  #expect(keyboard.change(12, down: true, mask: 0, repeating: true)?.repeating == true)
  #expect(keyboard.change(12, down: true, mask: 0, repeating: false) == nil)
  #expect(keyboard.change(128, down: true, mask: 0, repeating: false) == nil)

  let releases = keyboard.release()
  #expect(releases.map(\.code) == [12, 60])
  #expect(releases.allSatisfy { !$0.down && !$0.repeating })
  #expect(releases.first?.flags == rightOnly)
  #expect(releases.last?.flags == CGEventFlags())
  #expect(keyboard.release().isEmpty)
  #expect(keyboard.change(12, down: false, mask: 0, repeating: false) == nil)
}

@Test func scrollingPreservesPixelsAndUsesLinesWhenNeeded() {
  #expect(RemotePointer.scrollPoints(points: -6, fixed: 3, lines: 4, continuous: true) == -6)
  #expect(RemotePointer.scrollPoints(points: 0, fixed: 2.5, lines: 0, continuous: true) == 3)
  #expect(RemotePointer.scrollPoints(points: 0, fixed: -1.5, lines: 0, continuous: false) == -15)
  #expect(RemotePointer.scrollPoints(points: 0, fixed: 0, lines: 3, continuous: false) == 30)
  #expect(RemotePointer.scrollPoints(points: 0, fixed: .nan, lines: 0, continuous: false) == 0)
  #expect(RemotePointer.scrollPoints(points: .max, fixed: 0, lines: 0, continuous: false) == 4096)
}
