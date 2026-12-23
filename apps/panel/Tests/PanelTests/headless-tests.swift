import Foundation
import LinkKit
import Testing

@testable import Panel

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
  #expect(url.absoluteString == "vnc://lab-mac@lab.local")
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
  #expect(access.busy.isEmpty)
  access.update(peers: [peer], online: [], active: true)
  access.connect(peer.id)
  #expect(access.busy == [peer.id])
  access.update(peers: [peer], online: [], active: false)
  #expect(access.busy.isEmpty)
  access.connect(peer.id)
  #expect(access.busy.isEmpty)
  var disabled = peer
  disabled.enabled = false
  access.update(peers: [disabled], online: [], active: true)
  access.connect(peer.id)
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
