import Foundation
import Network
import Testing
import dnssd

@testable import LinkKit

@Test @MainActor func bonjourLabelsAreDistinctAndFitDNS() {
  let name = LinkDiscovery.invitation(String(repeating: "🖥️", count: 35))
  #expect(name.hasPrefix("pair-🖥️"))
  #expect(name.utf8.count <= 63)
  #expect(!LinkDiscovery.service(for: UUID()).hasPrefix("pair-"))
}

@Test @MainActor func invalidClientDoesNotConsumeReceiver() async throws {
  let receiver = Channel()
  let wrong = Channel()
  let controller = Channel()
  defer {
    receiver.stop()
    wrong.stop()
    controller.stop()
  }
  let secret = Channel.makeCode()
  try receiver.listen(code: secret, port: .any, loopback: true, invitation: false)
  for _ in 0..<60 where receiver.listeningPort == nil {
    try await Task.sleep(for: .milliseconds(50))
  }
  let port = try #require(receiver.listeningPort)
  var rejected = false
  wrong.onClose = { _ in rejected = true }
  try wrong.connect(host: "127.0.0.1", code: Channel.makeCode(), port: port)
  for _ in 0..<100 where !rejected { try await Task.sleep(for: .milliseconds(50)) }
  #expect(rejected)
  #expect(!receiver.ready)
  try controller.connect(host: "127.0.0.1", code: secret, port: port)
  for _ in 0..<100 where !receiver.ready { try await Task.sleep(for: .milliseconds(50)) }
  #expect(receiver.ready)
}

@Test func discoveryKeepsPolicyDenialUntilTheBrowserIsReady() {
  let denied = NWError.dns(DNSServiceErrorType(kDNSServiceErr_PolicyDenied))
  for state in [NWBrowser.State.waiting(denied), .failed(denied)] {
    #expect(LinkDiscovery.State(state, services: []) == .policyDenied)
    #expect(LinkDiscovery.State(state, services: ["pair-Stale"])?.invitations == [])
  }
  #expect(LinkDiscovery.State(.ready, services: []) == .ready([]))
  let services = ["pair-Mini", "link-private", "pair-Air", "pair-Mini"]
  #expect(LinkDiscovery.State(.ready, services: services) == .ready(["pair-Air", "pair-Mini"]))
}

@Test func discoveryDoesNotMistakeNetworkErrorsForPermissionDenials() {
  #expect(LinkDiscovery.State(.waiting(.posix(.ENETDOWN)), services: []) == .waiting)
  #expect(
    LinkDiscovery.State(.failed(.dns(DNSServiceErrorType(kDNSServiceErr_Unknown))), services: [])
      == .failed)
  #expect(LinkDiscovery.State(.cancelled, services: ["pair-Old"]) == nil)
  #expect(LinkDiscovery.State(.setup, services: []) == nil)
}
