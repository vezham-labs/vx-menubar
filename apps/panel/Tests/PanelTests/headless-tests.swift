import Foundation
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
