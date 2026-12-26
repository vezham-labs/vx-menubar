import Foundation
import LinkKit

struct LinkMenuStatus: Equatable {
  let state: LinkMenuState
  let detail: String
  let toolTip: String?

  private static func simple(_ state: LinkMenuState, _ text: String) -> Self {
    Self(state: state, detail: text, toolTip: text)
  }

  func hover(reviewTransfer: Bool) -> String? {
    guard reviewTransfer else { return toolTip }
    return [toolTip, "Review transfer"].compactMap { $0 }.joined(separator: "\n")
  }

  @MainActor
  static func resolve(
    phase: LinkModel.State, paused: Bool, peers: [TrustedPeer], online: Set<UUID>,
    controlling: UUID?, receiving: UUID?, localSecure: Bool = false,
    securePeers: Set<UUID> = [], reverse: Set<UUID> = [],
    localApp: String? = nil, remoteApps: [UUID: String] = [:], inputBlocked: Bool = false
  ) -> Self {
    if paused { return .simple(.paused, "Link paused") }
    // A configured receiver can be offline. Only live peers can be sharing input.
    let live = peers.filter { $0.enabled && online.contains($0.id) }
    if let first = live.first {
      let active = live.first { $0.id == receiving || $0.id == controlling }
      var state = LinkMenuState.connected
      var tip: String?
      var detail = live.count == 1 ? "Connected to \(first.name)" : "\(live.count) Macs connected"
      if let active {
        state = active.id == receiving ? .receiving : .controlling
        detail =
          active.id == receiving
          ? "Receiving input from \(active.name)" : "Controlling \(active.name)"
        tip = active.id == receiving ? "Controlled by \(active.name)" : detail
      }
      // While the pointer is away, only the active route can pause its keyboard.
      let routes = (active.map { [$0] } ?? live).filter {
        $0.sendsInput(reverse) || $0.acceptsInput(reverse)
      }
      if inputBlocked && !routes.isEmpty {
        let hint = "Input paused. Open Link to retry."
        return Self(state: .paused, detail: detail + "\n" + hint, toolTip: hint)
      }
      let remote = routes.filter { securePeers.contains($0.id) }
      let local = localSecure && !routes.isEmpty
      if local || !remote.isEmpty {
        state.lock = local ? (remote.isEmpty ? .local : .both) : .remote
        detail += "\nKeyboard sharing paused"
        var lines = [String]()
        func addLock(_ device: String, app: String?) {
          let reported = app.map { "macOS reports \($0)" } ?? "App unavailable"
          detail += "\nSecure Input on \(device) · \(reported)"
          lines.append("🔒 \(device)" + (app.map { " · \($0)" } ?? ""))
        }
        if local { addLock("This Mac", app: localApp) }
        for peer in remote { addLock(peer.name, app: remoteApps[peer.id]) }
        tip = lines.joined(separator: "\n")
      }
      return Self(state: state, detail: detail, toolTip: tip)
    }
    if phase == .inviting || phase == .connecting {
      return .simple(.connecting, phase == .inviting ? "Pairing" : "Connecting…")
    }
    if !peers.isEmpty && !peers.contains(where: \.enabled) {
      return .simple(.paused, "Link paused")
    }
    return .simple(.disconnected, peers.isEmpty ? "Not linked" : "Disconnected")
  }
}

extension LinkModel {
  func secureInputLock(for peer: TrustedPeer) -> KeyboardLock? {
    guard peer.enabled, online.contains(peer.id),
      peer.sendsInput(reverseInput) || peer.acceptsInput(reverseInput)
    else { return nil }
    if secureInputPeers.contains(peer.id) {
      return secureInputActive ? .both : .remote
    }
    return secureInputActive ? .local : nil
  }

  var menuStatus: LinkMenuStatus {
    .resolve(
      phase: state, paused: pausedAll, peers: peers, online: online,
      controlling: controllingID, receiving: receivingID,
      localSecure: secureInputActive, securePeers: secureInputPeers, reverse: reverseInput,
      localApp: localSecureApp, remoteApps: remoteSecureApps, inputBlocked: inputBlocked)
  }
}

enum PanelMenuContent: Equatable {
  case panel, hidden, transfer, awake
  case link(LinkMenuState)
  case pulse(PulseCharacter)

  static func select(
    link: LinkMenuState, visible: Bool, icon: Bool, character: PulseCharacter?,
    transfer: Bool, awake: Bool
  ) -> Self {
    guard visible else { return .hidden }
    // A live handoff stays visible even when the usual icon is hidden or customized.
    if link.activeInput || link.lock != nil { return .link(link) }
    if transfer { return .transfer }
    if awake { return .awake }
    guard icon else { return .hidden }
    if let character { return .pulse(character) }
    return link.hasIndicator ? .link(link) : .panel
  }
}
