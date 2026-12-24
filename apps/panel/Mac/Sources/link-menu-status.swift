import Foundation
import LinkKit

struct LinkMenuStatus: Equatable {
  let state: LinkMenuState
  let detail: String

  @MainActor
  static func resolve(
    phase: LinkModel.State, paused: Bool, peers: [TrustedPeer], online: Set<UUID>,
    controlling: UUID?, receiving: UUID?, secureInputOn: String? = nil
  ) -> Self {
    if paused { return Self(state: .paused, detail: "Link paused") }
    // A configured receiver can be offline. Only live peers can be sharing input.
    let live = peers.filter { $0.enabled && online.contains($0.id) }
    if let receiver = live.first(where: { $0.id == receiving }) {
      return Self(state: .receiving, detail: "Receiving input from \(receiver.name)")
    }
    if let target = live.first(where: { $0.id == controlling }) {
      return Self(state: .controlling, detail: "Controlling \(target.name)")
    }
    if let first = live.first {
      let detail = live.count == 1 ? "Connected to \(first.name)" : "\(live.count) Macs connected"
      if let secureInputOn {
        return Self(state: .secureInput, detail: "\(detail) · Secure Input on \(secureInputOn)")
      }
      return Self(state: .connected, detail: detail)
    }
    if phase == .inviting || phase == .connecting {
      return Self(state: .connecting, detail: phase == .inviting ? "Pairing" : "Connecting…")
    }
    if !peers.isEmpty && !peers.contains(where: \.enabled) {
      return Self(state: .paused, detail: "Link paused")
    }
    return Self(state: .disconnected, detail: peers.isEmpty ? "Not linked" : "Disconnected")
  }
}

extension LinkModel {
  func secureInputLocation(for peer: TrustedPeer) -> String? {
    guard peer.enabled, online.contains(peer.id),
      peer.sendsInput(reverseInput) || peer.acceptsInput(reverseInput)
    else { return nil }
    if peer.sendsInput(reverseInput) && secureInputPeers.contains(peer.id) {
      return secureInputActive ? "this Mac and \(peer.name)" : peer.name
    }
    return secureInputActive ? "this Mac" : nil
  }

  var menuStatus: LinkMenuStatus {
    .resolve(
      phase: state, paused: pausedAll, peers: peers, online: online,
      controlling: controllingID, receiving: receivingID,
      secureInputOn: peers.lazy.compactMap { self.secureInputLocation(for: $0) }.first)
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
    if link.activeInput || link == .secureInput { return .link(link) }
    if transfer { return .transfer }
    if awake { return .awake }
    guard icon else { return .hidden }
    if let character { return .pulse(character) }
    return link.hasIndicator ? .link(link) : .panel
  }
}
