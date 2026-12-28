import AppKit
import Combine
import LinkKit
import Synchronization

struct PreviewSwipe {
  enum Direction { case next, previous }

  private var start: ContinuousClock.Instant?
  private var sourceStart: CGEventTimestamp?
  private var last: ContinuousClock.Instant?
  private var x = 0
  private var y = 0
  private(set) var travel = ScrollTravel()

  var progress: Double {
    guard abs(x) >= 3, !travel.isVertical else { return 0 }
    return min(1, max(-1, -Double(x) / 360))
  }

  // A fitted spread is a discrete location in Preview. Leave some room
  // to change direction without toggling between spreads at the threshold.
  func position(verticalPaging: Bool, current: Direction?) -> Direction? {
    let delta = verticalPaging ? y : x
    let across = verticalPaging ? travel.horizontal : travel.vertical
    let direction: Direction = delta < 0 ? .next : .previous
    let threshold = current == direction ? 36 : 80
    guard abs(delta) >= threshold, abs(delta) * 2 > across * 3 else { return nil }
    return direction
  }

  // A committed swipe can retreat to 36 points without reversing. Use that
  // same distance to prepare the current image, never to request a page.
  func approachingTurn(verticalPaging: Bool) -> Bool {
    let delta = verticalPaging ? y : x
    return position(verticalPaging: verticalPaging, current: delta < 0 ? .next : .previous) != nil
  }

  // vx-bot/NOTE: Link may split the same tail across reads. Only extend an
  // existing approach in its original direction, without a new flick window.
  func extending(_ packet: ScrollPacket, at lift: ContinuousClock.Instant, verticalPaging: Bool)
    -> Self?
  {
    let distance = verticalPaging ? y : x
    let extra = verticalPaging ? packet.y : packet.x
    guard abs(distance) == (verticalPaging ? travel.vertical : travel.horizontal),
      extra != 0, extra.signum() == distance.signum(),
      approachingTurn(verticalPaging: verticalPaging),
      position(verticalPaging: verticalPaging, current: nil) == nil
    else { return nil }
    var extended = self
    _ = extended.update(packet, now: lift)
    return extended.approachingTurn(verticalPaging: verticalPaging) ? extended : nil
  }

  mutating func update(
    _ packet: ScrollPacket, now: ContinuousClock.Instant = .now, verticalPaging: Bool = false,
    trackingSpread: Bool = false, shown: Direction? = nil
  ) -> Direction? {
    if packet.phase == Int64(CGScrollPhase.began.rawValue) {
      self = Self()
      start = now
      sourceStart = packet.beginTimestamp
    } else {
      guard let last, trackingSpread || now - last < .seconds(1),
        packet.phase == Int64(CGScrollPhase.changed.rawValue)
          || packet.phase == Int64(CGScrollPhase.ended.rawValue)
      else {
        self = Self()
        return nil
      }
    }
    last = now
    x += packet.x
    y += packet.y
    travel.record(packet)
    guard packet.phase == Int64(CGScrollPhase.ended.rawValue) else { return nil }
    defer { self = Self() }
    // A held spread stays where the user left it, even after a long pause.
    if trackingSpread, let target = position(verticalPaging: verticalPaging, current: shown) {
      return target
    }
    // Apply the same distance, direction and reversal checks on the locked axis.
    let delta = verticalPaging ? y : x
    let along = verticalPaging ? travel.vertical : travel.horizontal
    let across = verticalPaging ? travel.horizontal : travel.vertical
    let distance = abs(delta)
    // Measure speed on the sender. Delivery can stretch a flick or batch a
    // slow drag. The receiver still owns the deadline for acting after lift.
    let limit = Duration.milliseconds(140)
    let quick: Bool
    if let sourceStart, let end = packet.liftTimestamp {
      quick = end >= sourceStart && Duration.nanoseconds(end - sourceStart) <= limit
    } else {
      quick = now - (start ?? now) <= limit
    }
    let flick = distance >= 60 && quick
    guard distance >= 80 || flick, distance * 2 > across * 3, distance * 3 >= along * 2 else {
      return nil
    }
    return delta < 0 ? .next : .previous
  }
}

// The AX actor can still be checking the destination when the contact
// lifts on the main actor. Both must use the same first lift.
final class PreviewLift: Sendable {
  static let cutoff = Duration.milliseconds(200)
  private let first = Mutex<ContinuousClock.Instant?>(nil)

  var time: ContinuousClock.Instant? { first.withLock { $0 } }

  func record(at instant: ContinuousClock.Instant) {
    first.withLock { if $0 == nil { $0 = instant } }
  }

  func allowsTurn(at now: ContinuousClock.Instant) -> Bool {
    time.map { now - $0 < Self.cutoff } ?? true
  }
}

enum PreviewNavigation: Sendable {
  case scroll
  case page
  case fittedPage
  case spread(
    window: CGRect? = nil,
    @MainActor @Sendable (PreviewSwipe.Direction?, PreviewLift?) async -> Bool)
  case continuous(@MainActor @Sendable (Double) async -> Bool)

  var acceptsVerticalSwipe: Bool {
    if case .spread = self { return true }
    if case .fittedPage = self { return true }
    return false
  }
}

@MainActor
final class PreviewPageTurn {
  @MainActor private final class Contact {
    let pid: pid_t
    let point: CGPoint
    let turn: (PreviewSwipe.Direction) -> Void
    var swipe = PreviewSwipe()
    var route: PreviewNavigation?
    var buffer = [(post: () -> Void, independent: Bool)]()
    var bufferedLift: Int?
    var lifted = false
    var unfinishedSwipe: PreviewSwipe?
    var lateTurn: PreviewSwipe.Direction?
    var direction: PreviewSwipe.Direction?
    var requested: PreviewSwipe.Direction?
    var trackingSpread: Bool {
      if case .spread = route { return tracking }
      return false
    }
    var triedPreload = false
    var warming = false
    var hasSpreadWindow: Bool {
      if case .spread(.some, _) = route { return true }
      return false
    }
    var approaching: Bool {
      !background && !triedPreload && finished == nil && requested == nil && axis != nil
        && swipe.approachingTurn(verticalPaging: axis == .vertical)
    }
    var background = false
    let lift = PreviewLift()
    var sourceLift: CGEventTimestamp?
    var finished: ContinuousClock.Instant? { lift.time }
    enum Axis { case horizontal, vertical }
    var axis: Axis?
    var tracking = false
    var applied = 0.0

    init(_ pid: pid_t, _ point: CGPoint, _ turn: @escaping (PreviewSwipe.Direction) -> Void) {
      self.pid = pid
      self.point = point
      self.turn = turn
    }

    func lockAxisIfNeeded() {
      if axis == nil, swipe.travel.hasMotion {
        axis = swipe.travel.isVertical ? .vertical : .horizontal
      }
    }

    func passThrough() {
      route = .scroll
      let events = buffer
      buffer.removeAll()
      for event in events { event.post() }
    }
  }

  var onPageGesture: (CGPoint) -> Void = { _ in }

  private func claim(_ item: Contact) {
    guard !item.tracking, !Task.isCancelled else { return }
    if case .scroll = item.route { return }
    item.tracking = true
    item.buffer.removeAll { !$0.independent }
    onPageGesture(item.point)
  }

  private static let captureBudget = Duration.milliseconds(145)
  private let transition: any PreviewTransitioning
  private let now: () -> ContinuousClock.Instant
  private let active: () -> pid_t?
  private let previewAt: (CGPoint) -> pid_t?
  private let navigation: @MainActor (pid_t, CGPoint) async -> PreviewNavigation
  private let keepReady: () -> Bool
  private let fittedWindow: @MainActor (pid_t, CGPoint?) async -> PreviewTransition.Target?
  private(set) var checking: Task<Void, Never>?
  private(set) var standbyRenewal: Task<Void, Never>?
  private var nextCheck: ContinuousClock.Instant?
  private let workspace: NotificationCenter
  private var activation: AnyCancellable?
  private var lastProbe: (pid: pid_t, point: CGPoint)?
  private(set) var tailExpiry: Task<Void, Never>?
  private var contact: Contact?
  private var queue = [Contact]()
  private(set) var pending: Task<Void, Never>?

  init(
    transition: any PreviewTransitioning = PreviewTransition(),
    workspace: NotificationCenter = NSWorkspace.shared.notificationCenter,
    now: @escaping () -> ContinuousClock.Instant = { .now },
    active: @escaping () -> pid_t? = { PreviewPage.active },
    previewAt: @escaping (CGPoint) -> pid_t? = { PreviewPage.windowOwner(at: $0) },
    keepReady: @escaping () -> Bool = {
      UserDefaults.standard.bool(forKey: PreviewTransition.readyKey)
    },
    fittedWindow: @escaping @MainActor (pid_t, CGPoint?) async -> PreviewTransition.Target? =
      PreviewPage
      .fittedWindow,
    navigation: @escaping @MainActor (pid_t, CGPoint) async -> PreviewNavigation = PreviewPage
      .navigation
  ) {
    self.workspace = workspace
    self.keepReady = keepReady
    self.fittedWindow = fittedWindow
    self.transition = transition
    self.now = now
    self.active = active
    self.previewAt = previewAt
    self.navigation = navigation
  }

  // Called by Link's receiver poll, even before the pointer crosses over.
  // Stop immediately on revocation. Never race the swipe's own AX actions.
  func refreshPreview(canReceive: Bool, revalidate: (() -> Bool)? = nil) {
    standbyRenewal?.cancel()
    standbyRenewal = nil
    guard canReceive, transition.isEnabled, keepReady() else {
      releaseTail()
      activation = nil
      if nextCheck != nil || lastProbe != nil {
        lastProbe = nil
        stopChecking()
        transition.cancel()
      }
      return
    }
    // The next receiver poll can be a full swipe away. Observe activation
    // only while this receiver is allowed to prepare a window. An activation
    // never grants eligibility or reuses a frame from an earlier visit.
    if activation == nil {
      activation = workspace.publisher(for: NSWorkspace.didActivateApplicationNotification)
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _ in
          MainActor.assumeIsolated {
            guard let self, self.activation != nil else { return }
            self.checkForeground()
          }
        }
    }
    checkForeground()
    // A delayed Link poll can let the 1.6 s stream expire between swipes.
    // Bridge one missed interval and its recovery. A normal poll supersedes
    // both checks. Never keep a stream going indefinitely on an old request.
    guard let revalidate, nextCheck != nil, let pid = active() else { return }
    standbyRenewal = Task { [weak self] in
      defer { if !Task.isCancelled { self?.standbyRenewal = nil } }
      for _ in 0..<2 {
        do { try await Task.sleep(for: .seconds(1)) } catch { return }
        guard !Task.isCancelled, let self, self.activation != nil, self.active() == pid,
          self.lastProbe?.pid == pid, revalidate()
        else { return }
        self.checkForeground(revalidate: revalidate)
      }
    }
  }

  private func checkForeground(revalidate: (() -> Bool)? = nil) {
    guard transition.isEnabled, keepReady(), let pid = active() else {
      if nextCheck != nil {
        stopChecking()
        transition.leavePreview()
        if contact?.background != true { clearContacts() }
      }
      return
    }
    guard checking == nil, pending == nil, contact == nil || contact?.finished != nil,
      nextCheck.map({ now() >= $0 }) ?? true
    else { return }
    // Discover the window in parallel with the fresh AX check. Keep only
    // a point from the last fitted viewport as a hint. A different window
    // or layout must pass the same checks before any pixels are requested.
    let returning = nextCheck == nil && lastProbe?.pid == pid
    if returning, let lastProbe {
      transition.locate(pid: pid, at: lastProbe.point)
    }
    nextCheck = now() + .milliseconds(500)
    let probe = fittedWindow
    checking = Task { [weak self] in
      var target = await probe(pid, nil)
      // Accessibility can still report the old focused window during
      // activation. Give Preview one more run-loop turn before falling
      // back to the normal half-second poll. A gesture cancels this work.
      if returning, target == nil, !Task.isCancelled {
        await Task.yield()
        if !Task.isCancelled, self?.active() == pid,
          self?.transition.isEnabled == true, self?.keepReady() == true
        {
          target = await probe(pid, nil)
        }
      }
      guard !Task.isCancelled, let self else { return }
      self.checking = nil
      guard self.pending == nil, self.contact == nil || self.contact?.finished != nil else {
        return
      }
      guard self.transition.isEnabled, self.keepReady(), self.active() == pid,
        revalidate?() != false
      else {
        self.transition.cancel()
        return
      }
      guard let target, target.pid == pid else {
        // Leave the short-lived window description available if AX is
        // still settling. A gesture must validate its own layout first.
        if returning { self.transition.leavePreview() } else { self.transition.cancel() }
        return
      }
      self.lastProbe = (pid, target.point)
      self.transition.prepare(target)
    }
  }

  private func stopChecking() {
    standbyRenewal?.cancel()
    standbyRenewal = nil
    checking?.cancel()
    checking = nil
    nextCheck = nil
  }

  func observe(
    _ incoming: ScrollPacket, at point: CGPoint,
    forward post: @escaping (ScrollPacket) -> Void = { _ in },
    turn: @escaping (PreviewSwipe.Direction) -> Void
  ) {
    // vx-bot/NOTE: A second terminator can carry movement for a buffered pan.
    // Keep a single lift. Cancellation also rules out completing a spread.
    let packet: ScrollPacket
    let cancelled = incoming.phase == Int64(CGScrollPhase.cancelled.rawValue)
    if contact?.lifted == true, cancelled || incoming.phase == Int64(CGScrollPhase.ended.rawValue) {
      if cancelled {
        contact?.unfinishedSwipe = nil
        releaseTail()
      }
      guard incoming.x != 0 || incoming.y != 0 else { return }
      packet = ScrollPacket(
        x: incoming.x, y: incoming.y, phase: Int64(CGScrollPhase.changed.rawValue))
    } else {
      packet = incoming
    }
    let forward = { post(packet) }
    if packet.phase != Int64(CGScrollPhase.changed.rawValue) { releaseTail() }
    let time = now()
    if packet.phase == Int64(CGScrollPhase.mayBegin.rawValue),
      contact == nil || contact?.finished != nil
    {
      anticipate(at: point, after: .zero)
    }
    if packet.phase == Int64(CGScrollPhase.began.rawValue) {
      checking?.cancel()
      checking = nil
      dwell?.cancel()
      if let old = contact, old.finished == nil {
        // A new contact can arrive without a lift. Finish the previous
        // request in place instead of inventing a cancellation.
        if old.trackingSpread { old.direction = old.requested }
        old.lift.record(at: time)
      }
      contact = nil
      // The head may own an in-flight layout or page write. Only reclaim
      // expired waiting contacts before falling back to raw scrolling.
      if queue.count >= 3, let head = queue.first {
        queue.removeAll { $0 !== head && !$0.lift.allowsTurn(at: time) }
      }
      // A nonactivating window can receive the entire scroll while Preview
      // keeps focus. Do not hold that stream behind Preview's layout probe.
      guard queue.count < 3, let pid = previewAt(point) else {
        forward()
        return
      }
      let next = Contact(pid, point, turn)
      next.background = active() != pid
      if !next.background { transition.locate(pid: pid, at: point) }
      contact = next
      queue.append(next)
    }
    if packet.phase == Int64(CGScrollPhase.mayBegin.rawValue) { contact?.lifted = false }
    if packet.phase == Int64(CGScrollPhase.ended.rawValue) { contact?.lifted = true }
    if packet.phase != Int64(CGScrollPhase.changed.rawValue) { contact?.unfinishedSwipe = nil }
    guard let contact, packet.phase != 0 || packet.momentum != 0 else {
      forward()
      return
    }
    if packet.momentum == 0 {
      guard contact.finished == nil else {
        afterLift(packet, for: contact, forward: forward)
        return
      }
      // A lift can carry the last motion, even the entire swipe. Count it
      // before locking the axis and saving the approach for a split tail.
      // Preserve the original packet for Preview if this is a pan.
      var step = packet
      if packet.phase == Int64(CGScrollPhase.ended.rawValue), packet.x != 0 || packet.y != 0 {
        let motion = ScrollPacket(
          x: packet.x, y: packet.y, phase: Int64(CGScrollPhase.changed.rawValue))
        _ = contact.swipe.update(motion, now: time, trackingSpread: contact.trackingSpread)
        contact.lockAxisIfNeeded()
        step = ScrollPacket(x: 0, y: 0, phase: packet.phase)
          .recordingContactTime(at: packet.liftTimestamp ?? 0)
      }
      let prior = contact.swipe
      contact.direction = contact.swipe.update(
        step, now: time, verticalPaging: contact.axis == .vertical,
        trackingSpread: contact.trackingSpread, shown: contact.requested)
      if packet.phase != Int64(CGScrollPhase.began.rawValue)
        && packet.phase != Int64(CGScrollPhase.changed.rawValue)
      {
        contact.lift.record(at: time)
        contact.sourceLift = packet.liftTimestamp
        if packet.phase == Int64(CGScrollPhase.ended.rawValue), !contact.background,
          contact.direction == nil, contact.requested == nil, contact.axis != nil
        {
          contact.unfinishedSwipe = prior
          if contact.triedPreload, contact.hasSpreadWindow, keepReady(),
            prior.approachingTurn(verticalPaging: contact.axis == .vertical)
          {
            keepStagedFrame(until: time + Self.captureBudget)
          }
        }
      }
    }
    if case .scroll = contact.route, contact.buffer.isEmpty {
      forward()
      return
    }
    // Keep the original events until Preview accepts the first position.
    // If the layout changed during the probe, the gesture is still a pan.
    if !contact.tracking {
      if packet.phase == Int64(CGScrollPhase.ended.rawValue) {
        contact.bufferedLift = contact.buffer.count
      }
      contact.buffer.append((forward, false))
      contact.lockAxisIfNeeded()
      if contact.buffer.count > 24 && contact.route == nil { contact.route = .scroll }
    }
    stageDuringLayout(contact)
    // Avoid a window-server lookup for every sample of a stationary hold.
    if contact.trackingSpread, contact.finished == nil, !contact.approaching,
      contact.swipe.position(verticalPaging: contact.axis == .vertical, current: contact.requested)
        == contact.requested
    {
      return
    }
    guard pending == nil else { return }
    pending = Task { [weak self] in await self?.drain() }
  }

  // vx-bot/NOTE: A lift can precede the final movements. Reuse only a frame
  // already staged while moving. Its own watchdog and expiry keep running.
  private func keepStagedFrame(until deadline: ContinuousClock.Instant) {
    tailExpiry = Task { [weak self] in
      do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
      guard !Task.isCancelled else { return }
      self?.releaseTail()
    }
  }

  private func releaseTail() {
    guard let tailExpiry else { return }
    tailExpiry.cancel()
    self.tailExpiry = nil
    transition.discardPreload()
  }

  // Never let a late delta lead a buffered pan or bounce a fitted spread.
  private func afterLift(
    _ packet: ScrollPacket, for contact: Contact, forward: @escaping () -> Void
  ) {
    guard packet.phase == Int64(CGScrollPhase.changed.rawValue) else {
      // A new tentative touch can arrive while the previous pan is still
      // waiting for layout. Keep it behind that pan even in one Link read.
      if queue.last === contact {
        contact.buffer.append((forward, true))
      } else {
        forward()
      }
      return
    }
    if let lift = contact.bufferedLift, contact.buffer.indices.contains(lift) {
      contact.buffer.insert((forward, false), at: lift)
      contact.bufferedLift = lift + 1
    } else if case .scroll = contact.route, contact.buffer.isEmpty {
      // AppKit has already received this pan. Preserve its remaining motion.
      forward()
      return
    }
    guard let prior = contact.unfinishedSwipe, let lift = contact.finished else { return }
    contact.unfinishedSwipe = nil
    let vertical = contact.axis == .vertical
    guard let extended = prior.extending(packet, at: lift, verticalPaging: vertical),
      valid(contact)
    else {
      releaseTail()
      return
    }
    guard let direction = extended.position(verticalPaging: vertical, current: nil) else {
      contact.unfinishedSwipe = extended
      return
    }
    tailExpiry?.cancel()
    tailExpiry = nil
    contact.lateTurn = direction
    stageDuringLayout(contact)
    // Layout may have already resolved the short contact. Only a fitted
    // spread can reuse its original AX target, which Show revalidates.
    if case .spread = contact.route, pending == nil, queue.isEmpty {
      queue.append(contact)
      pending = Task { [weak self] in await self?.drain() }
    }
  }

  // vx-bot/NOTE: Only use the prepared frame while the layout is pending.
  // A split swipe may cross the threshold after the first task saw a short lift.
  private func stageDuringLayout(_ item: Contact) {
    guard item.route == nil, !item.warming, canStage(item),
      queue.first === item
    else { return }
    // Claim a settling cover before yielding to the layout task. The
    // existing timer can otherwise fire between this packet and the task.
    if !item.background, keepReady(), transition.reserveCover(pid: item.pid, at: item.point) {
      item.triedPreload = true
      return
    }
    item.warming = true
    Task { [weak self, weak item] in
      // Give queued input and a completed layout precedence over a
      // speculative display when the gesture is already over.
      if self?.nextCheck == nil { await Task.yield() }
      guard let item else { return }
      defer { item.warming = false }
      // A coalesced lift can be the last packet. Give an in-flight image
      // another chance while AX resolves the layout. The page action never
      // waits for this task and takes over as soon as it knows the route.
      for attempt in 0...5 {
        guard let self, self.queue.first === item, self.contact === item, item.route == nil,
          self.canStage(item), self.transition.isEnabled, self.keepReady(),
          self.targetsPreview(item)
        else { return }
        switch self.transition.stageReady(pid: item.pid, at: item.point) {
        case .staged:
          item.triedPreload = true
          return
        case .unavailable:
          return
        case .pending:
          guard attempt < 5, item.finished != nil else { return }
          do { try await Task.sleep(for: .milliseconds(15)) } catch { return }
        }
      }
    }
  }

  private func canStage(_ item: Contact) -> Bool {
    // An approach needs standby permission. After a qualifying lift the
    // foreground gesture can use its already verified image while AX runs.
    // stageReady cannot start a capture or wait for a new image.
    guard let end = item.finished else { return nextCheck != nil && item.approaching }
    // A network read can deliver the lift before the staging task runs.
    // The swipe accumulator has reset by then. Only an accepted direction
    // can use the existing frame while the layout check is still pending.
    return !item.background && !item.triedPreload && item.requested == nil
      && (item.direction != nil || item.lateTurn != nil)
      && now() - end < PreviewTransition.frameWait(Self.captureBudget, afterLift: true)
  }

  private func targetsPreview(_ item: Contact) -> Bool {
    item.background ? previewAt(item.point) == item.pid : active() == item.pid
  }

  private func valid(_ item: Contact) -> Bool {
    guard !Task.isCancelled, targetsPreview(item) else { return false }
    return item.lift.allowsTurn(at: now())
  }

  private func advanceQueue() {
    let finished = queue.removeFirst()
    // A pan already replayed these packets in place. For a page turn,
    // forward the next tentative touch only after the page action.
    if finished.tracking, !finished.buffer.isEmpty {
      let following = finished.buffer
      finished.buffer.removeAll()
      for event in following where event.independent { event.post() }
    }
    // A batched swipe can reach lift while another contact owns the queue.
    // Give the current contact the same chance to stage during its lookup.
    if let next = queue.first, next === contact { stageDuringLayout(next) }
  }

  // One Link read can contain several swipes. Resolve them in order, but
  // sample only the latest finger position after each asynchronous AX write.
  private func drain() async {
    defer { if !Task.isCancelled { pending = nil } }
    while !Task.isCancelled, let item = queue.first {
      // An expired contact must not spend the next swipe’s budget on a
      // layout lookup. Check again after the lookup in case it ran long.
      let withinDeadline = item.lift.allowsTurn(at: now())
      if withinDeadline, item.route == nil {
        let route = await navigation(item.pid, item.point)
        guard !Task.isCancelled else { return }
        // Only the targeted page action is safe in an inactive window.
        // Never send a discrete gesture to the unrelated frontmost app.
        if item.route == nil {
          if case .spread = route {
            item.route = route
          } else {
            item.route = item.background ? .scroll : route
          }
        }
      }
      guard withinDeadline, valid(item) else {
        if item.triedPreload { transition.discardPreload() }
        item.buffer.removeAll()
        item.unfinishedSwipe = nil
        advanceQueue()
        continue
      }
      if item.triedPreload, !item.hasSpreadWindow {
        transition.discardPreload()
        item.triedPreload = false
      }
      // A fitted Single Page or Two Pages spread has no vertical pan range.
      // Feeding scroll events to Preview there exposes blank paper on bounce.
      if item.axis != .horizontal, item.axis != nil || item.finished != nil,
        item.route?.acceptsVerticalSwipe != true
      {
        item.route = .scroll
      }
      switch item.route {
      case .scroll, nil:
        item.passThrough()
      case .page, .fittedPage:
        guard item.axis != nil || item.finished != nil else { return }
        claim(item)
        guard item.finished != nil else { return }
        if let direction = item.direction { item.turn(direction) }
      case .spread(let window, let show):
        if let direction = item.lateTurn {
          item.direction = direction
          item.lateTurn = nil
        }
        let target =
          item.background
          ? nil
          : window.map {
            PreviewTransition.Target(pid: item.pid, frame: $0, point: item.point)
          }
        // A batch can already contain the lift when the layout arrives.
        // Present will locate a missing feed and verify the window before
        // drawing. Avoid a second WindowServer round trip after release.
        if !item.tracking, item.finished == nil, let target { transition.prepare(target) }
        guard item.axis != nil || item.finished != nil else { return }
        claim(item)
        func selection() -> PreviewSwipe.Direction? {
          item.finished == nil
            ? item.swipe.position(verticalPaging: item.axis == .vertical, current: item.requested)
            : item.direction
        }
        let desired = selection()
        if desired == nil, item.approaching, let target {
          let enabled = transition.isEnabled && keepReady()
          if enabled { await transition.preload(target) }
          item.triedPreload = true
          // The next packet may already have committed, reversed or cancelled.
          if enabled { continue }
        }
        if desired != item.requested {
          // Never spend an old contact's remaining lifetime waiting for an
          // image. Leave room for presentation and keep the 200 ms cutoff.
          let token: Int?
          if let target {
            let age = item.finished.map { now() - $0 } ?? .zero
            token = await transition.present(
              target, wait: min(.milliseconds(130), Self.captureBudget - age),
              afterLift: item.finished != nil)
          } else {
            token = nil
          }
          defer { if let token { transition.finish(token) } }
          // Capture can overlap a reversal, lift, focus change or disconnect.
          guard valid(item) else { break }
          guard desired == selection() else { continue }
          // Lift can arrive while Preview is painting. Use the same release
          // threshold throughout the write. A failed Show ends this contact.
          item.requested = desired
          guard await show(desired, desired == nil ? nil : item.lift) else { break }
          defer {
            if token == nil, let target, !Task.isCancelled { transition.finishUncovered(target) }
          }
          // An explicit retreat or cancellation during this Show belongs to
          // the same write. Allow one undo within the native render timeout.
          // Never extend the deadline for a new turn or superseded contact.
          if desired != nil, let end = item.finished, item.direction == nil,
            item === contact, !Task.isCancelled, targetsPreview(item),
            now() - end < .seconds(Double(PreviewPage.renderTimeout))
          {
            _ = await show(nil, nil)
            break
          }
          continue
        }
        guard item.finished != nil else { return }
      case .continuous(let seek):
        guard item.axis != nil || item.finished != nil else { return }
        if item.finished == nil {
          let position = item.swipe.progress
          guard position != item.applied else { return }
          if await apply(position, to: item, seek: seek) { continue }
        } else {
          let target: Double = item.direction == .next ? 1 : item.direction == .previous ? -1 : 0
          await settle(item, to: target, seek: seek)
          claim(item)
        }
      }
      guard !Task.isCancelled else { return }
      if item.triedPreload, item !== contact || tailExpiry == nil { transition.discardPreload() }
      advanceQueue()
    }
  }

  private func apply(
    _ position: Double, to item: Contact,
    seek: @MainActor (Double) async -> Bool
  ) async -> Bool {
    guard valid(item) else { return false }
    guard await seek(position) else {
      if valid(item) && !item.tracking { item.passThrough() }
      return false
    }
    claim(item)
    item.applied = position
    return true
  }

  private func settle(
    _ item: Contact, to target: Double,
    seek: @MainActor (Double) async -> Bool
  ) async {
    let remainder = target - item.applied
    guard remainder != 0 else { return }
    let steps = min(7, Int(ceil(abs(remainder) * 8)))
    for index in 1...steps {
      // Finish this write before releasing a new vertical pan. No trailing
      // animation updates should overwrite the next gesture's position.
      if queue.count > 1 {
        _ = await apply(target, to: item, seek: seek)
        return
      }
      let left = 1 - Double(index) / Double(steps)
      let position = index == steps ? target : target - remainder * left * left
      guard await apply(position, to: item, seek: seek) else { return }
      if index < steps { try? await Task.sleep(for: .milliseconds(8)) }
    }
  }

  func accompaniesScroll(at timestamp: CGEventTimestamp) -> Bool {
    guard let contact, targetsPreview(contact) else { return false }
    // Compare events on the sender's clock. Wi-Fi can stretch a companion
    // swipe past the cutoff or deliver two independent events in one read.
    // The local deadline for page actions always uses the first received lift.
    if let lift = contact.sourceLift, lift > 0, timestamp >= lift {
      return Duration.nanoseconds(timestamp - lift) < PreviewLift.cutoff
    }
    return contact.lift.allowsTurn(at: now())
  }

  private(set) var dwell: Task<Void, Never>?

  // No frames are requested until both the active window and its
  // fitted Two Pages layout have been checked on this receiver.
  private func anticipate(at point: CGPoint, after delay: Duration) {
    guard transition.isEnabled, pending == nil else { return }
    dwell?.cancel()
    // Renew at contact before a queued expiry can discard the window.
    // A pointer rest still waits for its dwell, and neither path prepares
    // pixels before the asynchronous layout check.
    let contactPID = delay == .zero ? active() : nil
    if let contactPID {
      guard previewAt(point) == contactPID else { return }
      transition.locate(pid: contactPID, at: point)
    }
    dwell = Task { [weak self] in
      if delay > .zero {
        do { try await Task.sleep(for: delay) } catch { return }
      }
      guard let self, !Task.isCancelled, let pid = self.active(), self.pending == nil,
        self.transition.isEnabled
      else { return }
      if delay == .zero {
        guard contactPID == pid else { return }
      } else {
        guard self.previewAt(point) == pid else { return }
        self.transition.locate(pid: pid, at: point)
      }
      // Verify the actual contact point and carry the selected page into
      // capture setup. A gesture still resolves its own fresh navigation.
      guard let target = await self.fittedWindow(pid, point),
        target.pid == pid, target.point == point,
        !Task.isCancelled, self.active() == pid, self.pending == nil
      else { return }
      self.transition.prepare(target)
    }
  }

  func moved(to point: CGPoint) {
    // vx-bot/NOTE: Lifting the second finger can produce a final mouse delta.
    if let anchor = contact?.point {
      guard !PreviewTransition.Target.near(anchor, point) else { return }
      // Once a contact has settled, moving between swipes must not lose
      // a prepared frame. An in-flight turn still cancels on movement.
      if nextCheck != nil, pending == nil, queue.isEmpty,
        let end = contact?.finished, now() - end >= .milliseconds(150),
        transition.isEnabled, keepReady(), active() == contact?.pid
      {
        contact = nil
      } else {
        cancel()
      }
    }
    anticipate(at: point, after: .milliseconds(120))
  }

  func cancel() {
    activation = nil
    lastProbe = nil
    stopChecking()
    transition.cancel()
    clearContacts()
  }

  private func clearContacts() {
    releaseTail()
    dwell?.cancel()
    dwell = nil
    pending?.cancel()
    pending = nil
    queue.removeAll()
    contact = nil
  }
}
