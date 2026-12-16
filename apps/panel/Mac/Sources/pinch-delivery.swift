import CoreGraphics
import Dispatch

// vx-bot/NOTE: AppKit can coalesce magnify events arriving together after a
// network stall. Combine the relative factors ourselves and give each phase
// its own delivery slot. Never queue an unbounded replay of stale motion.
@MainActor
final class PinchDelivery {
  private var precision = PinchPrecision()
  private let magnification = CGEventField(rawValue: 113)!
  private let phase = CGEventField(rawValue: 132)!
  private let deliver: (CGEvent) -> Void
  private let interval: Duration
  private let isPreview: () -> Bool
  private var spacing: Duration = .zero
  private var next = ContinuousClock.now
  private var change: CGEvent?
  private var factor = 1.0
  private var end: CGEvent?
  private var timer: Task<Void, Never>?

  init(
    interval: Duration, isPreview: @escaping () -> Bool = { false },
    deliver: @escaping (CGEvent) -> Void
  ) {
    self.interval = interval
    self.isPreview = isPreview
    self.spacing = interval
    self.deliver = deliver
  }

  func receive(_ event: CGEvent) {
    let step = event.getIntegerValueField(phase)
    if step == 8 {
      discard()
      post(event)
      return
    }
    if step == 1 || end != nil {
      flush()
    }
    // Preview may merge successive updates while laying out its page thumbnails.
    // Pick a cadence once at the start, including during a full-screen pinch.
    if step == 1 {
      spacing = interval > .zero && isPreview() ? max(interval, .milliseconds(33)) : interval
    }
    switch step {
    case 2:
      let value = 1 + event.getDoubleValueField(magnification)
      let combined = factor * value
      guard value > 0, combined > 0, combined <= 33 else {
        flush()
        post(event)
        return
      }
      factor = combined
      change = event
    case 4:
      end = event
    default:
      flush()
      post(event)
      return
    }
    schedule()
  }

  func finish() {
    flush()
    precision = PinchPrecision()
  }

  private func flush() {
    timer?.cancel()
    timer = nil
    while change != nil || end != nil { sendNext() }
  }

  private func discard() {
    timer?.cancel()
    timer = nil
    change = nil
    factor = 1
    end = nil
  }

  private func schedule() {
    guard timer == nil else { return }
    if ContinuousClock.now >= next { sendNext() }
    guard change != nil || end != nil else { return }
    let due = next
    timer = Task { [weak self] in
      do { try await Task.sleep(until: due, clock: .continuous) } catch { return }
      guard !Task.isCancelled, let self else { return }
      self.timer = nil
      self.schedule()
    }
  }

  private func sendNext() {
    if let change {
      change.setDoubleValueField(magnification, value: factor - 1)
      self.change = nil
      factor = 1
      post(change)
    } else if let end {
      self.end = nil
      post(end)
    }
  }

  private func post(_ event: CGEvent) {
    let delta = event.getDoubleValueField(magnification)
    let corrected = precision.delta(
      delta, phase: event.getIntegerValueField(phase), at: event.location)
    if delta != corrected { event.setDoubleValueField(magnification, value: corrected) }
    next = .now.advanced(by: spacing)
    event.timestamp = DispatchTime.now().uptimeNanoseconds
    deliver(event)
  }
}
