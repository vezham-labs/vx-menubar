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
