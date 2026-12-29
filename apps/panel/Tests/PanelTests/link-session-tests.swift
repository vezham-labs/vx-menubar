import AppKit
import Combine
import DisplayKit
import Foundation
import Network
import Testing
import UniformTypeIdentifiers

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
private func waitForLink(
  sourceLocation: SourceLocation = #_sourceLocation, _ predicate: () -> Bool
) async throws {
  for _ in 0..<120 {
    if predicate() { return }
    try await Task.sleep(for: .milliseconds(50))
  }
  try #require(predicate(), sourceLocation: sourceLocation)
}

@Test @MainActor func startupRequiresAnUnlockedConsoleDesktop() {
  var snapshot: [String: Any] = [
    kCGSessionOnConsoleKey as String: true, kCGSessionLoginDoneKey as String: true,
  ]
  #expect(!LinkModel.desktopAvailable(nil, loginWindowActive: false))
  #expect(!LinkModel.desktopAvailable([:], loginWindowActive: false))
  #expect(LinkModel.desktopAvailable(snapshot, loginWindowActive: false))
  #expect(!LinkModel.desktopAvailable(snapshot, loginWindowActive: true))
  snapshot["CGSSessionScreenIsLocked"] = true
  #expect(!LinkModel.desktopAvailable(snapshot, loginWindowActive: false))
  snapshot["CGSSessionScreenIsLocked"] = "unknown"
  #expect(!LinkModel.desktopAvailable(snapshot, loginWindowActive: false))
  snapshot["CGSSessionScreenIsLocked"] = false
  #expect(LinkModel.desktopAvailable(snapshot, loginWindowActive: false))
  snapshot[kCGSessionLoginDoneKey as String] = false
  #expect(!LinkModel.desktopAvailable(snapshot, loginWindowActive: false))
  snapshot[kCGSessionLoginDoneKey as String] = true
  snapshot[kCGSessionOnConsoleKey as String] = false
  #expect(!LinkModel.desktopAvailable(snapshot, loginWindowActive: false))
}

@Test(arguments: ["unlock", "sleep", "manual", "quit"]) @MainActor
func relaunchWhileLockedDefersSavedPeersUntilDesktopReturns(_ event: String) async throws {
  let suite = "link.relaunch." + UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  let store = TrustStore(secrets: LocalKeys(), metadata: nil) { _ in }
  let peer = TrustedPeer(id: UUID(), name: "Air", receiving: true, enabled: true)
  try store.save(peer, secret: Channel.makeCode())
  var attempts = 0
  let pool = Connections(store: store) { _, _, _ in attempts += 1 }
  let link = LinkModel(defaults: defaults, storage: store, pool: pool)
  var checks = 0
  defer { link.shutdown() }
  link.start {
    checks += 1
    return checks > 1
  }
  link.retry(peer)
  link.invite()
  #expect(attempts == 0 && link.state == .idle && link.code.isEmpty)
  let sleep = NSWorkspace.willSleepNotification
  if event == "sleep" { link.session(sleep, paused: true) }
  if event == "manual" { link.setPausedAll(true) }
  if event == "quit" { link.shutdown() }
  if event == "quit" {
    try await Task.sleep(for: .milliseconds(1200))
    #expect(attempts == 0 && checks == 1)
    return
  }
  try await waitForLink { checks > 1 }
  if event != "unlock" {
    #expect(attempts == 0 && link.state == .idle)
    if event == "sleep" { link.session(sleep, paused: false) }
    if event == "manual" { link.setPausedAll(false) }
  }
  try await waitForLink { attempts == 1 }
  #expect(link.state == .receiving && link.peers.map(\.id) == [peer.id])
}

@Test(arguments: ["connect", "idle", "handoff", "offer", "adjust"]) @MainActor
func desktopLossWithoutLockNotification(_ event: String) async throws {
  let suite = "link.desktop." + UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  let store = TrustStore(secrets: LocalKeys(), metadata: nil) { _ in }
  let peer = TrustedPeer(id: UUID(), name: "Air", receiving: true, enabled: true)
  try store.save(peer, secret: Channel.makeCode())
  var opens = 0
  let pool = Connections(store: store) { _, _, _ in opens += 1 }
  let link = LinkModel(defaults: defaults, storage: store, pool: pool, secureInput: { false })
  @MainActor final class Desktop {
    var available = true
  }
  let desktop = Desktop()
  var writes = 0
  link.levels = { [RemoteLevels(id: "panel", name: "Display", brightness: 0.5)] }
  link.adjust = { _, _, _ in writes += 1 }
  link.start { desktop.available }
  defer { link.shutdown() }
  try #require(opens == 1)
  if event == "connect" { desktop.available = false }
  pool.status(peer.id, true)
  let share = link.shares[peer.id]
  if event != "connect" { try #require(share?.canPrepare == true) }

  if event == "idle" {
    var sender = Transfer()
    let request = sender.start(kind: .file, name: "Ready.txt", data: Data([1]))
    let item = try #require(request)
    pool.message(peer.id, .transfer(item))
    share?.accept()
    pool.message(peer.id, .transfer(.chunk(item.id, 0, Data([1]))))
    try #require(share?.canPublish() == true)
  }
  let receipt = share?.canPublish

  // vx-bot/NOTE: The login window can take over with no usable lock notification.
  desktop.available = false
  switch event {
  case "idle":
    #expect(receipt?() == false)
    try await waitForLink { link.online.isEmpty }
  case "handoff":
    pool.message(peer.id, .enter(0.5, .full))
  case "offer":
    var sender = Transfer()
    let request = sender.start(kind: .file, name: "Check.txt", data: Data([1]))
    pool.message(peer.id, .transfer(try #require(request)))
  case "adjust":
    pool.message(peer.id, .adjust("panel", Control.brightness.rawValue, 0.2))
  default: break
  }
  #expect(writes == 0)
  #expect(share?.canPrepare != true && share?.offer == nil)
  try #require(link.online.isEmpty && link.shares.isEmpty && link.attention.isEmpty)
  #expect(link.state == .idle)
  link.retry(peer)
  #expect(opens == 1)
  desktop.available = true
  try await waitForLink { opens == 2 }
  pool.status(peer.id, true)
  #expect(link.online == [peer.id] && link.shares[peer.id]?.canPrepare == true)
  #expect(share?.canPrepare != true && receipt?() != true)
}

@Test(arguments: [false, true]) @MainActor
func twoMacsWithIndependentOutputs(miniStartsLocked: Bool) async throws {
  let suite = "link.outputs." + UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  let first = UUID()
  let second = UUID()
  var ports = [UUID: Channel]()
  @MainActor final class Startup {
    var unlocked = false
    var miniAttempts = 0
    var secondAttempts = 0
  }
  let startup = Startup()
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
        if peer.id == first { startup.miniAttempts += 1 }
        if peer.id == second { startup.secondAttempts += 1 }
        guard let port = ports[peer.id]?.listeningPort else { throw CancellationError() }
        try channel.connect(host: "127.0.0.1", code: key, port: port)
      }
    }
    return LinkModel(defaults: defaults, storage: store, pool: pool)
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
  mini.start(desktopReady: { !miniStartsLocked || startup.unlocked })
  secondMac.start(desktopReady: { true })
  try await waitForLink {
    (miniStartsLocked || ports[first]?.listeningPort != nil) && ports[second]?.listeningPort != nil
  }
  air.start(desktopReady: { true })
  if miniStartsLocked {
    // vx-bot/NOTE: Let the first automatic retry fail before the receiver gets a desktop.
    try await waitForLink { startup.miniAttempts >= 2 && air.remote[second] == [local] }
    #expect(ports[first] == nil && air.online == [second] && air.remote[first] == nil)
    startup.unlocked = true
  }
  try await waitForLink { air.remote[first] == [dell, output] && air.remote[second] == [local] }
  if miniStartsLocked { #expect(startup.miniAttempts >= 3) }
  #expect(startup.secondAttempts == 1)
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
  output = output.changing(.volume, to: 0.3)
  try await waitForLink { air.remote[first] == [dell, output] }

  // Lock only the receiving mini. The second route must stay online through recovery.
  let lock = Notification.Name("lock")
  var otherDropped = false
  let observation = air.$online.sink { if !$0.contains(second) { otherDropped = true } }
  mini.session(lock, paused: true)
  try await waitForLink { air.online == [second] && air.remote[first] == nil }
  #expect(air.remote[second] == [local])
  output = output.changing(.volume, to: 0.25)
  // vx-bot/NOTE: The unlock notification can precede the console desktop.
  if miniStartsLocked { startup.unlocked = false }
  let closedChannel = ports[first]
  let attemptsBeforeWake = startup.miniAttempts
  mini.session(lock, paused: false)
  if miniStartsLocked {
    #expect(mini.state == .idle)
    #expect(ports[first] === closedChannel)
    try await waitForLink {
      air.online.contains(first)
        || (ports[first] === closedChannel && startup.miniAttempts > attemptsBeforeWake)
    }
    #expect(air.online == [second] && air.remote[first] == nil)
    startup.unlocked = true
  }
  try await waitForLink { air.online == [first, second] && air.remote[first] == [dell, output] }
  observation.cancel()
  #expect(!otherDropped)
  #expect(air.remote[second] == [local])
  air.setEnabled(mac, false)
  #expect(air.online == [second])
  #expect(air.remote[first] == nil)
  air.setRemote(mac, dell, .brightness, 1)
  let sleep = Notification.Name("sleep")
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
  link.start(desktopReady: { true })
  defer { link.shutdown() }
  link.adding = true
  link.receiver = true
  link.allowInput = true
  link.invite()
  let original = link.code
  let interval = try #require(link.invitationInterval)
  #expect(interval.upperBound.timeIntervalSince(interval.lowerBound) == 120)
  #expect(link.state == .inviting && link.code.count == 24)
  let channel = try #require(attempts.first)
  channel.onClose("This pairing key expired.")
  #expect(attempts.count == 1)
  #expect(link.code.isEmpty && link.invitationInterval == nil)
  #expect(link.adding && link.receiver && link.allowInput)
  #expect(link.invitationError == "This pairing key expired.")
  link.invite()
  #expect(attempts.count == 2)
  #expect(link.invitationError == nil && link.invitationInterval != nil)
  #expect(link.code.count == 24 && link.code != original)
  channel.onClose("Stale callback")
  #expect(link.state == .inviting)
  link.dismissInvitation()
  #expect(!link.receiver && link.code.isEmpty && !link.allowInput)
  #expect(link.invitationInterval == nil && link.invitationError == nil)
  #expect(link.adding != saved)
}

@Test @MainActor func authenticatedInvitationHidesKeyAndLockClearsIt() throws {
  let store = TrustStore(secrets: LocalKeys(), metadata: nil) { _ in }
  let link = LinkModel(storage: store)
  var listener: Channel?
  link.listen = { channel, _, _ in listener = channel }
  link.start(desktopReady: { true })
  defer { link.shutdown() }
  link.receiver = true
  link.allowInput = true
  link.invite()
  try #require(listener).onReady()
  #expect(link.invitationInterval == nil && link.code.isEmpty)
  #expect(link.state == .inviting)
  link.session(.init("locked"), paused: true)
  #expect(link.state == .idle && !link.receiver && !link.allowInput)
  #expect(link.invitationError == nil)
  link.invite()
  #expect(link.code.isEmpty)
}

@Test @MainActor func eachDirectionNeedsLocalOptInAndSurvivesRelaunch() throws {
  let suite = "link.directions." + UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  let store = TrustStore(secrets: LocalKeys(), metadata: nil) { _ in }
  let mini = TrustedPeer(id: UUID(), name: "Mini", receiving: false, enabled: true)
  let other = TrustedPeer(id: UUID(), name: "Other", receiving: true, enabled: true)
  for peer in [mini, other] { try store.save(peer, secret: Channel.makeCode()) }
  let model = LinkModel(defaults: defaults, storage: store)
  #expect(!model.allowInput && model.reverseInput.isEmpty)
  #expect(model.peers.allSatisfy { !$0.input })
  model.allowInput = true
  model.receiver = true
  #expect(!model.allowInput)
  model.allowInput = true
  model.receiver = false
  #expect(!model.allowInput)
  model.setInput(mini, true)
  model.setInput(other, true)
  let source = try #require(model.peers.first)
  let destination = try #require(model.peers.last)
  #expect(source.sendsInput(model.reverseInput) && !source.acceptsInput(model.reverseInput))
  #expect(
    destination.acceptsInput(model.reverseInput) && !destination.sendsInput(model.reverseInput))
  model.setReverseInput(mini, true)
  model.setEdge(other, .top)
  model.setReverseInput(other, true)
  let relaunched = LinkModel(defaults: defaults, storage: store)
  #expect(relaunched.reverseInput == [mini.id, other.id])
  #expect(relaunched.peers.last?.edge == .top)
  #expect(relaunched.peers.allSatisfy { $0.input })
  #expect(store.peers.allSatisfy { !$0.input && $0.edge == .full })
  relaunched.setInput(mini, false)
  let updated = try #require(relaunched.peers.first { $0.id == mini.id })
  #expect(!updated.sendsInput(relaunched.reverseInput))
  #expect(updated.acceptsInput(relaunched.reverseInput))
  relaunched.forget(mini)
  #expect(relaunched.reverseInput == [other.id])
  try store.save(mini, secret: Channel.makeCode())
  let repaired = LinkModel(defaults: defaults, storage: store)
  #expect(repaired.reverseInput == [other.id])
  #expect(repaired.peers.last?.input == false)
}

@Test @MainActor func senderRoutesSplitAndSwapWithoutChangingPermissions() throws {
  let suite = "link.split." + UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  let store = TrustStore(secrets: LocalKeys(), metadata: nil) { _ in }
  let first = TrustedPeer(id: UUID(), name: "Mini", receiving: false, enabled: true)
  let second = TrustedPeer(id: UUID(), name: "Other", receiving: true, enabled: true)
  for peer in [first, second] { try store.save(peer, secret: Channel.makeCode()) }
  let link = LinkModel(defaults: defaults, storage: store)
  link.setInput(first, true)
  #expect(link.peers.first?.edge == .full)
  link.setReverseInput(second, true)
  #expect(link.peers.map(\.edge) == [.upper, .lower])
  link.setEdge(first, .lower)
  #expect(link.peers.map(\.edge) == [.lower, .upper])
  link.setEdge(second, .full)
  #expect(!link.notice.isEmpty)
  #expect(link.peers.map(\.edge) == [.lower, .upper])
  #expect(link.peers.allSatisfy { $0.sendsInput(link.reverseInput) })
  #expect(!link.peers.contains { $0.acceptsInput(link.reverseInput) })
  let restored = LinkModel(defaults: defaults, storage: store)
  #expect(restored.peers == link.peers)
  #expect(restored.reverseInput == link.reverseInput)
}

@Test @MainActor func secureInputFollowsAnEnabledRouteAndClearsWithoutReconnecting() throws {
  let suite = "link.secure-input." + UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  let store = TrustStore(secrets: LocalKeys(), metadata: nil) { _ in }
  let mac = TrustedPeer(id: UUID(), name: "Mini", receiving: false, enabled: true)
  try store.save(mac, secret: Channel.makeCode())
  let pool = Connections(store: store) { _, _, _ in }
  var secure = true
  let link = LinkModel(defaults: defaults, storage: store, pool: pool, secureInput: { secure })
  link.start(desktopReady: { true })
  defer { link.shutdown() }
  pool.status(mac.id, true)
  #expect(link.menuStatus.state == .connected)
  link.setInput(mac, true)
  #expect(link.menuStatus.state.lock == .local)
  #expect(link.shortStatus == "Secure Input")
  secure = false
  link.retryInput()
  #expect(link.menuStatus.state == .connected)
  pool.message(mac.id, .inputAllowed(false))
  #expect(link.menuStatus.state == .connected)
  pool.message(mac.id, .inputAllowed(false, pause: .secureInput))
  #expect(link.menuStatus.state.lock == .remote)
  #expect(link.menuStatus.detail.contains("Secure Input on Mini"))
  #expect(link.availableInput.isEmpty)
  pool.message(mac.id, .inputAllowed(true))
  #expect(link.menuStatus.state == .connected)
  pool.message(mac.id, .inputAllowed(true, pause: .secureInput))
  #expect(link.availableInput == [mac.id])
  #expect(link.menuStatus.state.lock == .remote)
  secure = true
  link.retryInput()
  #expect(link.menuStatus.state.lock == .both)
  #expect(link.menuStatus.detail.contains("This Mac") && link.menuStatus.detail.contains("Mini"))
  pool.message(mac.id, .inputAllowed(true))
  #expect(link.menuStatus.state.lock == .local)
  #expect(link.availableInput == [mac.id])
  pool.status(mac.id, false)
  #expect(link.menuStatus.state == .disconnected)
  #expect(!link.secureInputActive)
  #expect(link.secureInputPeers.isEmpty)
}

@Test func secureAppRequiresConsentAndAnAgreedDirection() {
  for flags in 0..<64 {
    let accepts = flags & 1 != 0
    let requests = flags & 2 != 0
    let peerAccepts = flags & 4 != 0
    let peerRequests = flags & 8 != 0
    let secure = flags & 16 != 0
    let sharing = flags & 32 != 0
    let message = SecureInputApp.access(
      accepts: accepts, requests: requests, peerAccepts: peerAccepts, peerRequests: peerRequests,
      secure: secure, sharing: sharing, appName: "Terminal")
    let active = (accepts && peerRequests) || (requests && peerAccepts)
    let expected = secure && sharing && active ? "Terminal" : nil
    let pause: InputPause? = secure && (accepts || (requests && peerAccepts)) ? .secureInput : nil
    #expect(
      message
        == .inputAllowed(
          accepts, pause: pause, wantsInput: requests ? true : nil, appName: expected))
  }
}

@Test func secureAppFollowingFocusStopsAttributionAndSharingWithoutReleasingKeys() {
  var attribution = SecureInputApp.Attribution()
  let first = SecureInputApp.Report(pid: 101, name: "Safari", foreground: true)
  #expect(attribution.name(for: first) == "Safari")
  #expect(attribution.name(for: nil) == nil)
  #expect(attribution.name(for: first) == "Safari")
  let next = SecureInputApp.Report(pid: 102, name: "Safari", foreground: true)
  let name = attribution.name(for: next)
  #expect(name == nil)
  #expect(attribution.name(for: first) == nil)
  let access = SecureInputApp.access(
    accepts: true, requests: false, peerAccepts: false, peerRequests: true,
    secure: true, sharing: true, appName: name)
  #expect(access == .inputAllowed(true, pause: .secureInput))
}

@Test @MainActor func secureAppSharingIsPerPairTransientAndRevocable() throws {
  let suite = "link.app-name." + UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  let store = TrustStore(secrets: LocalKeys(), metadata: nil) { _ in }
  let mac = TrustedPeer(id: UUID(), name: "Mini", receiving: false, enabled: true)
  let other = TrustedPeer(id: UUID(), name: "Other", receiving: true, enabled: true)
  for peer in [mac, other] { try store.save(peer, secret: Channel.makeCode()) }
  let pool = Connections(store: store) { _, _, _ in }
  @MainActor final class Owner {
    var report: SecureInputApp.Report? = .init(pid: 101, name: "Safari", foreground: true)
  }
  let owner = Owner()
  var secure = true
  let link = LinkModel(
    defaults: defaults, storage: store, pool: pool, secureInput: { secure },
    secureApp: { owner.report })
  link.start(desktopReady: { true })
  defer { link.shutdown() }
  pool.status(mac.id, true)
  pool.status(other.id, true)
  link.setShareSecureApp(mac.id, enabled: true)
  #expect(link.sharingSecureApp.isEmpty)
  #expect(link.localSecureApp == nil)
  link.setInput(mac, true)
  #expect(link.sharingSecureApp.isEmpty)
  #expect(link.menuStatus.detail.contains("macOS reports Safari"))
  link.setShareSecureApp(mac.id, enabled: true)
  #expect(link.sharingSecureApp == [mac.id])
  pool.message(mac.id, .inputAllowed(true, pause: .secureInput, appName: "Terminal"))
  pool.message(other.id, .inputAllowed(true, pause: .secureInput, appName: "Mail"))
  #expect(link.remoteSecureApps == [mac.id: "Terminal"])
  let mini = try #require(link.peers.first { $0.id == mac.id })
  #expect(link.secureInputLock(for: mini) == .both)
  #expect(link.menuStatus.detail.contains("Mini · macOS reports Terminal"))
  #expect(!link.menuStatus.detail.contains("Mail"))
  owner.report = .init(pid: 102, name: "Passwords", foreground: false)
  link.retryInput()
  #expect(!link.menuStatus.detail.contains("Safari"))
  #expect(link.menuStatus.detail.contains("Passwords"))
  owner.report = nil
  link.retryInput()
  #expect(link.menuStatus.detail.contains("App unavailable"))
  owner.report = .init(pid: 103, name: "Finder", foreground: true)
  link.retryInput()
  #expect(link.localSecureApp == nil && link.menuStatus.state.lock == .both)
  #expect(link.remoteSecureApps[mac.id] == "Terminal")
  pool.message(mac.id, .inputAllowed(true, pause: .secureInput))
  #expect(link.remoteSecureApps.isEmpty)
  #expect(link.menuStatus.state.lock == .both)
  link.setShareSecureApp(mac.id, enabled: false)
  #expect(link.sharingSecureApp.isEmpty)
  for invalid in [
    "", "Mail\nFake", "Foo\u{202e}Bar", " /tmp/App", String(repeating: "X", count: 65),
  ] {
    pool.message(mac.id, .inputAllowed(true, pause: .secureInput, appName: invalid))
    #expect(link.remoteSecureApps.isEmpty)
  }
  pool.message(mac.id, .inputAllowed(true, appName: "Mail"))
  #expect(link.remoteSecureApps.isEmpty)
  secure = false
  pool.message(mac.id, .inputAllowed(true, pause: .secureInput, appName: "Terminal"))
  #expect(link.menuStatus.state.lock == .remote)
  secure = true
  link.retryInput()
  #expect(link.localSecureApp == "Finder" && link.menuStatus.state.lock == .both)
  link.setShareSecureApp(mac.id, enabled: true)
  pool.status(mac.id, false)
  #expect(link.remoteSecureApps.isEmpty)
  #expect(link.menuStatus.state.lock == nil)
  link.setInput(mac, false)
  #expect(link.sharingSecureApp.isEmpty)
  link.setInput(mac, true)
  link.setShareSecureApp(mac.id, enabled: true)
  link.forget(mac)
  #expect(link.sharingSecureApp.isEmpty)
  #expect(!defaults.bool(forKey: "panel.link.shareSecureInputApp." + mac.id.uuidString))
}

@Test @MainActor func remotePermissionCannotGrantLocalControl() throws {
  let suite = "link.consent." + UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  let store = TrustStore(secrets: LocalKeys(), metadata: nil) { _ in }
  let mac = TrustedPeer(id: UUID(), name: "Mini", receiving: true, enabled: true)
  try store.save(mac, secret: Channel.makeCode())
  let pool = Connections(store: store) { _, _, _ in }
  let link = LinkModel(defaults: defaults, storage: store, pool: pool, secureInput: { false })
  link.start(desktopReady: { true })
  defer { link.shutdown() }
  pool.status(mac.id, true)
  pool.message(mac.id, .inputAllowed(true))
  #expect(link.availableInput == [mac.id])
  pool.message(mac.id, .inputAllowed(false, pause: .secureInput))
  #expect(link.menuStatus.state == .connected)
  pool.message(mac.id, .enter(0.5, .full))
  #expect(link.receivingID == nil && link.controllingID == nil)
  #expect(link.peers.first?.input == false && link.reverseInput.isEmpty)
  link.recordingShortcut = { true }
  link.setInput(mac, true)
  pool.message(mac.id, .enter(0.5, .full))
  #expect(link.receivingID == nil)
  link.targetMac = mac.id
  link.session(.init("lock"), paused: true)
  #expect(link.targetMac == nil && link.availableInput.isEmpty && link.online.isEmpty)
  pool.status(mac.id, true)
  #expect(link.online.isEmpty)
}

@Test @MainActor func transferRequiresTwoPeopleToApproveAndDiesWithThePair() async throws {
  let suite = "link.transfer." + UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  var secure = true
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
    return LinkModel(defaults: defaults, storage: store, pool: pool, secureInput: { secure })
  }
  let mini = try computer(receiving: true)
  let air = try computer(receiving: false)
  defer {
    mini.shutdown()
    air.shutdown()
  }
  mini.start(desktopReady: { true })
  try await waitForLink { listener?.listeningPort != nil }
  air.start(desktopReady: { true })
  try await waitForLink { mini.shares[id] != nil && air.shares[id] != nil }
  let sender = try #require(air.shares[id])
  let receiver = try #require(mini.shares[id])
  let item = SharedItem(kind: .file, name: "Example.bin", data: Data(repeating: 255, count: 123456))
  var reviews = 0
  air.presentTransfer = { reviews += 1 }
  // The host may have a password field focused. Exercise both states
  // on the same live loopback connection without touching system settings.
  #expect(
    !sender.prepare(reviewAfterPicking: true) {
      Issue.record("Secure Input must prevent loading a file")
      return item
    })
  #expect(sender.ready && reviews == 0 && receiver.offer == nil)
  #expect(air.secureInputActive && !sender.canPrepare)
  secure = false
  try await waitForLink { !air.secureInputActive && sender.canPrepare }
  try #require(sender.prepare(reviewAfterPicking: true) { item })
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
  let sent = try #require(sender.offer)
  receiver.cancel()
  // vx-bot/NOTE: The other Mac can reply before the user dismisses Delivered.
  #expect(sender.phase == .sent && sender.progress == 1)
  let note = SharedItem(kind: .text, name: "Note.txt", data: Data("Note".utf8))
  try #require(receiver.prepare { note })
  try await waitForLink { receiver.prepared != nil }
  receiver.offerPrepared()
  try await waitForLink { sender.phase == .pending }
  let reply = try #require(sender.offer)
  #expect(reply.name == note.name && air.attention == [id])
  sender.receive(.ack(sent.id, sent.size))
  #expect(sender.offer == reply && sender.phase == .pending && sender.progress == 0)
  sender.cancel()
  try await waitForLink { receiver.phase == .cancelled }
  #expect(sender.receivedItem == nil)
  // vx-bot/NOTE: A delayed cancellation cannot dismiss the next request.
  try #require(sender.prepare { item })
  try await waitForLink { sender.prepared != nil }
  #expect(reviews == 1)
  sender.offerPrepared()
  try await waitForLink { receiver.phase == .pending }
  let retry = try #require(receiver.offer)
  receiver.receive(.cancel(reply.id))
  #expect(retry.name == item.name && retry.id != sent.id)
  #expect(receiver.offer == retry && receiver.phase == .pending && mini.attention == [id])
  #expect(receiver.receivedItem == nil && !receiver.canPublish())
  air.session(.init("screen-locked"), paused: true)
  try await waitForLink { mini.shares.isEmpty && air.shares.isEmpty }
  #expect(air.targetMac == nil && air.attention.isEmpty && mini.attention.isEmpty)
  #expect(sender.ready && receiver.ready)
  #expect(sender.offer == nil && receiver.receivedItem == nil)
  receiver.accept()
  #expect(receiver.phase == .idle)
}

@Test(arguments: [Transfer.Phase.sent, .cancelled, .failed]) @MainActor
func finishedTransferDismissesWithoutExpiring(_ result: Transfer.Phase) async throws {
  var now = ContinuousClock.now
  var messages: [TransferMessage] = []
  let sender = LinkShare(
    peer: "Mini", allowed: { true }, send: { messages.append($0) }, attention: { _ in },
    clock: { now })
  let item = SharedItem(kind: .file, name: "Example.txt", data: Data([1]))
  try #require(sender.prepare { item })
  try await waitForLink { sender.prepared != nil }
  sender.offerPrepared()
  let id = try #require(sender.offer?.id)
  switch result {
  case .sent:
    sender.receive(.accept(id))
    sender.receive(.ack(id, 1))
  case .cancelled:
    sender.receive(.cancel(id))
  case .failed:
    sender.receive(.ack(id, 1))
  default:
    Issue.record("Expected a final transfer result")
    return
  }
  try #require(sender.phase == result)
  let sent = messages
  now += .seconds(119)
  sender.expire()
  #expect(sender.phase == result)
  now += .seconds(1)
  sender.expire()
  #expect(sender.canPrepare && sender.offer == nil)
  #expect(sender.message.isEmpty)
  #expect(messages == sent)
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
  #expect(sender.message == "Transfer expired.")
}

@MainActor
private func shareAfterFirstChunk(
  clock: @escaping () -> ContinuousClock.Instant = { .now }
) throws -> LinkShare {
  let receiver = LinkShare(
    peer: "Air", allowed: { true }, send: { _ in }, attention: { _ in }, clock: clock)
  var sender = Transfer()
  let request = sender.start(kind: .file, name: "Example.txt", data: Data([1]))
  let offer = try #require(request)
  receiver.receive(offer)
  receiver.accept()
  let packet = sender.receive(.accept(offer.id))
  let chunk = try #require(packet)
  receiver.receive(chunk)
  return receiver
}

@Test @MainActor func ignoredShareMessagesCannotRenewReceivedData() throws {
  var now = ContinuousClock.now
  let share = try shareAfterFirstChunk { now }
  let offer = try #require(share.offer)
  now += .seconds(119)
  share.receive(.cancel(offer.id))
  share.receive(.ack(offer.id, offer.size))
  share.receive(.offer(offer))
  #expect(share.receivedItem?.data == Data([1]))
  now += .seconds(1)
  share.expire()
  #expect(share.ready && share.receivedItem == nil)
}

@Test @MainActor func smallShareChunksRenewInactivityBeforeVisibleProgress() throws {
  var now = ContinuousClock.now
  let share = LinkShare(
    peer: "Air", allowed: { true }, send: { _ in }, attention: { _ in }, clock: { now })
  var sender = Transfer()
  let request = sender.start(
    kind: .file, name: "Example.bin", data: Data(repeating: 1, count: 1 << 20))
  let offer = try #require(request)
  share.receive(offer)
  share.accept()
  let packet = sender.receive(.accept(offer.id))
  now += .seconds(119)
  share.receive(try #require(packet))
  #expect(share.progress == 0)
  now += .seconds(1)
  share.expire()
  #expect(share.phase == .receiving)
  now += .seconds(119)
  share.expire()
  #expect(share.ready && share.receivedItem == nil)
}

@MainActor @Test(arguments: [false, true])
func shareSaveRetryRetainsDataAfterCollisionOrCancellation(cancelled: Bool) async throws {
  var now = ContinuousClock.now
  let share = try shareAfterFirstChunk { now }
  var resume: CheckedContinuation<Void, Never>?
  share.useItem { _ in
    await withCheckedContinuation { resume = $0 }
    if cancelled { throw CancellationError() }
    throw SharedItem.Failure.exists
  }
  try await waitForLink { resume != nil }
  now += .seconds(150)
  share.expire()
  #expect(share.working && share.phase == .received)
  resume?.resume()
  try await waitForLink { !share.working }
  #expect(share.message == (cancelled ? "" : SharedItem.Failure.exists.localizedDescription))
  now += .seconds(119)
  share.expire()
  try #require(share.receivedItem?.data == Data([1]))
  if cancelled {
    now += .seconds(1)
    share.expire()
    #expect(share.ready && share.receivedItem == nil)
  } else {
    share.useItem { item in #expect(item.data == Data([1])) }
    try await waitForLink { !share.working }
    #expect(share.ready && share.receivedItem == nil && share.message == "File saved.")
  }
}

@Test @MainActor func disconnectCancelsShareWriteBeforePublication() async throws {
  let share = try shareAfterFirstChunk()
  var resume: CheckedContinuation<Void, Never>?
  var published = false
  var finished = false
  share.useItem { _ in
    defer { finished = true }
    await withCheckedContinuation { resume = $0 }
    try Task.checkCancellation()
    published = true
  }
  try await waitForLink { resume != nil }
  share.disconnect()
  resume?.resume()
  try await waitForLink { finished }
  #expect(!published)
  #expect(share.ready && share.receivedItem == nil && share.message.isEmpty)
}

@Test @MainActor func interruptedSharePickerRejectsLateConfirmation() async throws {
  let share = LinkShare(peer: "Air", allowed: { true }, send: { _ in }, attention: { _ in })
  var response: CheckedContinuation<URL?, Never>?
  var cancellations = 0
  var loaded = false
  var finished = false
  share.prepare {
    defer { finished = true }
    _ = try await LinkShare.selectedURL {
      await withCheckedContinuation { response = $0 }
    } cancel: {
      cancellations += 1
    }
    loaded = true
    return SharedItem(kind: .file, name: "Late.txt", data: Data())
  }
  try await waitForLink { response != nil }
  share.disconnect()
  response?.resume(returning: URL(fileURLWithPath: "/tmp/Late.txt"))
  try await waitForLink { finished && cancellations > 0 }
  #expect(cancellations == 1 && !loaded)
  #expect(share.ready && share.prepared == nil && share.message.isEmpty)
}

@Test @MainActor func cancelledShareLoadLeavesNewReviewIntact() async throws {
  let share = LinkShare(peer: "Air", allowed: { true }, send: { _ in }, attention: { _ in })
  var resume: CheckedContinuation<Void, Never>?
  var cancelled: Bool?
  share.prepare {
    await withCheckedContinuation { resume = $0 }
    cancelled = Task.isCancelled
    return SharedItem(kind: .file, name: "Old.txt", data: Data())
  }
  try await waitForLink { resume != nil }
  share.cancel()
  share.prepare { SharedItem(kind: .file, name: "New.txt", data: Data()) }
  try await waitForLink { share.prepared != nil }
  resume?.resume()
  try await waitForLink { cancelled != nil }
  #expect(cancelled == true)
  #expect(share.prepared?.name == "New.txt")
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

@Test @MainActor func interruptedFileCannotFinishAfterReconnect() throws {
  var replies = [TransferMessage]()
  func connection() -> LinkShare {
    LinkShare(
      peer: "Air", allowed: { true }, send: { replies.append($0) }, attention: { _ in })
  }
  func start(_ share: LinkShare, byte: UInt8) throws -> TransferMessage {
    var sender = Transfer()
    let data = Data(repeating: byte, count: 8193)
    let offer = sender.start(kind: .file, name: "File.bin", data: data)
    share.receive(try #require(offer))
    share.accept()
    let accept = replies.popLast()
    let first = sender.receive(try #require(accept))
    share.receive(try #require(first))
    #expect(share.phase == .receiving && share.receivedItem == nil)
    let ack = replies.popLast()
    let last = sender.receive(try #require(ack))
    return try #require(last)
  }
  let old = connection()
  let late = try start(old, byte: 1)
  old.disconnect()
  #expect(!old.canPublish() && old.progress == 0 && old.offer == nil)

  // vx-bot/NOTE: Same peer, filename, length and offset. Only the fresh transfer may finish.
  let current = connection()
  let final = try start(current, byte: 2)
  old.receive(late)
  current.receive(late)
  current.receive(.cancel(late.id))
  #expect(replies.isEmpty && old.receivedItem == nil)
  #expect(current.phase == .receiving && !current.canPublish())
  current.receive(final)
  #expect(replies == [.ack(final.id, 8193)])
  #expect(current.canPublish() && current.receivedItem?.data == Data(repeating: 2, count: 8193))
}

@Test @MainActor func disconnectedShareCannotDismissANewOfferFromTheSamePeer() throws {
  var secure = false
  var attention: [Bool] = []
  var messages: [TransferMessage] = []
  func session() -> LinkShare {
    LinkShare(
      peer: "Air", allowed: { !secure }, send: { messages.append($0) },
      attention: { attention.append($0) })
  }
  var sender = Transfer()
  let request = sender.start(kind: .file, name: "Example", data: Data([1]))
  let offer = try #require(request)
  let old = session()
  old.receive(offer)
  old.disconnect()
  let current = session()
  current.receive(offer)
  secure = true
  old.cancel()
  old.disconnect()
  current.accept()
  #expect(attention == [true, false, true])
  #expect(current.phase == .pending && current.offer?.id == offer.id)
  #expect(messages.isEmpty)

  current.cancel()
  #expect(attention.last == false)
  #expect(messages == [.cancel(offer.id)])
}

@Test @MainActor func failedForgetStillRevokesBothInputDirections() throws {
  let suite = "link.revoke." + UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  let keys = LocalKeys()
  let store = TrustStore(secrets: keys, metadata: nil) { _ in }
  let peer = TrustedPeer(
    id: UUID(), name: "Peer", receiving: false, enabled: true)
  try store.save(peer, secret: Channel.makeCode())
  let model = LinkModel(defaults: defaults, storage: store)
  model.setInput(peer, true)
  model.setReverseInput(peer, true)
  keys.rejectRemoval = true
  model.forget(peer)
  #expect(!model.notice.isEmpty)
  let retained = try #require(model.peers.first)
  #expect(!retained.enabled && !retained.input && model.reverseInput.isEmpty)
  model.setEnabled(retained, true)
  let resumed = try #require(model.peers.first)
  #expect(!resumed.acceptsInput(model.reverseInput) && !resumed.sendsInput(model.reverseInput))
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
  first.start(desktopReady: { true })
  first.setPausedAll(true)
  first.shutdown()
  let second = LinkModel(defaults: defaults, storage: store, pool: pool)
  second.start(desktopReady: { true })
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

@Test @MainActor func secureInputDuringFileSelectionSkipsReadAndPermitsRetry() async throws {
  var secure = false
  let share = LinkShare(
    peer: "Air", allowed: { !secure }, send: { _ in Issue.record("No offer expected") },
    attention: { _ in })
  var selection: CheckedContinuation<URL, Never>?
  share.prepareFile { await withCheckedContinuation { selection = $0 } }
  try await waitForLink { selection != nil }
  secure = true
  let missing = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  // vx-bot/NOTE: An attempted read of this nonexistent file would publish an error.
  selection?.resume(returning: missing)
  try await waitForLink { share.ready }
  #expect(share.message.isEmpty && share.prepared == nil && !share.canPrepare)
  secure = false
  #expect(share.canPrepare)
  try #require(share.prepare { SharedItem(kind: .text, name: "Retry.txt", data: Data([1])) })
  try await waitForLink { share.prepared != nil }
  secure = true
  share.offerPrepared()
  #expect(share.prepared != nil && share.offer == nil)
  share.cancel()
  #expect(share.ready && !share.canPrepare)
}

@Test @MainActor func secureInputRemovesTheCurrentDropTargetWithoutDisconnecting() {
  let mac = TrustedPeer(id: UUID(), name: "Mini", receiving: false, enabled: true)
  var secure = false
  let share = LinkShare(peer: mac.name, allowed: { !secure }, send: { _ in }, attention: { _ in })
  let drop = EdgeDrop()
  drop.share = { id in id == mac.id ? share : nil }
  drop.move(to: mac)
  drop.check([mac])
  #expect(drop.destination == mac)
  secure = true
  drop.check([mac])
  #expect(drop.destination == nil)
  secure = false
  #expect(share.canPrepare)
  share.disconnect()
  #expect(!share.canPrepare)
}

@Test @MainActor func disconnectedOrLockedShareRefusesDrop() {
  let share = LinkShare(
    peer: "Other", allowed: { false }, send: { _ in Issue.record("No upload expected") },
    attention: { _ in })
  #expect(!share.prepare { SharedItem(kind: .file, name: "a", data: Data()) })
  share.disconnect()
  #expect(!share.prepare { SharedItem(kind: .file, name: "b", data: Data()) })
}

@MainActor
private final class DeferredDrop {
  var reply: (@Sendable (Data?, Error?) -> Void)?

  func provider(_ type: UTType) -> NSItemProvider {
    let provider = NSItemProvider()
    provider.registerDataRepresentation(forTypeIdentifier: type.identifier, visibility: .all) {
      [weak self] completion in
      Task { @MainActor in self?.reply = completion }
      return Progress(totalUnitCount: 1)
    }
    return provider
  }
}

@Test(arguments: ["txt", "png"]) @MainActor
func fileDropKeepsTheOriginalWhenSwiftUIOnlyOffersContent(_ suffix: String) async throws {
  let board = NSPasteboard.withUniqueName()
  defer { board.releaseGlobally() }
  let name = "Panel " + UUID().uuidString + "." + suffix
  let url = FileManager.default.temporaryDirectory.appending(component: name)
  let original = try suffix == "png" ? singlePixelPNG() : Data("Link drop".utf8)
  try original.write(to: url, options: .withoutOverwriting)
  defer { try? FileManager.default.removeItem(at: url) }
  try #require(board.writeObjects([url as NSURL]))
  let provider = NSItemProvider()
  let type: UTType = suffix == "png" ? .png : .plainText
  provider.registerDataRepresentation(forTypeIdentifier: type.identifier, visibility: .all) {
    completion in
    completion(original, nil)
    return nil
  }
  let share = LinkShare(
    peer: "Mini", allowed: { true }, send: { _ in Issue.record("Unreviewed item sent") },
    attention: { _ in })
  try #require(share.drop([provider], from: board))
  board.clearContents()
  try #require(board.setString("A later drag", forType: .string))
  try await waitForLink { !share.working }
  let item = try #require(share.prepared)
  #expect(item.kind == .file && item.name == name && item.data == original)
  #expect(share.offer == nil)
  share.cancel()
  try #require(share.drop([NSItemProvider(object: "A later drag" as NSString)], from: board))
  try await waitForLink { !share.working }
  #expect(share.prepared?.kind == .text && share.prepared?.data == Data("A later drag".utf8))
}

@Test(arguments: ["protected", "multiple", "invalid", "blocked"]) @MainActor
func rejectedFileDragCannotFallBackToText(_ reason: String) async throws {
  let board = NSPasteboard.withUniqueName()
  defer { board.releaseGlobally() }
  let url = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
  let entry = NSPasteboardItem()
  try #require(entry.setString(reason == "invalid" ? "" : url.absoluteString, forType: .fileURL))
  if reason == "protected" {
    try #require(entry.setData(Data(), forType: .init("org.nspasteboard.ConcealedType")))
  }
  var objects: [NSPasteboardWriting] = [entry]
  if reason == "multiple" { objects.append(url as NSURL) }
  try #require(board.writeObjects(objects))
  let share = LinkShare(
    peer: "Mini", allowed: { reason != "blocked" }, send: { _ in Issue.record("Unexpected offer") },
    attention: { _ in })
  #expect(!share.drop([NSItemProvider(object: "Fallback" as NSString)], from: board))
  #expect(!share.working && share.prepared == nil && share.offer == nil)
}

@Test @MainActor func secureInputWhileResolvingADroppedURLSkipsTheRead() async throws {
  var secure = false
  let share = LinkShare(
    peer: "Mini", allowed: { !secure }, send: { _ in Issue.record("Unexpected offer") },
    attention: { _ in })
  let source = DeferredDrop()
  let board = NSPasteboard.withUniqueName()
  defer { board.releaseGlobally() }
  try #require(share.drop([source.provider(.fileURL)], from: board))
  try await waitForLink { source.reply != nil }
  secure = true
  // vx-bot/NOTE: Reading the nonexistent file would produce a visible error.
  let missing = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
  source.reply?(missing.dataRepresentation, nil)
  try await waitForLink { share.ready }
  #expect(!share.loadingDrop && !share.canPrepare && share.message.isEmpty)
  secure = false
  try #require(share.drop([NSItemProvider(object: "Retry" as NSString)], from: board))
  try await waitForLink { share.prepared != nil }
  #expect(share.prepared?.data == Data("Retry".utf8) && !share.loadingDrop)
}

@Test @MainActor func stalledDropTimesOutAndALateReplyCannotReplaceAnIncomingOffer() async throws {
  var now = ContinuousClock.now
  let share = LinkShare(
    peer: "Air", allowed: { true }, send: { _ in Issue.record("Unexpected refusal") },
    attention: { _ in }, clock: { now })
  let source = DeferredDrop()
  now += .seconds(180)
  let board = NSPasteboard.withUniqueName()
  defer { board.releaseGlobally() }
  try #require(share.drop([source.provider(.utf8PlainText)], from: board))
  try await waitForLink { source.reply != nil }
  now += .seconds(119)
  share.expire()
  #expect(share.loadingDrop && share.working && !share.ready)
  now += .seconds(1)
  share.expire()
  #expect(share.ready && !share.loadingDrop && share.message == "Transfer expired.")

  var sender = Transfer()
  let sent = sender.start(kind: .file, name: "New.txt", data: Data([1]))
  let offer = try #require(sent)
  share.receive(offer)
  source.reply?(Data("Old".utf8), nil)
  await Task.yield()
  #expect(share.phase == .pending && share.offer?.id == offer.id)
  #expect(share.prepared == nil && share.message.isEmpty)
}

@Test @MainActor func directWiFiIsLocalToOneSavedPair() throws {
  let suite = "link.wifi." + UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  let store = TrustStore(secrets: LocalKeys(), metadata: nil) { _ in }
  let mini = TrustedPeer(id: UUID(), name: "Mini", receiving: true, enabled: true)
  let other = TrustedPeer(id: UUID(), name: "Other", receiving: false, enabled: true)
  for mac in [mini, other] { try store.save(mac, secret: Channel.makeCode()) }
  var opened = [UUID: Int]()
  let pool = Connections(store: store) { mac, _, _ in opened[mac.id, default: 0] += 1 }
  let link = LinkModel(defaults: defaults, storage: store, pool: pool)
  link.start(desktopReady: { true })
  defer { link.shutdown() }
  #expect(link.directWiFi.isEmpty)
  link.setDirectWiFi(mini, enabled: true)
  link.setDirectWiFi(mini, enabled: true)
  #expect(pool.prefersDirectWiFi(mini.id))
  #expect(!pool.prefersDirectWiFi(other.id))
  #expect(opened == [mini.id: 2, other.id: 1])
  #expect(LinkModel(defaults: defaults, storage: store).directWiFi == [mini.id])
  link.setPausedAll(true)
  link.setDirectWiFi(mini, enabled: false)
  #expect(!pool.prefersDirectWiFi(mini.id))
  #expect(opened[mini.id] == 2)
  link.setDirectWiFi(mini, enabled: true)
  link.forget(mini)
  #expect(link.directWiFi.isEmpty)
  #expect(defaults.object(forKey: "panel.link.directWiFi." + mini.id.uuidString) == nil)
}

@Test @MainActor func secureInputStopsSendingBeforeTheNextChunk() async throws {
  var secure = false
  var messages: [TransferMessage] = []
  let share = LinkShare(
    peer: "Air", allowed: { !secure }, send: { messages.append($0) }, attention: { _ in })
  let bytes = Data(repeating: 17, count: 8193)
  for accepted in [false, true] {
    secure = false
    messages.removeAll()
    try #require(share.prepare { SharedItem(kind: .file, name: "Example", data: bytes) })
    try await waitForLink { share.prepared != nil }
    #expect(messages.isEmpty && share.offer == nil && share.phase == .idle)
    share.offerPrepared()
    let offer = try #require(share.offer)
    let id = offer.id
    if accepted {
      share.receive(.accept(id))
      #expect(messages.last == .chunk(id, 0, bytes.prefix(8192)))
    }
    secure = true
    let before = messages.count
    share.receive(.ack(UUID(), 8192))
    #expect(messages.count == before && share.offer == offer)
    share.receive(accepted ? .ack(id, 8192) : .accept(id))
    #expect(messages.count == before + 1 && messages.last == .cancel(id))
    #expect(share.ready && !share.canPrepare && share.offer == nil)
    secure = false
    share.receive(.ack(id, 8192))
    #expect(messages.count == before + 1 && share.canPrepare)
  }
}

@Test @MainActor func secureInputDiscardsPartialReceiptsAndHonorsRemoteCancel() throws {
  var allowed = true
  var messages: [TransferMessage] = []
  let share = LinkShare(
    peer: "Air", allowed: { allowed }, send: { messages.append($0) }, attention: { _ in })
  for peerCancelled in [false, true] {
    var sender = Transfer()
    let bytes = Data(repeating: 18, count: 8193)
    let request = sender.start(kind: .file, name: "Sample", data: bytes)
    let offer = try #require(request)
    let id = offer.id
    share.receive(offer)
    share.accept()
    share.receive(.chunk(id, 0, bytes.prefix(8192)))
    #expect(messages.last == .ack(id, 8192))
    allowed = false
    messages.removeAll()
    share.receive(peerCancelled ? .cancel(id) : .chunk(id, 8192, bytes.suffix(1)))
    #expect(messages == (peerCancelled ? [] : [.cancel(id)]))
    #expect(share.receivedItem == nil && !share.canPublish())
    allowed = true
    share.receive(.chunk(id, 8192, bytes.suffix(1)))
    #expect(share.receivedItem == nil)
  }
}

@Test @MainActor func delayedDropCannotReuseAReceiptEvenWithAnIdenticalOffer() throws {
  var allowed = true
  let share = LinkShare(peer: "Air", allowed: { allowed }, send: { _ in }, attention: { _ in })
  var sender = Transfer()
  let request = sender.start(kind: .file, name: "Example", data: Data([1]))
  let offer = try #require(request)
  let before = share.canPublish
  func receive() {
    share.receive(offer)
    share.accept()
    share.receive(.chunk(offer.id, 0, Data([1])))
  }
  receive()
  let first = share.canPublish
  #expect(!before() && first())
  allowed = false
  #expect(!first())
  share.cancel()
  allowed = true
  receive()
  let second = share.canPublish
  #expect(!first() && second())
  share.disconnect()
  #expect(!second())
}

@Test @MainActor func finalAcknowledgementWhileBlockedConfirmsOnlyAlreadySentBytes() async throws {
  var allowed = true
  var messages: [TransferMessage] = []
  let share = LinkShare(
    peer: "Air", allowed: { allowed }, send: { messages.append($0) }, attention: { _ in })
  try #require(share.prepare { SharedItem(kind: .file, name: "Example", data: Data([1])) })
  try await waitForLink { share.prepared != nil }
  share.offerPrepared()
  let id = try #require(share.offer?.id)
  share.receive(.accept(id))
  #expect(messages.last == .chunk(id, 0, Data([1])))
  allowed = false
  share.receive(.ack(id, 1))
  #expect(share.phase == .sent && messages.count == 2)
}
