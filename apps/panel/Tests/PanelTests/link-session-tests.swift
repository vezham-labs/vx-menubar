import DisplayKit
import Foundation
import Network
import Testing

@testable import LinkKit
@testable import Panel

@MainActor
private final class LocalKeys: PeerSecrets {
  private var keys = [UUID: Data]()
  func insert(_ data: Data, for id: UUID) { keys[id] = data }
  func read(_ id: UUID) throws -> Data { try #require(keys[id]) }
  func remove(_ id: UUID) { keys[id] = nil }
}

@MainActor
private func waitForLink(_ predicate: () -> Bool) async throws {
  for _ in 0..<120 {
    if predicate() { return }
    try await Task.sleep(for: .milliseconds(50))
  }
  try #require(predicate())
}

@Test @MainActor func twoMacsWithIndependentOutputs() async throws {
  let first = UUID()
  let second = UUID()
  var ports = [UUID: Channel]()
  let keys = [first: Channel.makeCode(), second: Channel.makeCode()]
  func makeMac(_ ids: [UUID], receiving: Bool) throws -> LinkModel {
    let store = TrustStore(secrets: LocalKeys(), metadata: nil) { _ in }
    for id in ids {
      let peer = TrustedPeer(
        id: id, name: id == first ? "Mini" : "Other Mac",
        receiving: receiving, edge: id == first ? .upper : .lower, enabled: true, input: false)
      try store.save(peer, secret: #require(keys[id]))
    }
    let pool = Connections(store: store) { peer, key, channel in
      if receiving {
        ports[peer.id] = channel
        try channel.listen(code: key, port: .any, loopback: true, invitation: false)
      } else {
        guard let port = ports[peer.id]?.listeningPort else { throw CancellationError() }
        try channel.connect(host: "127.0.0.1", code: key, port: port)
      }
    }
    return LinkModel(storage: store, pool: pool)
  }
  let mini = try makeMac([first], receiving: true)
  let secondMac = try makeMac([second], receiving: true)
  let air = try makeMac([first, second], receiving: false)
  defer {
    air.shutdown()
    mini.shutdown()
    secondMac.shutdown()
  }
  var dell = RemoteLevels(
    id: "panel", name: "Dell", brightness: 0.5, contrast: 0.6, volume: 0.35, muted: true)
  var output = RemoteLevels(id: "audio", name: "Sound", volume: 0.2, muted: false)
  var adjustments = 0
  mini.levels = { [dell, output] }
  mini.adjust = { id, control, value in
    adjustments += 1
    if id == "panel" { dell = dell.changing(control, to: value) }
    if id == "audio" { output = output.changing(control, to: value) }
  }
  let local = RemoteLevels(id: "panel", name: "Built-in", brightness: 0.7)
  secondMac.levels = { [local] }
  secondMac.adjust = { _, _, _ in Issue.record("Crossed devices") }
  mini.start()
  secondMac.start()
  try await waitForLink {
    ports[first]?.listeningPort != nil && ports[second]?.listeningPort != nil
  }
  air.start()
  try await waitForLink { air.remote[first] == [dell, output] && air.remote[second] == [local] }
  #expect(air.online == [first, second])
  #expect(air.availableInput.isEmpty)
  let mac = try #require(air.peers.first)
  air.setRemote(mac, dell, .brightness, 0.51)
  air.setRemote(mac, dell, .brightness, 0.55)
  air.setRemote(mac, dell, .contrast, 0.7)
  air.setRemote(mac, dell, .mute, 0)
  air.setRemote(mac, output, .volume, 0.4)
  air.setRemote(mac, output, .mute, 1)
  air.setRemote(mac, output, .brightness, 0.7)
  air.setRemote(mac, output, .mute, 0.5)
  air.setRemote(mac, output, .volume, .nan)
  try await waitForLink { adjustments >= 6 }
  #expect(adjustments == 6)
  #expect(dell.brightness == 0.55 && dell.contrast == 0.7 && dell.muted == false)
  #expect(dell.volume == 0.35 && output.volume == 0.4 && output.muted == true)
  #expect(air.remote[second] == [local])
  output = output.changing(.volume, to: 0.25)
  try await waitForLink { air.remote[first] == [dell, output] }
  air.setEnabled(mac, false)
  #expect(air.online == [second])
  #expect(air.remote[first] == nil)
  air.setRemote(mac, dell, .brightness, 1)
  let sleep = Notification.Name("sleep")
  let lock = Notification.Name("lock")
  air.session(lock, paused: true)
  air.session(sleep, paused: true)
  air.session(sleep, paused: false)
  #expect(air.online.isEmpty && air.state == .idle)
  air.session(lock, paused: false)
  try await waitForLink { air.remote[second] == [local] }
  #expect(air.online == [second])
  air.setEnabled(mac, true)
  try await waitForLink { air.remote[first] == [dell, output] }
  #expect(adjustments == 6)
  air.forget(mac)
  #expect(air.peers.map(\.id) == [second])
  #expect(air.online == [second])
}

@Test func automaticSplitAndManualSwap() throws {
  var mini = TrustedPeer(
    id: UUID(), name: "Mini", receiving: false, edge: .full, enabled: true, input: true)
  var second = TrustedPeer(
    id: UUID(), name: "Air", receiving: false,
    edge: Routes.suggestion([mini]), enabled: true, input: true)
  #expect(second.edge == .lower)
  mini = try #require(Routes.reassigning(second, among: [mini])?.first)
  #expect(mini.edge == .upper)
  second.edge = .upper
  #expect(Routes.reassigning(second, among: [mini, second])?.first?.edge == .lower)
  second.edge = .full
  #expect(Routes.reassigning(second, among: [mini]) == nil)
}

@Test func validateRemoteSnapshotsAndLargeFrames() throws {
  let many = (0..<12).map {
    RemoteLevels(id: String($0), name: "External Display \($0)", brightness: 0.6)
  }
  var bytes = try JSONEncoder().encode(Message.levels(many))
  bytes.append(10)
  #expect(bytes.count > 512)
  var buffer = FrameBuffer()
  #expect(try buffer.receive(bytes) == [.levels(many)])
  #expect(RemoteLevels.valid(many))
  #expect(!RemoteLevels.valid(many + many))
  #expect(!RemoteLevels.valid([RemoteLevels(id: "a", name: "Speaker", volume: 2)]))
}
