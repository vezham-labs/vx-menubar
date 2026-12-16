import AppKit
import DisplayKit
import Foundation
import Network
import Testing

@testable import LinkKit
@testable import Panel

@MainActor
final class LocalKeys: PeerSecrets {
  private var keys = [UUID: Data]()
  func insert(_ data: Data, for id: UUID) { keys[id] = data }
  func read(_ id: UUID) throws -> Data { try #require(keys[id]) }
  var rejectRemoval = false
  func remove(_ id: UUID) throws {
    if rejectRemoval { throw CancellationError() }
    keys[id] = nil
  }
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
        receiving: receiving, enabled: true)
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
  #expect(air.universal.isEmpty)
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

@Test(arguments: [false, true]) @MainActor
func expiredKeyKeepsReceiverReadyForManualRetry(saved: Bool) throws {
  let store = TrustStore(secrets: LocalKeys(), metadata: nil) { _ in }
  if saved {
    let peer = TrustedPeer(
      id: UUID(), name: "Saved Mac", receiving: true,
      enabled: false)
    try store.save(peer, secret: Channel.makeCode())
  }
  let link = LinkModel(storage: store)
  var attempts = [Channel]()
  link.listen = { channel, _, _ in attempts.append(channel) }
  link.start()
  defer { link.shutdown() }
  link.adding = true
  link.receiver = true
  link.invite()
  let original = link.code
  let interval = try #require(link.invitationInterval)
  #expect(interval.upperBound.timeIntervalSince(interval.lowerBound) == 120)
  #expect(link.state == .inviting && link.code.count == 24)
  let channel = try #require(attempts.first)
  channel.onClose("This pairing key expired.")
  #expect(attempts.count == 1)
  #expect(link.code.isEmpty && link.invitationInterval == nil)
  #expect(link.adding && link.receiver)
  #expect(link.invitationError == "This pairing key expired.")
  link.invite()
  #expect(attempts.count == 2)
  #expect(link.invitationError == nil && link.invitationInterval != nil)
  #expect(link.code.count == 24 && link.code != original)
  channel.onClose("Stale callback")
  #expect(link.state == .inviting)
  link.dismissInvitation()
  #expect(!link.receiver && link.code.isEmpty)
  #expect(link.invitationInterval == nil && link.invitationError == nil)
  #expect(link.adding != saved)
}

@Test @MainActor func authenticatedInvitationHidesKeyAndLockClearsIt() throws {
  let store = TrustStore(secrets: LocalKeys(), metadata: nil) { _ in }
  let link = LinkModel(storage: store)
  var listener: Channel?
  link.listen = { channel, _, _ in listener = channel }
  link.start()
  defer { link.shutdown() }
  link.invite()
  try #require(listener).onReady()
  #expect(link.invitationInterval == nil && link.code.isEmpty)
  #expect(link.state == .inviting)
  link.session(.init("locked"), paused: true)
  #expect(link.state == .idle && !link.receiver)
  #expect(link.invitationError == nil)
  link.invite()
  #expect(link.code.isEmpty)
}

@MainActor
private final class CheckRecorder: UniversalChecking {
  var calls = [(id: UUID, name: String, manual: Bool)]()
  var results = [@MainActor (UniversalStatus) -> Void]()
  var cancelled = Set<UUID>()
  var cancelledAll = false
  var secure = false

  func check(
    id: UUID, name: String, manual: Bool, completion: @escaping @MainActor (UniversalStatus) -> Void
  ) {
    calls.append((id, name, manual))
    results.append(completion)
  }

  func cancel(id: UUID) { cancelled.insert(id) }
  func cancelAll() { cancelledAll = true }
}

@Test @MainActor func checksOnlyInitiatingMacOnAuthenticatedConnections() throws {
  let control = CheckRecorder()
  let store = TrustStore(secrets: LocalKeys(), metadata: nil) { _ in }
  let mini = TrustedPeer(id: UUID(), name: "Mini", receiving: false, enabled: true)
  let host = TrustedPeer(id: UUID(), name: "Air", receiving: true, enabled: true)
  for mac in [mini, host] { try store.save(mac, secret: Channel.makeCode()) }
  let pool = Connections(store: store) { _, _, _ in }
  let link = LinkModel(
    storage: store, pool: pool, control: control, secureInput: { control.secure })
  link.start()
  defer { link.shutdown() }
  link.checkUniversal(mini)
  pool.status(host.id, true)
  link.checkUniversal(host)
  #expect(control.calls.isEmpty)
  pool.status(mini.id, true)
  pool.status(mini.id, true)
  link.checkUniversal(mini)
  try #require(control.calls.count == 1)
  #expect(control.calls.first?.id == mini.id && control.calls.first?.name == mini.name)
  #expect(control.calls.first?.manual == false)
  #expect(link.universal[mini.id] == .checking)
  control.results[0](.needsAccess)
  #expect(link.universal[mini.id] == .needsAccess)
  #expect(link.shares[mini.id] != nil && link.online.contains(mini.id))
  link.checkUniversal(mini)
  try #require(control.calls.count == 2 && control.calls.last?.manual == true)
  link.targetMac = mini.id
  link.setEnabled(mini, false)
  #expect(control.cancelled.contains(mini.id) && link.targetMac == nil)
  #expect(link.universal[mini.id] == nil && !link.online.contains(mini.id))
  link.setEnabled(mini, true)
  pool.status(mini.id, true)
  try #require(control.calls.count == 3 && control.calls.last?.manual == false)
  control.results[1](.needsAccess)
  #expect(link.universal[mini.id] == .checking)
  link.session(.init("lock"), paused: true)
  control.results[2](.needsAccess)
  #expect(control.cancelledAll && link.universal.isEmpty)
}

@Test @MainActor func unavailableOrAmbiguousPeerNeverTriggersAutomation() throws {
  let control = CheckRecorder()
  control.secure = true
  let store = TrustStore(secrets: LocalKeys(), metadata: nil) { _ in }
  let mini = TrustedPeer(id: UUID(), name: "Mini", receiving: false, enabled: true)
  let first = TrustedPeer(id: UUID(), name: "Air", receiving: false, enabled: true)
  let duplicate = TrustedPeer(id: UUID(), name: "AIR", receiving: false, enabled: true)
  for mac in [mini, first, duplicate] { try store.save(mac, secret: Channel.makeCode()) }
  let pool = Connections(store: store) { _, _, _ in }
  let link = LinkModel(
    storage: store, pool: pool, control: control, secureInput: { control.secure })
  link.start()
  defer { link.shutdown() }
  pool.status(mini.id, true)
  #expect(link.universal[mini.id] == .busy)
  control.secure = false
  link.recordingShortcut = { true }
  link.checkUniversal(mini)
  #expect(link.universal[mini.id] == .busy)
  link.recordingShortcut = { false }
  pool.status(first.id, true)
  #expect(link.universal[first.id] == .ambiguous)
  #expect(control.calls.isEmpty)
  link.checkUniversal(mini)
  #expect(control.calls.count == 1)
  link.forget(mini)
  #expect(control.cancelled.contains(mini.id) && link.universal[mini.id] == nil)
}

@Test @MainActor func mediaKeysTapOnlySubscribesToSystemEvents() {
  #expect(MediaKeyTap.eventMask == CGEventMask(NSEvent.EventTypeMask.systemDefined.rawValue))
}

@Test @MainActor func transferRequiresTwoPeopleToApproveAndDiesWithThePair() async throws {
  let id = UUID()
  var listener: Channel?
  let key = Channel.makeCode()
  func computer(receiving: Bool) throws -> LinkModel {
    let store = TrustStore(secrets: LocalKeys(), metadata: nil) { _ in }
    let peer = TrustedPeer(
      id: id, name: receiving ? "Air" : "Mini", receiving: receiving,
      enabled: true)
    try store.save(peer, secret: key)
    let pool = Connections(store: store) { _, key, channel in
      if receiving {
        listener = channel
        try channel.listen(code: key, port: .any, loopback: true, invitation: false)
      } else {
        guard let port = listener?.listeningPort else { throw CancellationError() }
        try channel.connect(host: "127.0.0.1", code: key, port: port)
      }
    }
    return LinkModel(storage: store, pool: pool)
  }
  let mini = try computer(receiving: true)
  let air = try computer(receiving: false)
  defer {
    mini.shutdown()
    air.shutdown()
  }
  mini.start()
  try await waitForLink { listener?.listeningPort != nil }
  air.start()
  try await waitForLink { mini.shares[id] != nil && air.shares[id] != nil }
  let sender = try #require(air.shares[id])
  let receiver = try #require(mini.shares[id])
  let item = SharedItem(kind: .file, name: "Example.bin", data: Data(repeating: 255, count: 123456))
  var reviews = 0
  air.presentTransfer = { reviews += 1 }
  sender.prepare(reviewAfterPicking: true) { item }
  try await waitForLink { sender.prepared != nil }
  #expect(reviews == 1)
  #expect(air.targetMac == id && air.attention == [id])
  #expect(receiver.offer == nil)
  sender.offerPrepared()
  try await waitForLink { receiver.phase == .pending }
  #expect(mini.attention == [id])
  #expect(receiver.receivedItem == nil)
  receiver.accept()
  try await waitForLink { receiver.phase == .received && sender.phase == .sent }
  #expect(receiver.receivedItem?.data == item.data)
  receiver.cancel()
  sender.cancel()
  receiver.prepare { SharedItem(kind: .text, name: "Note.txt", data: Data("Note".utf8)) }
  try await waitForLink { receiver.prepared != nil }
  receiver.offerPrepared()
  try await waitForLink { sender.phase == .pending }
  sender.cancel()
  try await waitForLink { receiver.phase == .cancelled }
  #expect(sender.receivedItem == nil)
  receiver.cancel()
  sender.prepare { item }
  try await waitForLink { sender.prepared != nil }
  #expect(reviews == 1)
  sender.offerPrepared()
  try await waitForLink { receiver.phase == .pending }
  air.session(.init("screen-locked"), paused: true)
  try await waitForLink { mini.shares.isEmpty && air.shares.isEmpty }
  #expect(air.targetMac == nil && air.attention.isEmpty && mini.attention.isEmpty)
  #expect(sender.ready && receiver.ready)
  #expect(sender.offer == nil && receiver.receivedItem == nil)
  receiver.accept()
  #expect(receiver.phase == .idle)
}

@Test @MainActor func timedOutShareReleasesPayloadAndIgnoresDelayedAccept() async throws {
  var messages: [TransferMessage] = []
  let sender = LinkShare(
    peer: "Mini", allowed: { true }, send: { messages.append($0) }, attention: { _ in })
  sender.prepare { SharedItem(kind: .text, name: "Note.txt", data: Data("Hello".utf8)) }
  try await waitForLink { sender.prepared != nil }
  sender.offerPrepared()
  let offer = try #require(sender.offer)
  #expect(messages == [.offer(offer)])
  sender.expire(now: .now + .seconds(121))
  sender.receive(.accept(offer.id))
  #expect(messages == [.offer(offer), .cancel(offer.id)])
  #expect(sender.ready && sender.receivedItem == nil)
}

@Test @MainActor func freshOfferClearsExpiredTransferMessage() throws {
  func offer(_ name: String) throws -> TransferMessage {
    var sender = Transfer()
    let message = sender.start(kind: .file, name: name, data: Data([1]))
    return try #require(message)
  }
  let receiver = LinkShare(
    peer: "Air", allowed: { true }, send: { _ in }, attention: { _ in })
  receiver.receive(try offer("First.txt"))
  receiver.expire(now: .now + .seconds(121))
  #expect(receiver.ready && receiver.message == "Transfer expired.")
  receiver.receive(try offer("Next.txt"))
  #expect(receiver.phase == .pending && receiver.offer?.name == "Next.txt")
  #expect(receiver.message.isEmpty)
}

@Test @MainActor func failedForgetStillDisablesTheMac() throws {
  let suite = "link.revoke." + UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  let keys = LocalKeys()
  let store = TrustStore(secrets: keys, metadata: nil) { _ in }
  let peer = TrustedPeer(
    id: UUID(), name: "Peer", receiving: false, enabled: true)
  try store.save(peer, secret: Channel.makeCode())
  let model = LinkModel(defaults: defaults, storage: store)
  keys.rejectRemoval = true
  model.forget(peer)
  #expect(!model.notice.isEmpty)
  let retained = try #require(model.peers.first)
  #expect(!retained.enabled && model.universal.isEmpty)
}

@Test @MainActor func pausingAllPreservesIndividualChoicesThroughRestart() throws {
  let suite = "link.pause." + UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  let store = TrustStore(secrets: LocalKeys(), metadata: nil) { _ in }
  let enabled = UUID()
  for id in [enabled, UUID()] {
    let peer = TrustedPeer(
      id: id, name: "Peer", receiving: false, enabled: id == enabled)
    try store.save(peer, secret: Channel.makeCode())
  }
  var attempts = [UUID]()
  let pool = Connections(store: store) { peer, _, _ in attempts.append(peer.id) }
  let first = LinkModel(defaults: defaults, storage: store, pool: pool)
  first.start()
  first.setPausedAll(true)
  first.shutdown()
  let second = LinkModel(defaults: defaults, storage: store, pool: pool)
  second.start()
  defer { second.shutdown() }
  #expect(second.pausedAll)
  #expect(attempts == [enabled])
  let lock = Notification.Name("Test Lock")
  second.session(lock, paused: true)
  second.setPausedAll(false)
  #expect(attempts == [enabled])
  second.session(lock, paused: false)
  #expect(attempts == [enabled, enabled])
}

@Test @MainActor func disconnectedOrLockedShareRefusesDrop() {
  let share = LinkShare(
    peer: "Other", allowed: { false }, send: { _ in Issue.record("No upload expected") },
    attention: { _ in })
  #expect(!share.prepare { SharedItem(kind: .file, name: "a", data: Data()) })
  share.disconnect()
  #expect(!share.prepare { SharedItem(kind: .file, name: "b", data: Data()) })
}
