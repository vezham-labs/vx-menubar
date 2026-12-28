import CoreGraphics
import Dispatch

@MainActor
final class RotationDelivery {
  // vx-bot/NOTE: AppKit adds adjacent rotation changes before dispatch. A Wi-Fi
  // burst can therefore turn a reversal into a single zero-degree event.
  private struct Sample {
    let event: CGEvent
    let angle: Double?
  }

  private let interval: Duration
  private let deliver: (CGEvent) -> Void
  private var started = false
  private var previous = 0.0
  private var next = ContinuousClock.now
  private var pending: [Sample] = []
  private var timer: Task<Void, Never>?

  init(interval: Duration, deliver: @escaping (CGEvent) -> Void) {
    self.interval = interval
    self.deliver = deliver
  }

  func receive(_ event: CGEvent, change: Double?) {
    // vx-bot/NOTE: Bound the wait to four direction changes even if a single
    // read contains a long gesture. Preserve the original order on overflow.
    let sample = Sample(event: event, angle: change)
    if pending.count == 4 { finish() }
    if pending.isEmpty && !needsSpacing(sample) {
      post(sample)
      return
    }
    pending.append(sample)
    drain()
  }

  private func needsSpacing(_ sample: Sample) -> Bool {
    guard let angle = sample.angle else { return false }
    return previous * angle < 0 && ContinuousClock.now < next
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
  }

  private func post(_ sample: Sample) {
    sample.event.timestamp = DispatchTime.now().uptimeNanoseconds
    deliver(sample.event)
    if !started {
      // vx-bot/NOTE: The first dispatch into a fresh AppKit process can take
      // several frames. Reserve that time once, only for an early reversal.
      started = true
      next = .now.advanced(by: interval * 3)
    }
    guard let angle = sample.angle else {
      previous = 0
      return
    }
    if angle != 0 {
      previous = angle
      // vx-bot/NOTE: The first Quartz post can block. Start the interval
      // after handing off the change so that delay cannot consume it.
      next = max(next, .now.advanced(by: interval))
    }
  }

  func finish(discardMotion: Bool = false) {
    timer?.cancel()
    timer = nil
    while !pending.isEmpty {
      let sample = pending.removeFirst()
      if !discardMotion || sample.angle == nil { post(sample) }
    }
    previous = 0
  }
}
