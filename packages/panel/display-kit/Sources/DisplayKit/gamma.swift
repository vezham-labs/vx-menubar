import CoreGraphics

struct GammaTable: Equatable {
  let red: [CGGammaValue]
  let green: [CGGammaValue]
  let blue: [CGGammaValue]

  static func read(_ id: CGDirectDisplayID) -> Self? {
    let capacity = CGDisplayGammaTableCapacity(id)
    guard (2...65536).contains(capacity) else { return nil }
    var red = [CGGammaValue](repeating: 0, count: Int(capacity))
    var green = red
    var blue = red
    var count: UInt32 = 0
    guard
      CGGetDisplayTransferByTable(id, capacity, &red, &green, &blue, &count) == .success,
      (2...capacity).contains(count)
    else { return nil }
    if count < capacity {
      red.removeSubrange(Int(count)...)
      green.removeSubrange(Int(count)...)
      blue.removeSubrange(Int(count)...)
    }
    // vx-bot/NOTE: An owned black curve must remain readable so it can be restored.
    let table = Self(red: red, green: green, blue: blue)
    return table.validBaseline || table.isBlack ? table : nil
  }

  func write(_ id: CGDirectDisplayID) -> Bool {
    CGSetDisplayTransferByTable(id, UInt32(red.count), red, green, blue) == .success
  }

  var validBaseline: Bool {
    [red, green, blue].allSatisfy {
      $0.allSatisfy { (0...1).contains($0) } && $0.contains { $0 > 0 }
    }
  }

  private var isBlack: Bool {
    [red, green, blue].allSatisfy { $0.allSatisfy { $0 == 0 } }
  }

  func dimmed(to brightness: Double, allowBlack: Bool = false) -> Self {
    let gain = CGGammaValue(allowBlack ? brightness : 0.15 + 0.85 * brightness)
    return Self(
      red: red.map { $0 * gain }, green: green.map { $0 * gain }, blue: blue.map { $0 * gain })
  }

  func matches(_ other: Self) -> Bool {
    // vx-bot/NOTE: A display may round a requested sample to the nearest hardware step.
    func close(_ x: [CGGammaValue], _ y: [CGGammaValue]) -> Bool {
      x.count == y.count && zip(x, y).allSatisfy { abs($0 - $1) <= 1.0 / 1023 }
    }
    return close(red, other.red) && close(green, other.green) && close(blue, other.blue)
  }
}

@MainActor
public final class GammaDimming {
  private let read: () -> GammaTable?
  private let write: (GammaTable) -> Bool
  private struct Session {
    let original: GammaTable
    let applied: GammaTable
    let unverifiedPrevious: GammaTable?

    func owns(_ current: GammaTable) -> Bool {
      // vx-bot/NOTE: Use exact equality with the device readback. Allow rounding
      // only when the read immediately after the write failed.
      guard let unverifiedPrevious else { return current == applied }
      return current == unverifiedPrevious || current.matches(applied)
    }
  }

  private var session: Session?

  public convenience init(display id: CGDirectDisplayID) {
    let vendor = CGDisplayVendorNumber(id)
    let model = CGDisplayModelNumber(id)
    let serial = CGDisplaySerialNumber(id)
    func sameDisplay() -> Bool {
      CGDisplayIsOnline(id) != 0 && CGDisplayVendorNumber(id) == vendor
        && CGDisplayModelNumber(id) == model && CGDisplaySerialNumber(id) == serial
    }
    self.init(
      read: { sameDisplay() ? GammaTable.read(id) : nil },
      write: { sameDisplay() && $0.write(id) })
  }

  init(read: @escaping () -> GammaTable?, write: @escaping (GammaTable) -> Bool) {
    self.read = read
    self.write = write
  }

  public var isAvailable: Bool { session != nil || read()?.validBaseline == true }

  public var isApplied: Bool {
    guard let session else { return false }
    return read() == session.applied
  }

  public func set(_ brightness: Double, allowBlack: Bool = false) -> Bool {
    guard brightness.isFinite, (0...1).contains(brightness) else { return false }
    if brightness == 1 { return restore() }
    guard let current = read() else { return false }
    // vx-bot/NOTE: Leave a new profile or another app's adjustment alone.
    if let session, !session.owns(current) {
      self.session = nil
      return false
    }
    let original = session?.original ?? current
    guard original.validBaseline else { return false }
    let target = original.dimmed(to: brightness, allowBlack: allowBlack)
    guard write(target) else { return false }
    let actual = read()
    // vx-bot/NOTE: Even an imprecise write may have darkened the screen. Keep its
    // readback so restore() can undo it before Panel switches to the overlay.
    session = Session(
      original: original, applied: actual ?? target,
      unverifiedPrevious: actual == nil ? current : nil)
    return actual?.matches(target) == true
  }

  @discardableResult
  public func restore() -> Bool {
    guard let session else { return true }
    guard let current = read() else { return false }
    if session.owns(current) && current != session.original {
      guard write(session.original), let actual = read() else { return false }
      guard actual.matches(session.original) else {
        // vx-bot/NOTE: Retry only while the display still has this partial restoration.
        self.session = Session(original: session.original, applied: actual, unverifiedPrevious: nil)
        return false
      }
    }
    self.session = nil
    return true
  }
}
