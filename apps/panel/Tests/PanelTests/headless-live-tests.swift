import Foundation
import LinkKit
import LocalAuthentication
import Testing

@testable import Panel

// Explicit opt-in. Never use a real password. This exercises setup on a temporary
// peer against the selected Mac's public identity and live sharing service.
@Test(.enabled(if: ProcessInfo.processInfo.environment["PANEL_TEST_HEADLESS"] == "1"))
@MainActor func headlessLiveEnrollmentAndRemoval() async throws {
  let env = ProcessInfo.processInfo.environment
  let host = try #require(env["PANEL_TEST_HOST"])
  let user = try #require(env["PANEL_TEST_USER"])
  let data = try #require(Data(base64Encoded: env["PANEL_TEST_ED25519"] ?? ""))
  let details = try #require(HeadlessIdentity(host: host, user: user, key: data))
  let id = UUID()
  let suite = "panel.tests.headless." + id.uuidString
  let defaults = try #require(UserDefaults(suiteName: suite))
  let access = HeadlessAccess(defaults: defaults)
  let peer = TrustedPeer(id: id, name: "Disposable test Mac", receiving: false, enabled: true)
  defer {
    access.update(peers: [], online: [], active: false)
    try? LoginVault.remove(id)
    defaults.removePersistentDomain(forName: suite)
  }

  access.update(peers: [peer], online: [id], active: true)
  access.receive(details, from: id)
  #expect(access.offers[id] == details)
  let placeholder = Data(UUID().uuidString.utf8)
  try await access.save(
    id: id, confirmed: details, password: placeholder, automatic: false, mode: .standard)
  #expect(access.offers.isEmpty)
  let saved = try #require(HeadlessAccess(defaults: defaults).saved[id])
  #expect(try saved.checkedIdentity() == details)
  #expect(saved.sharingMode == .standard)
  #expect(!saved.automatic)
  let record = try #require(defaults.data(forKey: "panel.link.headless"))
  #expect(record.range(of: placeholder) == nil)
  #expect(record.range(of: Data(placeholder.base64EncodedString().utf8)) == nil)

  let context = LAContext()
  context.interactionNotAllowed = true
  defer { context.invalidate() }
  #expect(throws: HeadlessError.approval) { try LoginVault.unlock(saved, context: context) }
  try access.remove(id)
  #expect(HeadlessAccess(defaults: defaults).saved[id] == nil)
  #expect(throws: HeadlessError.storage) { try LoginVault.unlock(saved, context: context) }
}
