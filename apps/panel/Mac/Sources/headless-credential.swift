import CryptoKit
import Foundation
import LocalAuthentication
import Security

struct HeadlessMac: Codable, Equatable, Sendable {
  let id: UUID
  let host: String
  let user: String
  let fingerprint: String
  var automatic: Bool
  var lastSharingHost: String?
  var preferredSharingMode: ScreenSharingMode?
  var publicHostKey: Data?

  func checkedIdentity() throws -> HeadlessIdentity? {
    guard let key = publicHostKey else { return nil }
    guard let details = HeadlessIdentity(host: host, user: user, key: key),
      details.fingerprint == fingerprint
    else { throw HeadlessError.identity }
    return details
  }

  var sharingMode: ScreenSharingMode { preferredSharingMode ?? .standard }

  static func validHost(_ host: String) -> Bool {
    host.wholeMatch(of: /[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.local/) != nil
  }

  static func valid(host: String, user: String) -> Bool {
    validHost(host) && user.wholeMatch(of: /[a-zA-Z_][a-zA-Z0-9._-]{0,63}/) != nil
  }

  var binding: Data {
    Data("app.vezham.panel.headless/\(id.uuidString)/\(user)@\(host)/\(fingerprint)".utf8)
  }

  var sharingURL: URL? {
    guard Self.valid(host: host, user: user) else { return nil }
    var components = URLComponents()
    components.scheme = "vnc"
    components.user = user
    components.host = host
    components.queryItems = sharingMode.queryItems
    return components.url
  }
}

enum HeadlessError: LocalizedError {
  case address, unavailable, identity, storage, approval, prompt, password, timeout, sharing,
    unsupported
  var canSignInOnce: Bool {
    switch self {
    case .approval, .password, .prompt, .timeout, .sharing: true
    default: false
    }
  }

  var errorDescription: String? {
    switch self {
    case .address: "Enter a local hostname and the short account name on that Mac."
    case .unavailable: "Check Wi-Fi, Remote Login and the Mac’s local hostname."
    case .identity:
      "The Mac’s identity couldn’t be verified. Compare the fingerprint on both Macs before setting up again."
    case .storage: "Keychain couldn’t access this login. Set up Headless Access again."
    case .approval: "Approval canceled. Choose Retry to try again."
    case .prompt:
      "The FileVault request expired. Retry or sign in once with the remote Mac’s password."
    case .password: "The Mac is still locked. Check the saved password before retrying."
    case .timeout: "The Mac hasn’t finished starting. Connect again when it’s available."
    case .sharing: "Check that Screen Sharing is enabled for this account."
    case .unsupported: "Saving a login requires a Mac with Secure Enclave."
    }
  }
}

// vx-bot/NOTE: A Link pairing never grants login access. A separate Keychain record
// holds ciphertext and a wrapped Secure Enclave key. Only the private operation prompts.
enum LoginVault {
  private struct Envelope: Codable {
    let enclave: Data
    let sender: Data
    let box: Data
  }

  private static func query(_ id: UUID) -> [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "app.vezham.panel.link.headless",
      kSecAttrAccount as String: id.uuidString,
      kSecAttrSynchronizable as String: false,
    ]
  }

  private static func derive(_ secret: SharedSecret, _ mac: HeadlessMac) -> SymmetricKey {
    secret.hkdfDerivedSymmetricKey(
      using: SHA256.self, salt: mac.binding, sharedInfo: Data("FileVault".utf8), outputByteCount: 32
    )
  }

  static func validate(_ password: Data) throws {
    guard !password.isEmpty, password.count < 1024, !password.contains(0),
      !password.contains(10), !password.contains(13)
    else { throw HeadlessError.password }
  }

  static func save(_ password: Data, for mac: HeadlessMac) throws {
    try validate(password)
    _ = try mac.checkedIdentity()
    guard SecureEnclave.isAvailable,
      let acl = SecAccessControlCreateWithFlags(
        nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, [.privateKeyUsage, .userPresence], nil)
    else { throw HeadlessError.unsupported }
    let recipient = try SecureEnclave.P256.KeyAgreement.PrivateKey(accessControl: acl)
    let sender = P256.KeyAgreement.PrivateKey()
    let secret = try sender.sharedSecretFromKeyAgreement(with: recipient.publicKey)
    let box = try AES.GCM.seal(password, using: derive(secret, mac), authenticating: mac.binding)
    guard let bytes = box.combined else { throw HeadlessError.storage }
    let envelope = Envelope(
      enclave: recipient.dataRepresentation, sender: sender.publicKey.x963Representation, box: bytes
    )
    let data = try JSONEncoder().encode(envelope)
    let base = query(mac.id)
    let update: [String: Any] = [
      kSecValueData as String: data,
      kSecAttrLabel as String: "Panel Link · \(mac.host)",
    ]
    var item = base
    item.merge(update) { _, new in new }
    var status = SecItemAdd(item as CFDictionary, nil)
    if status == errSecDuplicateItem {
      status = SecItemUpdate(base as CFDictionary, update as CFDictionary)
    }
    guard status == errSecSuccess else { throw HeadlessError.storage }
  }

  static func unlock(_ mac: HeadlessMac, context: LAContext) throws -> Data {
    var item = query(mac.id)
    item[kSecReturnData as String] = true
    item[kSecMatchLimit as String] = kSecMatchLimitOne
    var record: CFTypeRef?
    guard SecItemCopyMatching(item as CFDictionary, &record) == errSecSuccess,
      let data = record as? Data,
      let envelope = try? JSONDecoder().decode(Envelope.self, from: data)
    else { throw HeadlessError.storage }
    let recipient = try SecureEnclave.P256.KeyAgreement.PrivateKey(
      dataRepresentation: envelope.enclave, authenticationContext: context)
    let sender = try P256.KeyAgreement.PublicKey(x963Representation: envelope.sender)
    let box = try AES.GCM.SealedBox(combined: envelope.box)
    let secret: SharedSecret
    do { secret = try recipient.sharedSecretFromKeyAgreement(with: sender) } catch {
      throw HeadlessError.approval
    }
    return try AES.GCM.open(box, using: derive(secret, mac), authenticating: mac.binding)
  }

  static func remove(_ id: UUID) throws {
    let status = SecItemDelete(query(id) as CFDictionary)
    guard status == errSecSuccess || status == errSecItemNotFound else {
      throw HeadlessError.storage
    }
  }
}
