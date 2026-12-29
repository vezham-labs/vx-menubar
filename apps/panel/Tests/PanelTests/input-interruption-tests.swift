import AppKit
import LinkKit
import Testing

@testable import Panel

@MainActor
private final class TestLinkTap: LinkInputTap {
  var filter: (CGEventType, CGEvent) -> Bool = { _, _ in false }
  var interrupted: (TapInterruption) -> Void = { _ in }
  var installed = false
  var canInstall = true
  var canResume = true
  var attempts = 0
  var beforeResume: () -> Void = {}

  func install(includeInput: Bool, additional: CGEventMask) -> Bool {
    installed = canInstall
    return installed
  }

  func resumeAfterTimeout() -> Bool {
    beforeResume()
    attempts += 1
    return installed && canResume
  }

  func remove() { installed = false }
}

@MainActor
struct InputInterruptionTests {
  private final class ScrollTrace {
    private var scroll = ScrollHandoff()
    var time: UInt64 = 0
    func returned() { scroll.returned() }

    func route(
      _ phase: CGScrollPhase? = nil, momentum: CGMomentumScrollPhase = .none,
      remote: Bool = true
    ) -> ScrollHandoff.Destination {
      let packet = ScrollPacket(
        x: 1, y: -2, phase: Int64(phase?.rawValue ?? 0), momentum: Int64(momentum.rawValue))
      return scroll.destination(for: packet, at: time, remote: remote)
    }
  }

  @Test func remoteLiftRetainsMomentumOnlyInsideTheOriginalDeadline() {
    for delta: UInt64 in [199_999_999, 200_000_000, 200_000_001] {
      let trace = ScrollTrace()
      #expect(trace.route(.ended) == .remote)
      trace.returned()
      trace.time = 100_000_000
      #expect(trace.route(.ended, remote: false) == .discard)
      trace.time = delta
      let owner = trace.route(momentum: .begin, remote: false)
      #expect(owner == (delta < 200_000_000 ? .discard : .local))
    }
  }

  @Test func crossingDuringALocalScrollKeepsItsCoastLocalUntilANewGesture() {
    let trace = ScrollTrace()
    #expect(trace.route(.began, remote: false) == .local)
    #expect(trace.route(.changed) == .local)
    #expect(trace.route(.ended) == .local)
    #expect(trace.route(momentum: .begin) == .local)
    #expect(trace.route() == .remote)
    #expect(trace.route(.mayBegin) == .remote)
    #expect(trace.route(momentum: .continuous) == .local)
    #expect(trace.route(.cancelled) == .remote)
    #expect(trace.route(momentum: .end) == .local)
    #expect(trace.route(momentum: .begin) == .remote)
  }

  @Test func oldScrollCannotReachANewSessionOrSwallowANewContact() {
    let trace = ScrollTrace()
    #expect(trace.route(.began) == .remote)
    trace.returned()
    #expect(trace.route(.changed) == .discard)
    #expect(trace.route(.ended) == .discard)
    #expect(trace.route(momentum: .begin) == .discard)
    trace.time = 500_000_000
    #expect(trace.route(momentum: .continuous) == .discard)
    #expect(trace.route(.began) == .remote)
    #expect(trace.route(momentum: .end) == .discard)
    #expect(trace.route(.changed) == .remote)
    #expect(trace.route(.ended) == .remote)
    #expect(trace.route(momentum: .begin) == .remote)
  }

  @Test func tentativeContactAndLateMomentumEndKeepTheirOwners() {
    let trace = ScrollTrace()
    #expect(trace.route(.began) == .remote)
    #expect(trace.route(.ended) == .remote)
    trace.returned()
    trace.time = 16_666_666
    #expect(trace.route(.mayBegin, remote: false) == .local)
    #expect(trace.route(momentum: .begin, remote: false) == .discard)
    #expect(trace.route(.cancelled, remote: false) == .local)
    #expect(trace.route(momentum: .continuous, remote: false) == .discard)
    #expect(trace.route(.began, remote: false) == .local)
    #expect(trace.route(.ended, remote: false) == .local)
    trace.time += 16_666_666
    #expect(trace.route(momentum: .end, remote: false) == .discard)
    #expect(trace.route(momentum: .begin) == .local)
  }

  private func controllingPeer() async throws -> (TestLinkTap, InputRelay, TrustedPeer) {
    let cursor = ControllerCursor()
    cursor.foreground = { false }
    cursor.hide = { .success }
    cursor.show = { .success }
    cursor.warp = { _ in .success }
    let tap = TestLinkTap()
    let relay = InputRelay(tap: tap, cursor: cursor)
    relay.secureInput = { false }
    var peer = TrustedPeer(id: UUID(), name: "Test", receiving: false, enabled: true)
    peer.input = true
    relay.configure(routes: [peer], hosts: [], mediaKeys: false)

    // Use the outer edge even when two displays share an interior seam.
    let bounds = NSScreen.screens.compactMap { screen -> CGRect? in
      guard
        let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")]
          as? CGDirectDisplayID
      else { return nil }
      return CGDisplayBounds(number)
    }
    let right = try #require(bounds.max { $0.maxX < $1.maxX })
    let move = try #require(CGEvent(source: nil))
    move.type = .mouseMoved
    move.flags = []
    move.location = CGPoint(x: right.maxX - 1, y: right.midY)
    move.setIntegerValueField(.mouseEventDeltaX, value: 4)
    try await Task.sleep(for: .milliseconds(520))
    try #require(tap.filter(.mouseMoved, move) && relay.controlling?.id == peer.id)
    return (tap, relay, peer)
  }

  @Test(arguments: [false, true])
  func returningHomeEndsHeldRemoteKeysWithoutTypingLocally(drop: Bool) async throws {
    let (tap, relay, peer) = try await controllingPeer()
    defer { relay.stop() }
    var sent = [UInt16]()
    relay.send = { _, message in
      if case .key(let code, _, _, _) = message { sent.append(code) }
    }
    func key(_ code: UInt16, down: Bool = true, repeating: Bool = false) throws -> Bool {
      let event = try #require(CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down))
      event.flags = []
      event.setIntegerValueField(.keyboardEventAutorepeat, value: repeating ? 1 : 0)
      return tap.filter(down ? .keyDown : .keyUp, event)
    }
    #expect(try key(7))
    #expect(try key(7, repeating: true))
    #expect(try key(8))
    #expect(try key(9))
    #expect(try key(9, down: false))
    if drop {
      relay.drop(peer.id)
    } else {
      relay.returnHome(peer.id, at: 0.5)
    }
    #expect(relay.controlling == nil)
    #expect(try !key(9, repeating: true))
    #expect(try !key(9, down: false))
    #expect(try key(7, repeating: true))
    #expect(try key(7, repeating: true))
    #expect(try key(7, down: false))
    #expect(try !key(7))
    #expect(try !key(7, repeating: true))
    #expect(try !key(7, down: false))
    // A new press wins even if we missed the physical release of the previous one.
    #expect(try !key(8))
    #expect(try !key(8, repeating: true))
    #expect(try !key(8, down: false))
    #expect(sent == [7, 7, 8, 9, 9])
  }

  @Test func localSecureInputOwnsTheKeyboardAfterReturningHome() async throws {
    let (tap, relay, peer) = try await controllingPeer()
    defer { relay.stop() }
    let event = try #require(CGEvent(keyboardEventSource: nil, virtualKey: 7, keyDown: true))
    event.flags = []
    #expect(tap.filter(.keyDown, event))
    relay.returnHome(peer.id, at: 0.5)
    relay.secureInput = { true }
    event.setIntegerValueField(.keyboardEventAutorepeat, value: 1)
    #expect(!tap.filter(.keyDown, event))
    relay.secureInput = { false }
    event.type = .keyUp
    #expect(!tap.filter(.keyUp, event))
  }

  @Test func returningHomeDoesNotScrollTheLocalAppWithRemoteMomentum() async throws {
    let (tap, relay, peer) = try await controllingPeer()
    defer { relay.stop() }
    var sent = [ScrollPacket]()
    relay.send = { _, message in
      if case .scroll(let packet) = message { sent.append(packet) }
    }

    func scroll(_ sample: ScrollPacket) throws -> Bool {
      let event = try #require(sample.event(source: nil))
      return tap.filter(.scrollWheel, event)
    }
    let coast = ScrollPacket(x: -10, y: 4, momentum: 1)
    let change = ScrollPacket(x: -4, y: 2, momentum: 2)
    let end = ScrollPacket(x: 0, y: 0, momentum: 3)
    #expect(try scroll(coast))
    relay.returnHome(peer.id, at: 0.5)
    #expect(try scroll(change))
    #expect(try scroll(end))
    #expect(sent == [coast])
    #expect(try !scroll(ScrollPacket(x: 0, y: 7)))
    #expect(try !scroll(ScrollPacket(x: 0, y: 1, phase: 1)))
  }

  @Test func returningAtTheEdgeClosesInputOnceAndIgnoresInFlightPackets() async throws {
    let peer = UUID()
    var output = [CGEvent]()
    var replies = [Message]()
    let gestures = NativeGestureReceiver(
      pages: PreviewPageTurn(active: { nil }, previewAt: { _ in nil }),
      isPreview: { false }, deliver: { output.append($0) })
    let pointer = RemotePointer(
      gestures: gestures, bounds: { CGRect(x: 0, y: 0, width: 900, height: 630) },
      post: { output.append($0) })
    let relay = InputRelay(target: pointer, tap: TestLinkTap())
    relay.secureInput = { false }
    relay.send = { _, message in replies.append(message) }
    relay.configure(routes: [], hosts: [peer], mediaKeys: false)
    defer { relay.stop() }

    let rotation = try #require(NativeGestureSource().capture(makeTestGesture(kind: 5, phase: 1)))
    let coast = ScrollPacket(x: -5, y: 2, momentum: 1)
    relay.receive(.enter(0.5, .full), from: peer)
    // Allow the receiver's entry guard to expire before pushing back through the edge.
    try await Task.sleep(for: .milliseconds(220))
    relay.receive(.scroll(coast), from: peer)
    relay.receive(.gesture(rotation), from: peer)
    relay.receive(.key(7, true, 0, false), from: peer)
    try #require(output.count == 4)
    output.removeAll()
    relay.receive(.move(-120, 0), from: peer)
    try #require(replies.count == 1 && relay.receiving == nil && !pointer.active)
    guard case .leave = replies[0] else {
      Issue.record("Expected a return to the sender")
      return
    }
    #expect(
      output.compactMap(RemotePointer.scrollPacket) == [ScrollPacket(x: 0, y: 0, momentum: 3)])
    #expect(output.filter { $0.type == .keyUp }.count == 1)
    let rotations = output.compactMap { NSEvent(cgEvent: $0) }.filter { $0.type == .rotate }
    #expect(rotations.map(\.phase) == [.cancelled])

    // The sender can still be waiting for the leave message when it queues these.
    output.removeAll()
    let late: [Message] = [
      .scroll(coast), .gesture(rotation), .move(10, 0), .button(false, true, 1),
      .key(7, true, 0, false), .leave(0.5),
    ]
    for message in late { relay.receive(message, from: peer) }
    #expect(output.isEmpty && replies.count == 1)
    relay.receive(.enter(0.5, .full), from: peer)
    relay.receive(.scroll(coast), from: peer)
    #expect(output.compactMap(RemotePointer.scrollPacket) == [coast])
  }

  @Test func timeoutReleasesRemoteStateBeforeRecoveryAndRespectsSecureInput() async {
    let tap = TestLinkTap()
    let id = UUID()
    var events = [CGEventType]()
    var sent = [Message]()
    var secure = false
    let target = RemotePointer(
      bounds: { CGRect(x: 0, y: 0, width: 901, height: 601) },
      post: { events.append($0.type) })
    let relay = InputRelay(target: target, tap: tap)
    relay.secureInput = { secure }
    relay.send = { peer, packet in
      #expect(peer == id)
      sent.append(packet)
    }
    relay.interrupted = { _ in Issue.record("Expected one automatic recovery") }
    relay.configure(routes: [], hosts: [id], mediaKeys: true)
    relay.receive(.enter(0.5, .full), from: id)
    relay.receive(.key(12, true, 0, false), from: id)
    relay.receive(.button(false, true, 1), from: id)
    events.removeAll()
    tap.beforeResume = {
      #expect(!target.active)
      #expect(sent == [.leave(0.5)])
      #expect(events.contains(.keyUp) && events.contains(.leftMouseUp))
    }
    tap.interrupted(.timeout)
    tap.interrupted(.timeout)
    #expect(tap.attempts == 0)
    await relay.pendingInterruption?.value
    #expect(tap.attempts == 1 && relay.receiving == nil)
    secure = true
    events.removeAll()
    relay.receive(.enter(0.5, .full), from: id)
    relay.receive(.key(12, true, 0, false), from: id)
    relay.receive(.move(24, 0), from: id)
    #expect(events == [.mouseMoved, .mouseMoved])
    relay.stop()
  }

  @Test func repeatedTimeoutRequiresManualRetry() async {
    let tap = TestLinkTap()
    let relay = InputRelay(tap: tap)
    var failures = [InputRelay.Failure]()
    relay.interrupted = { failures.append($0) }
    relay.configure(routes: [], hosts: [], mediaKeys: true)
    tap.interrupted(.timeout)
    await relay.pendingInterruption?.value
    tap.interrupted(.timeout)
    await relay.pendingInterruption?.value
    #expect(tap.attempts == 1 && failures == [.repeatedTimeout])
    relay.stop()
  }

  @Test func userStopWinsEvenIfRoutesChangeBeforeTheCallbackRuns() async {
    let tap = TestLinkTap()
    let relay = InputRelay(tap: tap)
    var failures = [InputRelay.Failure]()
    relay.interrupted = { failures.append($0) }
    relay.configure(routes: [], hosts: [], mediaKeys: true)
    tap.interrupted(.timeout)
    tap.interrupted(.user)
    tap.interrupted(.timeout)
    relay.configure(routes: [], hosts: [], mediaKeys: false)
    relay.configure(routes: [], hosts: [], mediaKeys: true)
    await relay.pendingInterruption?.value
    #expect(failures == [.user] && tap.attempts == 0 && !tap.installed)
    relay.stop()
  }

  @Test func stoppedOrReplacedTapCannotBeResumedByAQueuedTimeout() async {
    let tap = TestLinkTap()
    let relay = InputRelay(tap: tap)
    relay.interrupted = { _ in Issue.record("A stale timeout cannot block a replacement") }
    relay.configure(routes: [], hosts: [], mediaKeys: true)
    tap.interrupted(.timeout)
    let pending = relay.pendingInterruption
    relay.stop()
    relay.configure(routes: [], hosts: [], mediaKeys: true)
    await pending?.value
    #expect(tap.attempts == 0 && tap.installed)
    relay.stop()
  }

  @Test func deniedInstallationAndUnsuccessfulResumeBothFailClosed() async {
    let tap = TestLinkTap()
    let relay = InputRelay(tap: tap)
    var failures = [InputRelay.Failure]()
    relay.interrupted = { failures.append($0) }
    tap.canInstall = false
    relay.configure(routes: [], hosts: [], mediaKeys: true)
    #expect(failures == [.unavailable] && tap.attempts == 0)
    relay.stop()
    tap.canInstall = true
    tap.canResume = false
    relay.configure(routes: [], hosts: [], mediaKeys: true)
    tap.interrupted(.timeout)
    await relay.pendingInterruption?.value
    #expect(failures == [.unavailable, .unavailable] && tap.attempts == 1)
    relay.stop()
  }

  @Test func aStoppedHandlerTakesPriorityOverKeyboardOnlyWarnings() {
    var peer = TrustedPeer(id: UUID(), name: "Mini", receiving: false, enabled: true)
    peer.input = true
    let status = LinkMenuStatus.resolve(
      phase: .linked, paused: false, peers: [peer], online: [peer.id], controlling: nil,
      receiving: nil, localSecure: true, securePeers: [peer.id], inputBlocked: true)
    #expect(status.state == .paused)
    #expect(status.detail.contains("Connected to Mini"))
    #expect(status.detail.contains("Input paused"))
    #expect(status.toolTip?.contains("retry") == true)
  }
}
