import CryptoKit
import Foundation
import SystemConfiguration

// Only the public OpenSSH ED25519 blob is shared, on an explicit action in Link.
struct HeadlessIdentity: Equatable, Sendable {
  let host: String
  let user: String
  let key: Data

  init?(host: String, user: String, key: Data) {
    let prefix = Data([0, 0, 0, 11]) + Data("ssh-ed25519".utf8) + Data([0, 0, 0, 32])
    guard HeadlessMac.valid(host: host, user: user),
      key.count == prefix.count + 32, key.starts(with: prefix)
    else { return nil }
    self.host = host
    self.user = user
    self.key = key
  }

  static func local() -> Self? {
    guard let name = SCDynamicStoreCopyLocalHostName(nil) as String?,
      let line = try? String(contentsOfFile: "/etc/ssh/ssh_host_ed25519_key.pub", encoding: .utf8)
    else { return nil }
    let parts = line.split(whereSeparator: \.isWhitespace)
    guard parts.count >= 2, parts[0] == "ssh-ed25519",
      let key = Data(base64Encoded: String(parts[1]))
    else { return nil }
    return Self(host: name.lowercased() + ".local", user: NSUserName(), key: key)
  }

  var fingerprint: String {
    "SHA256:"
      + Data(SHA256.hash(data: key)).base64EncodedString()
      .replacingOccurrences(of: "=", with: "")
  }
}

// A new connection gets its own public trust file. Never edit the user's SSH configuration.
final class HeadlessKnownHost: Sendable {
  let file: URL

  init(_ identity: HeadlessIdentity) throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(
      at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    file = root.appendingPathComponent("known_hosts")
    let line = "\(identity.host) ssh-ed25519 \(identity.key.base64EncodedString())\n"
    guard
      FileManager.default.createFile(
        atPath: file.path, contents: Data(line.utf8), attributes: [.posixPermissions: 0o600])
    else {
      try? FileManager.default.removeItem(at: root)
      throw HeadlessError.storage
    }
  }

  deinit { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
}
