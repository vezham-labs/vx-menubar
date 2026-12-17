import CoreGraphics
import Dispatch

// vx-bot/NOTE: AppKit can coalesce magnify events arriving together after a
// network stall. Combine the relative factors ourselves and give each phase
// its own delivery slot. Never queue an unbounded replay of stale motion.
@MainActor
final class PinchDelivery {
  private var precision = PinchPrecision()
  private var trip = PreviewRoundTrip()
  private var page: PreviewPage?
  private var firstUpdate: ContinuousClock.Instant?
  private var verifyEnd = false
  private var verification: Task<Void, Never>?
  private let magnification = CGEventField(rawValue: 113)!
  private let phase = CGEventField(rawValue: 132)!
  private let deliver: (CGEvent) -> Void
  private let interval: Duration
  private let isPreview: () -> Bool
  private var spacing: Duration = .zero
  private var next = ContinuousClock.now
  private var change: CGEvent?
  private var factor = 1.0
  private var sourceError = 0.0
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
    if step == 8 || end != nil { resetPreview() }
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
      let targeting = interval > .zero && isPreview()
      spacing = targeting ? max(interval, .milliseconds(33)) : interval
      if targeting, let pid = PreviewPage.active, event.getDoubleValueField(magnification) == 0 {
        if page?.pid != pid { resetPreview() }
        if !trip.begin(at: event.location) {
          let sample = PreviewPage(pid: pid)
          page = sample
          firstUpdate = nil
          Task.detached(priority: .userInitiated) { await sample.capture() }
        }
      } else {
        resetPreview()
      }
    }
    switch step {
    case 2:
      let delta = event.getDoubleValueField(magnification)
      let combined = factor * (1 + delta)
      guard delta > -1, combined > 0, combined <= 33 else {
        resetPreview()
        flush()
        post(event)
        return
      }
      if page != nil { trip.change(delta) }
      factor = combined
      sourceError += PinchPrecision.roundingError(for: delta)
      change = event
    case 4:
      if page != nil && event.getDoubleValueField(magnification) == 0 {
        verifyEnd = trip.end()
      } else {
        resetPreview()
      }
      end = event
    default:
      if step != 1 { resetPreview() }
      flush()
      post(event)
      return
    }
    schedule()
  }

  private func resetPreview() {
    verification?.cancel()
    verification = nil
    page = nil
    firstUpdate = nil
    verifyEnd = false
    trip = PreviewRoundTrip()
  }

  func finish() {
    resetPreview()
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
    sourceError = 0
    end = nil
  }

  private func schedule() {
    guard timer == nil else { return }
    if ContinuousClock.now >= next {
      if change == nil, end != nil, verifyEnd, let page {
        verifyEnd = false
        self.page = nil
        verify(page)
        return
      }
      sendNext()
    }
    guard change != nil || end != nil else { return }
    let due = next
    timer = Task { [weak self] in
      do { try await Task.sleep(until: due, clock: .continuous) } catch { return }
      guard !Task.isCancelled, let self else { return }
      self.timer = nil
      self.schedule()
    }
  }

  // A slow Preview process must never hold the final gesture phase open.
  private func verify(_ sample: PreviewPage) {
    guard let firstUpdate else {
      sendNext()
      return
    }
    let deadline = ContinuousClock.now.advanced(by: .milliseconds(110))
    timer = Task { [weak self] in
      do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
      guard !Task.isCancelled, let self else { return }
      self.resetPreview()
      self.timer = nil
      self.schedule()
    }
    verification = Task(priority: .userInitiated) { [weak self] in
      // Give Preview one more frame to apply the final queued update. Allow
      // one recheck if the first correction itself was coalesced.
      var previous: Double?
      for pause in [Duration.milliseconds(17), .milliseconds(45)] {
        do { try await Task.sleep(for: pause) } catch { return }
        guard !Task.isCancelled, let delta = await sample.adjustment(before: firstUpdate),
          !Task.isCancelled, ContinuousClock.now < deadline, delta != previous,
          PreviewPage.active == sample.pid,
          let self, let fix = self.end?.copy()
        else { break }
        previous = delta
        fix.setIntegerValueField(self.phase, value: 2)
        fix.setDoubleValueField(self.magnification, value: delta)
        self.post(fix)
      }
      guard !Task.isCancelled, let self else { return }
      self.verification = nil
      self.timer?.cancel()
      self.timer = nil
      self.schedule()
    }
  }

  private func sendNext() {
    if let change {
      if page != nil, firstUpdate == nil { firstUpdate = .now }
      change.setDoubleValueField(magnification, value: factor - 1)
      // vx-bot/NOTE: Each input was rounded to Float before batching. Quartz
      // rounds the combined delta again when we write it back to the event.
      let encoded = 1 + change.getDoubleValueField(magnification)
      let batchError = sourceError + abs(encoded - factor) / factor
      self.change = nil
      factor = 1
      sourceError = 0
      post(change, batchError: batchError)
    } else if let end {
      self.end = nil
      post(end)
    }
  }

  private func post(_ event: CGEvent, batchError: Double? = nil) {
    let delta = event.getDoubleValueField(magnification)
    let corrected = precision.delta(
      delta, phase: event.getIntegerValueField(phase), at: event.location, batchError: batchError)
    if delta != corrected { event.setDoubleValueField(magnification, value: corrected) }
    next = .now.advanced(by: spacing)
    event.timestamp = DispatchTime.now().uptimeNanoseconds
    deliver(event)
  }
}
