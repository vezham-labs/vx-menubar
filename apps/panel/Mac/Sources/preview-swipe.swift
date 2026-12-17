import AppKit
import LinkKit

struct PreviewSwipe {
  enum Direction { case next, previous }

  private var start: ContinuousClock.Instant?
  private var last: ContinuousClock.Instant?
  private var x = 0
  private var horizontal = 0
  private var vertical = 0

  mutating func update(_ packet: ScrollPacket, now: ContinuousClock.Instant = .now) -> Direction? {
    if packet.phase == Int64(CGScrollPhase.began.rawValue) {
      self = Self()
      start = now
    } else {
      guard let last, now - last < .seconds(1),
        packet.phase == Int64(CGScrollPhase.changed.rawValue)
          || packet.phase == Int64(CGScrollPhase.ended.rawValue)
      else {
        self = Self()
        return nil
      }
    }
    last = now
    x += packet.x
    horizontal += abs(packet.x)
    vertical += abs(packet.y)
    guard packet.phase == Int64(CGScrollPhase.ended.rawValue) else { return nil }
    defer { self = Self() }
    // vx-bot/NOTE: Require intentional travel in one direction. A reversal
    // or a mostly vertical scroll must not flip the page on finger lift.
    let flick = abs(x) >= 60 && now - (start ?? now) <= .milliseconds(140)
    guard abs(x) >= 80 || flick, abs(x) * 2 > vertical * 3, abs(x) * 3 >= horizontal * 2 else {
      return nil
    }
    return x < 0 ? .next : .previous
  }
}

@MainActor
final class PreviewPageTurn {
  private let now: () -> ContinuousClock.Instant
  private let active: () -> pid_t?
  private let canTurn: @MainActor (pid_t, CGPoint) async -> Bool
  private var swipe = PreviewSwipe()
  private var target: pid_t?
  private var anchor: CGPoint?
  private var ended: (pid_t, ContinuousClock.Instant)?
  private var queue = [Request]()
  private(set) var pending: Task<Void, Never>?

  private struct Request {
    let pid: pid_t
    let point: CGPoint
    let time: ContinuousClock.Instant
    let turn: () -> Void
  }

  init(
    now: @escaping () -> ContinuousClock.Instant = { .now },
    active: @escaping () -> pid_t? = { PreviewPage.active },
    canTurn: @escaping @MainActor (pid_t, CGPoint) async -> Bool = PreviewPage.allowsTurn
  ) {
    self.now = now
    self.active = active
    self.canTurn = canTurn
  }

  func observe(
    _ packet: ScrollPacket, at point: CGPoint, turn: @escaping (PreviewSwipe.Direction) -> Void
  ) {
    if packet.phase == Int64(CGScrollPhase.began.rawValue) {
      target = active()
      anchor = target == nil ? nil : point
      ended = nil
    }
    guard let pid = target else { return }
    let time = now()
    let direction = swipe.update(packet, now: time)
    if packet.phase != Int64(CGScrollPhase.began.rawValue)
      && packet.phase != Int64(CGScrollPhase.changed.rawValue)
    {
      target = nil
      ended = (pid, time)
    }
    guard let direction, active() == pid, queue.count < 3 else { return }
    queue.append(Request(pid: pid, point: point, time: time, turn: { turn(direction) }))
    // vx-bot/NOTE: One Link read can contain multiple complete swipes. Resolve
    // them in order without blocking the next scroll or posting stale input.
    guard pending == nil else { return }
    pending = Task { [weak self] in
      var previous: ContinuousClock.Instant?
      while !Task.isCancelled, let self, !queue.isEmpty {
        let request = queue.removeFirst()
        // vx-bot/NOTE: Preview can ignore a swipe delivered in the same
        // frame as scroll-end in Continuous Scroll. Keep scrolling live.
        let due = max(request.time, previous ?? request.time) + .milliseconds(30)
        do { try await Task.sleep(until: due, clock: .continuous) } catch { return }
        guard !Task.isCancelled, active() == request.pid, await canTurn(request.pid, request.point),
          !Task.isCancelled, now() - request.time < .milliseconds(200),
          active() == request.pid
        else { continue }
        request.turn()
        previous = now()
      }
      if !Task.isCancelled { self?.pending = nil }
    }
  }

  // vx-bot/NOTE: Some trackpads send a discrete swipe as well. Let the
  // phased stream decide so even a rejected pan cannot turn a second time.
  func accompaniesScroll() -> Bool {
    if let target { return target == active() }
    guard let (pid, time) = ended, now() - time < .milliseconds(150) else {
      return false
    }
    return active() == pid
  }

  func moved(to point: CGPoint) {
    // vx-bot/NOTE: Lifting the second finger can produce a final mouse delta.
    guard let anchor, hypot(point.x - anchor.x, point.y - anchor.y) > 5 else { return }
    cancel()
  }

  func cancel() {
    anchor = nil
    pending?.cancel()
    pending = nil
    queue.removeAll()
    swipe = PreviewSwipe()
    target = nil
    ended = nil
  }
}
