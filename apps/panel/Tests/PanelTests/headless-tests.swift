import Foundation
import LinkKit
import Network
import Testing

@testable import Panel

private let exampleRoute = SharingRoute.ipv4(IPv4Address("192.0.2.1")!)
private let examplePin = "SHA256:" + String(repeating: "A", count: 43)
private let accepted =
  [
    "debug1: Server host key: ssh-ed25519 \(examplePin)",
    "debug1: Host 'lab.local' is known and matches the ED25519 host key.",
  ].joined(separator: "\r\n") + "\r\n"

@Test func headlessLoginSeparatesFileVaultFromOrdinarySSH() throws {
  let ready = accepted + "debug1: Authentications that can continue: publickey,password\r\n"
  let boot = accepted + "This system is locked. To unlock it, use a local\r\naccount.\r\n"
  #expect(try !LoginProbe.read(ready, pinned: examplePin).locked)
  #expect(try LoginProbe.read(boot, pinned: examplePin).locked)
  #expect(throws: HeadlessError.self) { try LoginProbe.read(boot, pinned: "changed") }
  #expect(throws: HeadlessError.self) { try LoginProbe.read("This system is locked.") }
  #expect(throws: HeadlessError.self) { try LoginProbe.read(accepted) }
  #expect(throws: HeadlessError.self) { try LoginProbe.read(boot + "Host key verification failed") }
}

@Test func headlessLoginRejectsUntrustedDestinationsAndArguments() throws {
  for host in [
    "-oProxyCommand.local", "bad.local/path", "lab.local\n", "127.0.0.1", "x.com", "x..local",
  ] {
    #expect(!HeadlessMac.valid(host: host, user: "test"))
  }
  for user in ["", "a@b", "root:pass", "a b", "-o"] {
    #expect(!HeadlessMac.valid(host: "lab.local", user: user))
  }
  let flags = try LoginSSH.arguments(host: "lab.local", user: "lab-mac", unlock: true)
  #expect(flags.contains("StrictHostKeyChecking=yes"))
  #expect(flags.contains("NumberOfPasswordPrompts=1"))
  #expect(flags.contains("-N"))
  #expect(flags.contains("PreferredAuthentications=keyboard-interactive,password"))
  #expect(!flags.contains("BatchMode=yes"))
  let probe = try LoginSSH.arguments(host: "lab.local", user: "lab-mac", unlock: false)
  #expect(probe.contains("PreferredAuthentications=none"))
  #expect(probe.contains("BatchMode=yes"))
}

@Test func headlessLoginBindsCredentialToPeerAndNeverIncludesItInURL() throws {
  let id = UUID()
  let mac = HeadlessMac(
    id: id, host: "lab.local", user: "lab-mac", fingerprint: examplePin, automatic: false)
  let url = try #require(mac.sharingURL)
  #expect(url.absoluteString == "vnc://lab-mac@lab.local?quality=adaptive&numVirtualDisplays=0")
  #expect(url.password == nil)
  #expect(
    mac.binding
      != HeadlessMac(
        id: UUID(), host: mac.host, user: mac.user, fingerprint: examplePin, automatic: true
      ).binding)
  #expect(
    mac.binding
      != HeadlessMac(
        id: id, host: mac.host, user: mac.user, fingerprint: "changed", automatic: true
      ).binding)
}

@Test @MainActor func headlessConnectionRequiresAnEnabledUnpausedPeer() throws {
  let suite = "panel.link.headless.tests." + UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  let peer = TrustedPeer(id: UUID(), name: "Test Mac", receiving: false, enabled: true)
  let mac = HeadlessMac(
    id: peer.id, host: "lab.local", user: "lab", fingerprint: examplePin, automatic: false)
  defaults.set(try JSONEncoder().encode([peer.id: mac]), forKey: "panel.link.headless")
  let access = HeadlessAccess(defaults: defaults)
  access.connect(peer.id)
  access.openScreenSharing(peer.id)
  #expect(access.busy.isEmpty)
  access.update(peers: [peer], online: [], active: true)
  access.openScreenSharing(peer.id)
  #expect(access.busy == [peer.id])
  access.cancel(peer.id)
  #expect(access.busy.isEmpty)
  access.connect(peer.id)
  #expect(access.busy == [peer.id])
  access.update(peers: [peer], online: [], active: false)
  #expect(access.busy.isEmpty)
  access.connect(peer.id)
  access.openScreenSharing(peer.id)
  #expect(access.busy.isEmpty)
  var disabled = peer
  disabled.enabled = false
  access.update(peers: [disabled], online: [], active: true)
  access.connect(peer.id)
  access.openScreenSharing(peer.id)
  #expect(access.busy.isEmpty)
  access.setAutomatic(peer.id, true)
  #expect(HeadlessAccess(defaults: defaults).saved[peer.id]?.automatic == true)
}

@Test func headlessLoginRejectsControlCharactersBeforeStorage() {
  let mac = HeadlessMac(
    id: UUID(), host: "lab.local", user: "lab", fingerprint: examplePin, automatic: true)
  for input in ["", "\n", "line\rbreak", "bad\0value", String(repeating: "x", count: 1024)] {
    #expect(throws: HeadlessError.self) { try LoginVault.save(Data(input.utf8), for: mac) }
  }
}

@Test @MainActor func headlessDiscoveryNeverWatchesArbitraryEndpoints() {
  for host in ["", "remote.example", "mini.local:2222", "_ssh._tcp.local", "127.0.0.1"] {
    #expect(HeadlessDiscovery(host: host, changed: {}) == nil)
  }
}

@Test @MainActor func headlessLateAddressGetsOneFinalCheck() async throws {
  for duringProbe in [false, true] {
    var time = ContinuousClock.now
    var pending = false
    var attempts = 0
    let result: Int? = try await HeadlessStartup.detect(
      consumeAnnouncement: {
        defer { pending = false }
        return pending
      },
      probe: {
        attempts += 1
        if attempts == 30 { return attempts }
        if duringProbe && attempts == 29 {
          pending = true
          time += .seconds(6)
        }
        throw HeadlessError.unavailable
      }, now: { time },
      sleep: { duration in
        time += duration
        if !duringProbe && attempts == 29 { pending = true }
      })
    #expect(result == 30)
  }
}

@Test @MainActor func headlessDiscoveryDoesNotExtendTheWatchIndefinitely() async {
  for repeated in [false, true] {
    var time = ContinuousClock.now
    var attempts = 0
    await #expect(throws: HeadlessError.unavailable) {
      let _: Int? = try await HeadlessStartup.detect(
        consumeAnnouncement: { repeated || attempts == 1 },
        probe: {
          attempts += 1
          if attempts > 30 { throw HeadlessError.identity }
          throw HeadlessError.unavailable
        }, now: { time }, sleep: { time += $0 })
    }
    #expect(attempts == (repeated ? 30 : 29))
  }
}

@Test @MainActor func headlessDiscoveryPreservesAnOutstandingChallengeAndTerminalReplies()
  async throws
{
  for failure: HeadlessError in [.identity, .prompt] {
    var attempts = 0
    await #expect(throws: failure) {
      let _: Int? = try await HeadlessStartup.detect(
        consumeAnnouncement: { true },
        probe: {
          attempts += 1
          throw failure
        }, sleep: { _ in })
    }
    #expect(attempts == 1)
  }
  var attempts = 0
  let normal: Int? = try await HeadlessStartup.detect(
    consumeAnnouncement: { true },
    probe: {
      attempts += 1
      return nil
    }, sleep: { _ in })
  #expect(normal == nil && attempts == 2)

  var time = ContinuousClock.now
  let challenge: String? = try await HeadlessStartup.detect(
    consumeAnnouncement: { true },
    probe: {
      time += .seconds(2)
      return "live"
    }, now: { time }, sleep: { _ in time += .seconds(119) })
  #expect(challenge == "live")
}

@Test @MainActor func headlessCancellationDiscardsPendingDiscovery() async {
  let task = Task { @MainActor in
    var attempts = 0
    do {
      let _: Int? = try await HeadlessStartup.detect(
        consumeAnnouncement: { true },
        probe: {
          attempts += 1
          withUnsafeCurrentTask { $0?.cancel() }
          return 1
        }, sleep: { _ in })
      Issue.record("Cancelled watch accepted a challenge")
    } catch {
      #expect(error is CancellationError)
    }
    return attempts
  }
  #expect(await task.value == 1)
}

@Test @MainActor func headlessStartupUsesDetectionAndWaitsThroughBoot() async throws {
  let boot = LoginProbe(fingerprint: examplePin, locked: true)
  let desktop = LoginProbe(fingerprint: examplePin, locked: false)
  var elapsed = Duration.zero
  let start = ContinuousClock.now
  var approvals = 0
  var checks = 0
  try await HeadlessStartup.waitForDesktop(
    detected: boot, fingerprint: examplePin,
    probe: { _ in
      #expect(approvals == 1)
      checks += 1
      if checks == 1 { throw HeadlessError.unavailable }
      return desktop
    },
    unlock: { approvals += 1 },
    ready: { elapsed >= .seconds(46) ? [exampleRoute] : [] },
    now: { start.advanced(by: elapsed) }, sleep: { elapsed += $0 })
  #expect(elapsed == .seconds(48))
  #expect(approvals == 1)
  #expect(checks == 2)
}

@Test @MainActor func headlessStartupHandlesAnotherClientWithoutResending() async throws {
  let boot = LoginProbe(fingerprint: examplePin, locked: true)
  let desktop = LoginProbe(fingerprint: examplePin, locked: false)
  var attempts = 0
  var elapsed = Duration.zero
  let start = ContinuousClock.now
  try await HeadlessStartup.waitForDesktop(
    detected: boot, fingerprint: examplePin, probe: { _ in desktop },
    unlock: {
      attempts += 1
      throw HeadlessError.unavailable
    }, ready: { elapsed >= .seconds(118) ? [exampleRoute] : [] },
    now: { start.advanced(by: elapsed) }, sleep: { elapsed += $0 })
  #expect(attempts == 1)
  #expect(elapsed == .seconds(118))
}

@Test @MainActor func headlessStartupTimesOutAfterTwoMinutes() async {
  let desktop = LoginProbe(fingerprint: examplePin, locked: false)
  let start = ContinuousClock.now
  for locked in [true, false] {
    var elapsed = Duration.zero
    var approvals = 0
    do {
      try await HeadlessStartup.waitForDesktop(
        detected: locked ? LoginProbe(fingerprint: examplePin, locked: true) : desktop,
        fingerprint: examplePin, probe: { _ in desktop }, unlock: { approvals += 1 },
        ready: { [] }, now: { start.advanced(by: elapsed) }, sleep: { elapsed += $0 })
      Issue.record("Opened before Screen Sharing was ready")
    } catch {
      #expect((error as? HeadlessError) == (locked ? .timeout : .sharing))
    }
    #expect(elapsed == .seconds(120))
    #expect(approvals == (locked ? 1 : 0))
  }
}

@Test @MainActor func headlessStartupRejectsChangedHostsAndCanceledApproval() async {
  let boot = LoginProbe(fingerprint: examplePin, locked: true)
  let other = LoginProbe(fingerprint: "changed", locked: false)
  for failure in [HeadlessError.identity, .approval, .password] {
    var checks = 0
    do {
      try await HeadlessStartup.waitForDesktop(
        detected: boot, fingerprint: examplePin, probe: { _ in other },
        unlock: { if failure != .identity { throw failure } },
        ready: {
          checks += 1
          return [exampleRoute]
        })
      Issue.record("Opened after a rejected login")
    } catch {
      #expect((error as? HeadlessError) == failure)
    }
    #expect(checks == (failure == .identity ? 1 : 0))
  }
}

@Test func headlessPasswordRequiresSameSessionBannerPinAndWaitingHelper() throws {
  let normal =
    accepted + "debug1: Authentications that can continue: keyboard-interactive,password\r\n"
  let locked = normal + "This system is locked. To unlock it, use a local account.\r\n"
  let prompt = "\nPANEL-ASKPASS-READY\n"
  #expect(try !LoginSSH.verifiedPrompt(normal + prompt, pin: examplePin).locked)
  #expect(try LoginSSH.verifiedPrompt(locked + prompt, pin: examplePin).locked)
  #expect(throws: HeadlessError.prompt) {
    try LoginSSH.verifiedPrompt(locked, pin: examplePin)
  }
  #expect(throws: HeadlessError.identity) {
    try LoginSSH.verifiedPrompt(locked + prompt, pin: "wrong")
  }
  #expect(throws: HeadlessError.prompt) {
    try LoginSSH.verifiedPrompt(locked + "Permission denied" + prompt, pin: examplePin)
  }
}

@Test func headlessSharingTypeUsesNativeOptionsOnEachRoute() throws {
  var mac = HeadlessMac(
    id: UUID(), host: "lab.local", user: "test", fingerprint: examplePin, automatic: true)
  let scoped = SharingRoute.ipv6(try #require(IPv6Address("fe80::1%lo0")))
  let binding = mac.binding
  #expect(mac.sharingMode == .standard)
  let expected: [(ScreenSharingMode, String)] = [
    (.standard, "?quality=adaptive&numVirtualDisplays=0"),
    (.highPerformance, "?quality=high&numVirtualDisplays=1"),
    (.askEveryTime, ""),
  ]
  for (mode, suffix) in expected {
    mac.preferredSharingMode = mode
    #expect(exampleRoute.url(for: mac)?.absoluteString == "vnc://test@lab.local" + suffix)
    #expect(scoped.url(for: mac)?.absoluteString == "vnc://test@[fe80::1%25lo0]" + suffix)
    #expect(mac.binding == binding)
  }
}

@Test @MainActor func headlessSharingTypePersistsPerMacWithoutChangingLogin() throws {
  let suite = "panel.link.sharing.tests." + UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  let first = HeadlessMac(
    id: UUID(), host: "lab.local", user: "lab", fingerprint: examplePin, automatic: true,
    lastSharingHost: "fe80::1%lo0")
  let second = HeadlessMac(
    id: UUID(), host: "work.local", user: "work", fingerprint: examplePin, automatic: false)
  let data = try JSONEncoder().encode([first.id: first, second.id: second])
  defaults.set(data, forKey: "panel.link.headless")
  let access = HeadlessAccess(defaults: defaults)
  for mode in [ScreenSharingMode.highPerformance, .askEveryTime, .standard] {
    access.setSharingMode(first.id, mode)
    let saved = HeadlessAccess(defaults: defaults).saved
    var expected = first
    expected.preferredSharingMode = mode
    #expect(saved[first.id] == expected)
    #expect(saved[second.id] == second)
  }
}

@Test func headlessScreenSharingUsesScopedIPv6OnlyForAnIPv6Route() throws {
  let mac = HeadlessMac(
    id: UUID(), host: "lab.local", user: "test", fingerprint: examplePin, automatic: true)
  let scoped = SharingRoute.ipv6(try #require(IPv6Address("fe80::1%lo0")))
  #expect(exampleRoute.url(for: mac) == mac.sharingURL)
  #expect(
    scoped.url(for: mac)?.absoluteString
      == "vnc://test@[fe80::1%25lo0]?quality=adaptive&numVirtualDisplays=0")
  let check = try LoginSSH.arguments(host: mac.host, user: mac.user, unlock: false, route: scoped)
  #expect(check.last == "fe80::1%lo0")
  #expect(check.contains("HostKeyAlias=lab.local"))
  #expect(check.contains("StrictHostKeyChecking=yes"))
  #expect(throws: HeadlessError.address) {
    try LoginSSH.arguments(host: mac.host, user: mac.user, unlock: true, route: scoped)
  }
}

@Test @MainActor func headlessManualSharingVerifiesScopedIPv6WhenIPv4Stalls() async throws {
  let scoped = SharingRoute.ipv6(try #require(IPv6Address("fe80::1%lo0")))
  var tried = [SharingRoute]()
  let result = try await HeadlessStartup.checkSharing(
    routes: [exampleRoute, scoped], fingerprint: examplePin,
    probe: { route in
      tried.append(route)
      if route == exampleRoute { throw HeadlessError.unavailable }
      return LoginProbe(fingerprint: examplePin, locked: false)
    })
  #expect(result == .verified(scoped))
  #expect(tried == [exampleRoute, scoped])
}

@Test @MainActor func headlessManualSharingSeparatesOfflineLockedAndUnverifiedHosts() async throws {
  let offline = try await HeadlessStartup.checkSharing(
    routes: [], fingerprint: examplePin,
    probe: { _ in
      Issue.record("No Screen Sharing response to verify")
      throw HeadlessError.unavailable
    })
  #expect(offline == .offline)
  let locked = try await HeadlessStartup.checkSharing(
    routes: [exampleRoute], fingerprint: examplePin,
    probe: { _ in LoginProbe(fingerprint: examplePin, locked: true) })
  #expect(locked == .locked)
  let noSSH = try await HeadlessStartup.checkSharing(
    routes: [exampleRoute], fingerprint: examplePin,
    probe: { _ in throw HeadlessError.unavailable })
  #expect(noSSH == .unverified)
}

@Test @MainActor func headlessManualSharingStopsOnChangedIdentity() async throws {
  let scoped = SharingRoute.ipv6(try #require(IPv6Address("fe80::1%lo0")))
  var tried = [SharingRoute]()
  do {
    _ = try await HeadlessStartup.checkSharing(
      routes: [exampleRoute, scoped], fingerprint: examplePin,
      probe: { route in
        tried.append(route)
        return LoginProbe(fingerprint: "changed", locked: false)
      })
    Issue.record("Allowed a manual fallback after a changed host key")
  } catch {
    #expect((error as? HeadlessError) == .identity)
  }
  #expect(tried == [exampleRoute])
}

@Test @MainActor func headlessScreenSharingVerifiesTheRespondingAddressWithinDeadline() async throws
{
  let desktop = LoginProbe(fingerprint: examplePin, locked: false)
  let alternate = SharingRoute.ipv6(try #require(IPv6Address("2001:db8::1")))
  var tried = [SharingRoute]()
  let selected = try await HeadlessStartup.waitForDesktop(
    detected: desktop, fingerprint: examplePin,
    probe: { route in
      tried.append(route)
      if route == exampleRoute { throw HeadlessError.unavailable }
      return desktop
    }, unlock: { Issue.record("Desktop was already running") },
    ready: { [exampleRoute, alternate] })
  #expect(selected == alternate)
  #expect(tried == [exampleRoute, alternate])
  let start = ContinuousClock.now
  var elapsed = Duration.zero
  do {
    try await HeadlessStartup.waitForDesktop(
      detected: desktop, fingerprint: examplePin,
      probe: { _ in
        elapsed += .seconds(2)
        return desktop
      },
      unlock: { Issue.record("Unexpected unlock") },
      ready: {
        elapsed = .seconds(119)
        return [alternate]
      },
      now: { start.advanced(by: elapsed) }, sleep: { elapsed += $0 })
    Issue.record("Launched Screen Sharing after the two-minute deadline")
  } catch {
    #expect((error as? HeadlessError) == .sharing)
  }
}

@Test func headlessReusesTheLastScreenSharingHostOnlyWhenItResponds() throws {
  var mac = HeadlessMac(
    id: UUID(), host: "lab.local", user: "test", fingerprint: examplePin, automatic: true)
  let scoped = SharingRoute.ipv6(try #require(IPv6Address("fe80::1%lo0")))
  let other = SharingRoute.ipv6(try #require(IPv6Address("2001:db8::2")))
  let available = [exampleRoute, scoped]
  #expect(SharingService.ordered(available, for: mac) == available)
  let originalBinding = mac.binding
  mac.lastSharingHost = scoped.sharingHost(for: mac)
  let restored = try JSONDecoder().decode(HeadlessMac.self, from: JSONEncoder().encode(mac))
  #expect(restored.binding == originalBinding)
  #expect(SharingService.ordered(available, for: restored) == [scoped, exampleRoute])
  #expect(SharingService.ordered([exampleRoute, other], for: restored) == [exampleRoute, other])
  #expect(SharingService.ordered([], for: restored).isEmpty)
  mac.lastSharingHost = exampleRoute.sharingHost(for: mac)
  #expect(mac.lastSharingHost == mac.host)
  #expect(SharingService.ordered([scoped, exampleRoute], for: mac) == available)
  mac.lastSharingHost = "other.local"
  #expect(SharingService.ordered(available, for: mac) == available)
}

@Test @MainActor func headlessPreferredIPv6StillRequiresTheSavedHostKey() async throws {
  let scoped = SharingRoute.ipv6(try #require(IPv6Address("fe80::1%lo0")))
  let mac = HeadlessMac(
    id: UUID(), host: "lab.local", user: "test", fingerprint: examplePin,
    automatic: true, lastSharingHost: scoped.address)
  var probes = [SharingRoute]()
  do {
    try await HeadlessStartup.waitForDesktop(
      detected: LoginProbe(fingerprint: examplePin, locked: false), fingerprint: examplePin,
      probe: { route in
        probes.append(route)
        return LoginProbe(fingerprint: "changed", locked: false)
      }, unlock: { Issue.record("Unexpected unlock") },
      ready: { SharingService.ordered([exampleRoute, scoped], for: mac) })
    Issue.record("Opened Screen Sharing on a changed host")
  } catch {
    #expect((error as? HeadlessError) == .identity)
  }
  #expect(probes == [scoped])
}

@Test @MainActor func headlessMissingBannerOffersRecoveryDuringDesktopWait() async throws {
  let desktop = LoginProbe(fingerprint: examplePin, locked: false)
  let start = ContinuousClock.now
  for locked in [false, true] {
    for delay in [Duration.zero, .seconds(118)] {
      var elapsed = Duration.zero
      var offers = [Duration]()
      var approvals = 0
      let selected = try await HeadlessStartup.waitForDesktop(
        detected: LoginProbe(fingerprint: examplePin, locked: locked), fingerprint: examplePin,
        probe: { _ in desktop }, unlock: { approvals += 1 },
        ready: { elapsed >= delay ? [exampleRoute] : [] },
        onUnconfirmed: { offers.append(elapsed) }, now: { start.advanced(by: elapsed) },
        sleep: { elapsed += $0 })
      #expect(selected == exampleRoute)
      #expect(approvals == (locked ? 1 : 0))
      #expect(offers == (!locked && delay > .zero ? [Duration.zero] : []))
      #expect(elapsed == delay)
    }
  }
}

@Test @MainActor func headlessChangedHostNeverOffersRecoveryDuringRetry() async {
  let desktop = LoginProbe(fingerprint: examplePin, locked: false)
  await #expect(throws: HeadlessError.identity) {
    try await HeadlessStartup.waitForDesktop(
      detected: desktop, fingerprint: examplePin,
      probe: { _ in LoginProbe(fingerprint: "changed", locked: false) },
      unlock: { Issue.record("Unexpected approval") }, ready: { [exampleRoute] },
      onUnconfirmed: { Issue.record("Untrusted route offered manual login") })
  }
}
