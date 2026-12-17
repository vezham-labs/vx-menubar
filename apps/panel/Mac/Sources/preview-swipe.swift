import AppKit
import LinkKit

struct PreviewSwipe {
  enum Direction { case next, previous }

  private var start: ContinuousClock.Instant?
  private var last: ContinuousClock.Instant?
  private var x = 0
  private var horizontal = 0
  private var vertical = 0

  var hasMotion: Bool { max(horizontal, vertical) >= 3 }
  var isVertical: Bool { vertical > 0 && vertical * 3 >= horizontal * 2 }
  var progress: Double {
    guard abs(x) >= 3, !isVertical else { return 0 }
    return min(1, max(-1, -Double(x) / 360))
  }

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

enum PreviewNavigation: Sendable {
  case scroll
  case page
  case continuous(@MainActor @Sendable (Double) async -> Bool)
}

@MainActor
final class PreviewPageTurn {
  @MainActor private final class Contact {
    let pid: pid_t
    let point: CGPoint
    let turn: (PreviewSwipe.Direction) -> Void
    var swipe = PreviewSwipe()
    var route: PreviewNavigation?
    var buffer = [() -> Void]()
    var direction: PreviewSwipe.Direction?
    var finished: ContinuousClock.Instant?
    var claimed = false
    var applied = 0.0

    init(_ pid: pid_t, _ point: CGPoint, _ turn: @escaping (PreviewSwipe.Direction) -> Void) {
      self.pid = pid
      self.point = point
      self.turn = turn
    }

    func passThrough() {
      route = .scroll
      let events = buffer
      buffer.removeAll()
      for post in events { post() }
    }
  }

  private let now: () -> ContinuousClock.Instant
  private let active: () -> pid_t?
  private let navigation: @MainActor (pid_t, CGPoint) async -> PreviewNavigation
  private var contact: Contact?
  private var queue = [Contact]()
  private(set) var pending: Task<Void, Never>?

  init(
    now: @escaping () -> ContinuousClock.Instant = { .now },
    active: @escaping () -> pid_t? = { PreviewPage.active },
    navigation: @escaping @MainActor (pid_t, CGPoint) async -> PreviewNavigation = PreviewPage
      .navigation
  ) {
    self.now = now
    self.active = active
    self.navigation = navigation
  }

  func observe(
    _ packet: ScrollPacket, at point: CGPoint, forward: @escaping () -> Void = {},
    turn: @escaping (PreviewSwipe.Direction) -> Void
  ) {
    let time = now()
    if packet.phase == Int64(CGScrollPhase.began.rawValue) {
      if let old = contact, old.finished == nil { old.finished = time }
      contact = nil
      guard let pid = active(), queue.count < 3 else {
        forward()
        return
      }
      let next = Contact(pid, point, turn)
      contact = next
      queue.append(next)
    }
    guard let contact, packet.phase != 0 || packet.momentum != 0 else {
      forward()
      return
    }
    if packet.momentum == 0 {
      guard contact.finished == nil else {
        forward()
        return
      }
      contact.direction = contact.swipe.update(packet, now: time)
      if packet.phase != Int64(CGScrollPhase.began.rawValue)
        && packet.phase != Int64(CGScrollPhase.changed.rawValue)
      {
        contact.finished = time
      }
    }
    if case .scroll = contact.route {
      forward()
      return
    }
    // Decide ownership once. Keep a zoomed pan intact, including its begin,
    // lift and momentum. Never also feed a page turn to rubber-band scrolling.
    if !contact.claimed {
      contact.buffer.append(forward)
      if contact.swipe.hasMotion {
        if contact.swipe.isVertical {
          contact.passThrough()
        } else {
          contact.claimed = true
        }
      } else if contact.finished != nil || contact.buffer.count > 24 {
        contact.passThrough()
      }
    } else if contact.route == nil {
      contact.buffer.append(forward)
      if contact.buffer.count > 24 { contact.passThrough() }
    }
    guard pending == nil else { return }
    pending = Task { [weak self] in await self?.drain() }
  }

  private func valid(_ item: Contact) -> Bool {
    guard !Task.isCancelled, active() == item.pid else { return false }
    return item.finished.map { now() - $0 < .milliseconds(200) } ?? true
  }

  // One Link read can contain several swipes. Resolve them in order, but
  // sample only the latest finger position after each asynchronous AX write.
  private func drain() async {
    defer { if !Task.isCancelled { pending = nil } }
    while !Task.isCancelled, let item = queue.first {
      if item.route == nil {
        let route = await navigation(item.pid, item.point)
        guard !Task.isCancelled else { return }
        if item.route == nil { item.route = route }
      }
      guard valid(item) else {
        queue.removeFirst()
        continue
      }
      switch item.route {
      case .scroll, nil:
        item.passThrough()
      case .page:
        guard item.claimed || item.finished != nil else { return }
        item.buffer.removeAll()
        guard item.finished != nil else { return }
        if let direction = item.direction { item.turn(direction) }
      case .continuous(let seek):
        guard item.claimed || item.finished != nil else { return }
        item.buffer.removeAll()
        if item.finished == nil {
          let position = item.swipe.progress
          guard position != item.applied else { return }
          if await seek(position) {
            item.applied = position
            continue
          }
        } else {
          let target: Double = item.direction == .next ? 1 : item.direction == .previous ? -1 : 0
          await settle(item, to: target, seek: seek)
        }
      }
      guard !Task.isCancelled else { return }
      queue.removeFirst()
    }
  }

  private func settle(
    _ item: Contact, to target: Double,
    seek: @MainActor (Double) async -> Bool
  ) async {
    let remainder = target - item.applied
    guard remainder != 0 else { return }
    let steps = min(7, Int(ceil(abs(remainder) * 8)))
    for index in 1...steps {
      let left = 1 - Double(index) / Double(steps)
      let position = index == steps ? target : target - remainder * left * left
      guard valid(item), await seek(position) else { return }
      if index < steps { try? await Task.sleep(for: .milliseconds(8)) }
    }
  }

  func accompaniesScroll() -> Bool {
    guard let contact, contact.pid == active() else { return false }
    return contact.finished.map { now() - $0 < .milliseconds(150) } ?? true
  }

  func moved(to point: CGPoint) {
    // vx-bot/NOTE: Lifting the second finger can produce a final mouse delta.
    guard let anchor = contact?.point, hypot(point.x - anchor.x, point.y - anchor.y) > 5 else {
      return
    }
    cancel()
  }

  func cancel() {
    pending?.cancel()
    pending = nil
    queue.removeAll()
    contact = nil
  }
}
