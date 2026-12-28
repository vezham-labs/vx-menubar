import CoreGraphics
import Dispatch

@MainActor
final class RotationDelivery {
  // vx-bot/NOTE: AppKit adds adjacent changes before dispatch. This can erase
  // a rotation reversal or turn two relative zoom factors into a sum.
  private struct Sample {
    let event: CGEvent
    let delta: Double?
    let pinch: Bool
  }

  private let interval: Duration
  private let deliver: (CGEvent) -> Void
  private var started = false
  private var previous = 0.0
  private var next = ContinuousClock.now
  private var pending: [Sample] = []
  private var buttons: [() -> Void] = []
  private var timer: Task<Void, Never>?

  init(interval: Duration, deliver: @escaping (CGEvent) -> Void) {
    self.interval = interval
    self.deliver = deliver
  }

  func receive(_ event: CGEvent, change: Double?, pinch: Bool = false) {
    finishPendingClick()
    // vx-bot/NOTE: Allow room for the end and next begin in one read.
    // Bound both the number of delayed changes and the total events.
    let sample = Sample(event: event, delta: change, pinch: pinch)
    while pending.count >= 8 || (change != nil && pending.count(where: { $0.delta != nil }) >= 4) {
      // vx-bot/NOTE: A third gesture can fill the queue. Make just enough
      // room so its arrival doesn't collapse every earlier reversal.
      timer?.cancel()
      timer = nil
      post(pending.removeFirst())
    }
    if !pinch, pending.first?.pinch == true, pending.last?.pinch == true {
      // vx-bot/NOTE: The rotation forced an early pinch flush. Give AppKit
      // two frames to consume the previous factor only at this boundary.
      next = max(next, .now.advanced(by: interval * 2))
    }
    if pending.isEmpty && !needsSpacing(sample) {
      post(sample)
      return
    }
    pending.append(sample)
    drain()
  }

  private func needsSpacing(_ sample: Sample) -> Bool {
    guard previous != 0, ContinuousClock.now < next else { return false }
    // vx-bot/NOTE: When a rotation flushes a pinch, preserve both factors
    // and give the queued end its own slot before the next gesture starts.
    if sample.pinch { return sample.delta != nil || pending.count > 1 }
    guard let delta = sample.delta else { return false }
    return previous * delta < 0
  }

  // vx-bot/NOTE: Flushing both sides of a reversal in the same dispatch
  // lets AppKit merge them. Only a pending final change and end can hold
  // a click. Reuse the scheduled delivery and never queue more than one pair.
  func deferButton(down: Bool, send: @escaping () -> Void) -> Bool {
    guard buttons.count == (down ? 0 : 1), pending.count == 2,
      !pending[0].pinch, pending[0].delta != nil, !pending[1].pinch, pending[1].delta == nil,
      next <= .now.advanced(by: .milliseconds(20))
    else { return false }
    buttons.append(send)
    return true
  }

  func finishPendingClick(discard: Bool = false) {
    guard !buttons.isEmpty else { return }
    if discard {
      buttons.removeAll()
    } else {
      finish()
    }
  }

  private func sendButtons() {
    guard !buttons.isEmpty else { return }
    let waiting = buttons
    buttons.removeAll()
    for send in waiting { send() }
  }

  private func drain() {
    guard timer == nil else { return }
    while let sample = pending.first {
      if needsSpacing(sample) {
        let deadline = next
        timer = Task { [weak self] in
          do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
          guard !Task.isCancelled, let self else { return }
          self.timer = nil
          self.drain()
        }
        return
      }
      post(pending.removeFirst())
    }
    sendButtons()
  }

  private func post(_ sample: Sample) {
    sample.event.timestamp = DispatchTime.now().uptimeNanoseconds
    deliver(sample.event)
    if !started && !sample.pinch {
      // vx-bot/NOTE: The first dispatch into a fresh AppKit process can take
      // several frames. Reserve that time once, only for an early reversal.
      started = true
      next = .now.advanced(by: interval * 3)
    } else if !sample.pinch, sample.delta == nil, let motion = pending.first,
      !motion.pinch, motion.delta != nil
    {
      // vx-bot/NOTE: AppKit may still be dispatching the previous pinch
      // when the next rotation is already queued. Only its reversal waits.
      next = max(next, .now.advanced(by: interval * 2))
    }
    guard let delta = sample.delta else {
      previous = 0
      return
    }
    if delta != 0 {
      previous = delta
      // vx-bot/NOTE: The first Quartz post can block. Start the interval
      // after handing off the change so that delay cannot consume it.
      next = max(next, .now.advanced(by: interval))
    }
  }

  func cancel(discardMotion: Bool) {
    // vx-bot/NOTE: Never start a queued press after lock or handoff.
    buttons.removeAll()
    finish(discardMotion: discardMotion)
  }

  func finish(discardMotion: Bool = false) {
    timer?.cancel()
    timer = nil
    // vx-bot/NOTE: Drop only the active gesture's tail. Its predecessor
    // may have ended in the same network read and still needs both changes.
    if discardMotion {
      while pending.last?.delta != nil { pending.removeLast() }
    }
    while !pending.isEmpty { post(pending.removeFirst()) }
    previous = 0
    sendButtons()
  }
}
