import AppKit
import LinkKit
import Testing

@testable import Panel

@MainActor
struct LinkMenuTests {
  private let mini = TrustedPeer(id: UUID(), name: "Mini", receiving: false, enabled: true)
  private let air = TrustedPeer(id: UUID(), name: "Air", receiving: true, enabled: true)

  private func status(
    _ phase: LinkModel.State, online: Set<UUID> = [], controlling: UUID? = nil,
    receiving: UUID? = nil, paused: Bool = false
  ) -> LinkMenuStatus {
    .resolve(
      phase: phase, paused: paused, peers: [mini, air], online: online,
      controlling: controlling, receiving: receiving)
  }

  @Test func aSavedPairIsNotALiveConnection() {
    #expect(status(.receiving).state == .disconnected)
    #expect(status(.linked).state == .disconnected)
    #expect(status(.connecting).state == .connecting)
    #expect(status(.inviting).state == .connecting)
    #expect(
      status(.receiving, online: [air.id])
        == LinkMenuStatus(state: .connected, detail: "Connected to Air"))
    #expect(status(.linked, online: [air.id, mini.id]).detail == "2 Macs connected")
  }

  @Test func receivingRequiresActualInputAndEndsOnDisconnect() {
    let live: Set<UUID> = [mini.id, air.id]
    #expect(
      status(.receiving, online: live, receiving: air.id)
        == LinkMenuStatus(state: .receiving, detail: "Receiving input from Air"))
    #expect(
      status(.controlling, online: live, controlling: mini.id)
        == LinkMenuStatus(state: .controlling, detail: "Controlling Mini"))
    #expect(status(.receiving, online: [mini.id], receiving: air.id).state == .connected)
    #expect(status(.controlling, controlling: mini.id).state == .disconnected)
    #expect(status(.receiving, online: live, receiving: air.id, paused: true).state == .paused)
    var disabled = air
    disabled.enabled = false
    let stopped = LinkMenuStatus.resolve(
      phase: .idle, paused: false, peers: [disabled], online: live, controlling: nil,
      receiving: air.id)
    #expect(stopped.state == .paused)
  }

  @Test func lockFollowsOnlyTheActivePointerRoute() {
    var a = air
    var m = mini
    a.input = true
    m.input = true
    func resolve(
      local: Bool = false, remote: Set<UUID> = [], controlling: UUID? = nil,
      receiving: UUID? = nil, paused: Bool = false
    ) -> LinkMenuStatus {
      .resolve(
        phase: .linked, paused: paused, peers: [a, m], online: [a.id, m.id],
        controlling: controlling, receiving: receiving, localSecure: local, securePeers: remote)
    }
    #expect(resolve(local: true).state.lock == .local)
    #expect(resolve(remote: [m.id]).state.lock == .remote)
    #expect(resolve(local: true, remote: [m.id]).state.lock == .both)
    #expect(resolve(local: true, paused: true).state == .paused)
    #expect(resolve(remote: [m.id], receiving: a.id).state == .receiving)
    let sending = resolve(remote: [m.id], controlling: m.id)
    #expect(sending.state == LinkMenuState(mode: .controlling, lock: .remote))
    #expect(sending.detail.contains("Controlling Mini · Secure Input on Mini"))
    let receiving = resolve(local: true, remote: [a.id], receiving: a.id)
    #expect(receiving.state == LinkMenuState(mode: .receiving, lock: .both))
    #expect(receiving.detail.contains("Receiving input from Air"))
    m.input = false
    #expect(resolve(remote: [m.id]).state == .connected)
  }

  @Test func inputTemporarilyOverridesNormalMenuPreferences() {
    func selection(
      _ state: LinkMenuState, icon: Bool = true, character: PulseCharacter? = nil,
      transfer: Bool = false, awake: Bool = false
    ) -> PanelMenuContent {
      .select(
        link: state, visible: true, icon: icon, character: character, transfer: transfer,
        awake: awake)
    }
    for state: LinkMenuState in [
      .controlling, .receiving, .init(mode: .connected, lock: .local),
      .init(mode: .connected, lock: .remote),
    ] {
      #expect(selection(state, icon: false) == .link(state))
      #expect(selection(state, character: .hare) == .link(state))
      #expect(selection(state, transfer: true, awake: true) == .link(state))
    }
    #expect(selection(.connected, character: .hare) == .pulse(.hare))
    #expect(selection(.connected, icon: false) == .hidden)
    #expect(selection(.connected, awake: true) == .awake)
    #expect(selection(.connected, transfer: true, awake: true) == .transfer)
    #expect(selection(.connecting) == .link(.connecting))
    #expect(selection(.connected) == .link(.connected))
    #expect(selection(.disconnected) == .panel)
    #expect(selection(.paused) == .link(.paused))
  }

  @Test func badgeReservesItsOwnSpaceAndButtonOwnsInput() {
    let button = NSStatusBarButton(frame: NSRect(x: 0, y: 0, width: 140, height: 24))
    let image = NSImage(size: NSSize(width: 18, height: 18))
    var entries: [(LinkMenuState, CGFloat)] = [
      (.connecting, 18), (.connected, 18), (.paused, 30), (.controlling, 18), (.receiving, 38),
    ]
    for mode: LinkMenuState.Mode in [.connected, .controlling, .receiving] {
      let base: CGFloat = mode == .receiving ? 38 : 18
      entries += [
        (.init(mode: mode, lock: .local), base + 14),
        (.init(mode: mode, lock: .remote), base + 26),
        (.init(mode: mode, lock: .both), base + 40),
      ]
    }
    for (state, width) in entries {
      let badge = LinkMenuBadge(rootView: LinkMenuGlyph(state: state, panel: image))
      badge.attach(to: button)
      button.layoutSubtreeIfNeeded()
      #expect(badge.hitTest(.zero) == nil)
      #expect(badge.frame.width == width)
      #expect(badge.frame.height == (state.mode == .receiving ? 22 : 18))
      #expect(badge.frame.midY == button.bounds.midY)
      #expect(button.image?.size == badge.frame.size)
      #expect(button.bounds.contains(badge.frame))
      badge.removeFromSuperview()
      #expect(badge.superview == nil)
    }
  }
}
