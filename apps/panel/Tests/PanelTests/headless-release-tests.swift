import Foundation
import LinkKit
import Testing

@testable import Panel

private func fixture(_ host: String = "lab.local") throws -> HeadlessIdentity {
  let key =
    Data([0, 0, 0, 11]) + Data("ssh-ed25519".utf8) + Data([0, 0, 0, 32])
    + Data(repeating: 1, count: 32)
  return try #require(HeadlessIdentity(host: host, user: "test", key: key))
}

@Test func headlessSetupRejectsMalformedPublicDetails() throws {
  let details = try fixture()
  #expect(details.fingerprint.count == 50)
  let message = Message.headlessSetup(
    host: details.host, user: details.user, publicKey: details.key)
  let wire = try JSONEncoder().encode(message)
  #expect(try JSONDecoder().decode(Message.self, from: wire) == message)
  for key in [Data(), details.key.dropLast(), details.key + [10], Data(repeating: 0, count: 51)] {
    #expect(HeadlessIdentity(host: details.host, user: details.user, key: key) == nil)
  }
  #expect(
    HeadlessIdentity(host: "-oProxyCommand.local", user: details.user, key: details.key) == nil)
  #expect(HeadlessIdentity(host: details.host, user: "bob\nalice", key: details.key) == nil)
  var mac = HeadlessMac(
    id: UUID(), host: details.host, user: details.user,
    fingerprint: details.fingerprint, automatic: false, publicHostKey: details.key)
  #expect(try mac.checkedIdentity() == details)
  mac.publicHostKey?[50] = 2
  #expect(throws: HeadlessError.identity) { try mac.checkedIdentity() }
}

@Test func headlessTrustFileIsPrivateAndShortLived() throws {
  let details = try fixture()
  let path: URL
  do {
    let item = try HeadlessKnownHost(details)
    path = item.file
    let attrs = try FileManager.default.attributesOfItem(atPath: path.path)
    let dir = try FileManager.default.attributesOfItem(
      atPath: path.deletingLastPathComponent().path)
    #expect(attrs[.posixPermissions] as? Int == 0o600)
    #expect(dir[.posixPermissions] as? Int == 0o700)
    #expect(
      try String(contentsOf: path, encoding: .utf8)
        == "lab.local ssh-ed25519 \(details.key.base64EncodedString())\n")
    withExtendedLifetime(item) {}
  }
  #expect(!FileManager.default.fileExists(atPath: path.deletingLastPathComponent().path))
}

@Test @MainActor func headlessOffersRequireActivePeersAndExpireWithoutSaving() async throws {
  let suite = "panel.tests." + UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  let access = HeadlessAccess(defaults: defaults)
  let a = TrustedPeer(id: UUID(), name: "A", receiving: false, enabled: true)
  let b = TrustedPeer(id: UUID(), name: "B", receiving: false, enabled: true)
  let first = try fixture()
  let second = try fixture("studio.local")
  access.receive(first, from: a.id)
  #expect(access.offers.isEmpty)
  access.update(peers: [a, b], online: [a.id], active: true)
  access.receive(first, from: a.id)
  access.receive(second, from: b.id)
  #expect(access.offers == [a.id: first])
  access.update(peers: [a, b], online: [a.id, b.id], active: true)
  access.receive(second, from: b.id)
  access.update(peers: [a, b], online: [b.id], active: true)
  #expect(access.offers == [b.id: second])
  await #expect(throws: HeadlessError.identity) {
    try await access.save(
      id: b.id, confirmed: first, password: Data([65]), automatic: true, mode: .standard)
  }
  access.receive(second, from: b.id, lifetime: .zero)
  for _ in 0..<50 where !access.offers.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
  #expect(access.offers.isEmpty)
  access.receive(second, from: b.id)
  access.update(peers: [a, b], online: [b.id], active: false)
  #expect(access.offers.isEmpty)
  #expect(access.saved.isEmpty)
  #expect(access.busy.isEmpty)
  #expect(defaults.data(forKey: "panel.link.headless") == nil)
}

@Test func headlessManualRetryRequiresExplicitLivePromptAndTheOriginalPin() throws {
  let pin = try fixture().fingerprint
  let normal = """
    debug1: Server host key: ssh-ed25519 \(pin)
    debug1: Host 'lab.local' is known and matches the ED25519 host key.
    debug1: Authentications that can continue: keyboard-interactive,password
    """
  let ready = normal + "\nPANEL-ASKPASS-READY\n"
  #expect(try !LoginSSH.verifiedPrompt(ready, pin: pin, manual: true).locked)
  #expect(throws: HeadlessError.prompt) {
    try LoginSSH.verifiedPrompt(normal, pin: pin, manual: true)
  }
  #expect(throws: HeadlessError.identity) {
    try LoginSSH.verifiedPrompt(ready, pin: "changed", manual: true)
  }
  #expect(throws: HeadlessError.prompt) {
    try LoginSSH.verifiedPrompt(ready + "Permission denied", pin: pin, manual: true)
  }
  #expect(!HeadlessError.identity.canSignInOnce)
  #expect(!HeadlessError.storage.canSignInOnce)
  #expect(HeadlessError.prompt.canSignInOnce)
}

@Test @MainActor func headlessExpiredApprovalNeverFallsThroughToSharing() async throws {
  let pin = try fixture().fingerprint
  var attempts = 0
  await #expect(throws: HeadlessError.prompt) {
    try await HeadlessStartup.waitForDesktop(
      detected: LoginProbe(fingerprint: pin, locked: true), fingerprint: pin,
      probe: { _ in throw HeadlessError.identity },
      unlock: {
        attempts += 1
        throw HeadlessError.prompt
      },
      ready: {
        Issue.record("Stale challenge opened Screen Sharing")
        return []
      })
  }
  #expect(attempts == 1)
}

@Test @MainActor func headlessNetworkChangesRespectPauseAndCancellation() throws {
  let suite = "panel.tests." + UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  let peer = TrustedPeer(id: UUID(), name: "A", receiving: false, enabled: true)
  let details = try fixture()
  let mac = HeadlessMac(
    id: peer.id, host: details.host, user: details.user,
    fingerprint: details.fingerprint, automatic: true, publicHostKey: details.key)
  defaults.set(try JSONEncoder().encode([peer.id: mac]), forKey: "panel.link.headless")
  let access = HeadlessAccess(defaults: defaults)
  access.update(peers: [peer], online: [], active: true)
  access.networkChanged(false)
  #expect(access.messages[peer.id] != nil)
  access.networkChanged(true)
  #expect(access.messages.isEmpty)
  access.signInOnce(peer.id, password: Data([65]))
  #expect(access.busy.isEmpty)
  access.connect(peer.id)
  access.cancel(peer.id)
  access.networkChanged(false)
  access.networkChanged(true)
  #expect(access.messages.isEmpty)
  access.update(peers: [], online: [], active: false)
  access.networkChanged(true)
  #expect(access.busy.isEmpty)
  #expect(access.saved[peer.id] == mac)
}

@Test @MainActor func headlessNetworkLossAndReconnectionAreOrderIndependent() throws {
  let suite = "panel.tests." + UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  let peer = TrustedPeer(id: UUID(), name: "A", receiving: false, enabled: true)
  let details = try fixture()
  let mac = HeadlessMac(
    id: peer.id, host: details.host, user: details.user,
    fingerprint: details.fingerprint, automatic: true, publicHostKey: details.key)
  defaults.set(try JSONEncoder().encode([peer.id: mac]), forKey: "panel.link.headless")
  for networkFirst in [true, false] {
    for networkRecoversFirst in [true, false] {
      let access = HeadlessAccess(defaults: defaults)
      access.update(peers: [peer], online: [peer.id], active: true)
      if networkFirst { access.networkChanged(false) }
      access.update(peers: [peer], online: [], active: true)
      if !networkFirst { access.networkChanged(false) }
      #expect(access.messages[peer.id] == "Waiting for the local network…")
      #expect(access.busy.isEmpty)
      if networkRecoversFirst { access.networkChanged(true) }
      access.update(peers: [peer], online: [peer.id], active: true)
      if !networkRecoversFirst { access.networkChanged(true) }
      #expect(access.messages.isEmpty)
      #expect(access.busy.isEmpty)
      #expect(access.recovery.isEmpty)
      access.update(peers: [], online: [], active: false)
    }
  }
}
