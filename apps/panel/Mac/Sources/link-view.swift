import AppKit
import DisplayKit
import LinkKit
import SwiftUI

struct LinkView: View {
  @ObservedObject var link: LinkModel

  private var selected: TrustedPeer? {
    link.peers.first { $0.id == link.selected } ?? link.peers.first
  }

  var body: some View {
    ViewThatFits(in: .vertical) {
      modules
      ScrollView { modules }.frame(height: 530)
    }
    .frame(width: 292).frame(maxHeight: 530).fixedSize(horizontal: false, vertical: true)
    .onChange(of: link.adding && !link.receiver, initial: true) { _, browsing in
      link.discover(browsing)
    }
    .onDisappear { link.discover(false) }
  }

  private var modules: some View {
    VStack(spacing: PanelView.spacing) {
      if link.pausedAll {
        VStack(alignment: .leading, spacing: 8) {
          Label("All Macs paused", systemImage: "pause.circle").moduleTitle()
          Text("Resume to reconnect the Macs that were enabled.").supporting()
          Button("Resume All") { link.setPausedAll(false) }.buttonStyle(.glassProminent)
        }.panelCard()
      } else if !link.adding, let selected {
        SavedMac(link: link, peer: selected).id(selected.id)
      } else {
        pair
      }
      if !link.notice.isEmpty {
        Text(link.notice).font(.callout).foregroundStyle(.orange)
          .fixedSize(horizontal: false, vertical: true).panelCard()
      }
      if link.inputBlocked {
        Button("Retry input", action: link.retryInput).buttonStyle(.glass)
      }
      if !link.accessible {
        VStack(alignment: .leading, spacing: 5) {
          Text("Keyboard and pointer sharing needs Accessibility access.").supporting()
          PrivacyButton()
        }.panelCard()
      }
    }.frame(width: 292)
  }

  @ViewBuilder private var pair: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Label("Add Mac", systemImage: "link").moduleTitle()
        Spacer()
        if !link.peers.isEmpty || link.state == .connecting || link.receiver {
          Button("Cancel", action: link.cancelPairing).buttonStyle(.borderless)
        }
      }
      if let interval = link.invitationInterval {
        invitation(interval)
      } else if link.state == .connecting || link.state == .inviting {
        HStack {
          ProgressView().controlSize(.small)
          Text("Pairing with the other Mac…").supporting()
        }
      } else {
        Picker("Role", selection: $link.receiver) {
          Text("Control a Mac").tag(false)
          Text("Receive here").tag(true)
        }.labelsHidden().pickerStyle(.segmented).controlSize(.large)
        if link.receiver {
          if let error = link.invitationError {
            Label(error, systemImage: "clock.badge.exclamationmark")
              .font(.callout.weight(.medium)).fixedSize(horizontal: false, vertical: true)
          }
          Text(
            "The paired Mac can adjust this Mac’s displays and sound. Only share the key with a Mac you trust."
          ).supporting()
          Toggle("Allow keyboard and pointer", isOn: $link.allowInput)
            .toggleStyle(.switch).controlSize(.small)
          if link.allowInput {
            Text("The other Mac can also type and click on this Mac.").supporting()
          }
          Button(
            link.invitationError == nil ? "Create pairing key" : "Create new key",
            action: link.invite
          )
          .buttonStyle(.glassProminent).controlSize(.large).frame(maxWidth: .infinity)
        } else {
          controller
        }
      }
    }.panelCard()
    Text(
      "Panel saves a key in Keychain so these Macs can reconnect automatically on your local network."
    )
    .supporting().panelCard()
  }

  private func invitation(_ interval: ClosedRange<Date>) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Label("Key expires in", systemImage: "timer")
        Spacer()
        Text(timerInterval: interval, countsDown: true, showsHours: false)
          .monospacedDigit().multilineTextAlignment(.trailing).frame(width: 55)
      }.font(.callout.weight(.medium)).accessibilityElement(children: .combine)
      Text("On the other Mac, choose this Mac under Nearby and enter the key.").supporting()
      Text(link.localHost).font(.body.monospaced()).textSelection(.enabled)
        .lineLimit(1).truncationMode(.middle).help(link.localHost)
      let characters = Array(link.code)
      let groups = stride(from: 0, to: characters.count, by: 6).map {
        String(characters[$0..<min($0 + 6, characters.count)])
      }
      Text(groups.joined(separator: " "))
        .font(.system(size: 15, weight: .semibold, design: .monospaced))
        .lineLimit(1).minimumScaleFactor(0.7).textSelection(.enabled).privacySensitive()
      Text(
        link.allowInput
          ? "Allows display, sound, keyboard and pointer control."
          : "Allows display and sound control only."
      ).supporting()
    }
  }

  @ViewBuilder private var controller: some View {
    Text("On the other Mac, choose Link → Receive here and create a pairing key.").supporting()
    Picker("Nearby", selection: $link.service) {
      Text("Enter address…").tag("")
      ForEach(link.nearby, id: \.self) { name in
        Text(name.hasPrefix("pair-") ? String(name.dropFirst(5)) : name).tag(name)
      }
      if !link.service.isEmpty && !link.nearby.contains(link.service) {
        Text("Unavailable").tag(link.service)
      }
    }.lineLimit(1).truncationMode(.middle)
    if link.service.isEmpty {
      TextField("Host name or IP address", text: $link.host)
        .textFieldStyle(.roundedBorder).controlSize(.large)
    }
    if !link.discoveryNotice.isEmpty { Text(link.discoveryNotice).supporting() }
    SecureField("One-time key", text: $link.code)
      .textFieldStyle(.roundedBorder).controlSize(.large)
    EdgePicker(edge: $link.edge)
    let hasTarget =
      link.service.isEmpty
      ? !link.host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      : link.nearby.contains(link.service)
    Button("Pair Mac", action: link.connect)
      .buttonStyle(.glassProminent).controlSize(.large).frame(maxWidth: .infinity)
      .disabled(!hasTarget || Channel.normalize(link.code).count != 24)
  }
}

private struct EdgePicker: View {
  @Binding var edge: LinkKit.Edge
  var body: some View {
    Picker("Switch edge", selection: $edge) {
      Text("Full right").tag(LinkKit.Edge.full)
      Text("Upper right").tag(LinkKit.Edge.upper)
      Text("Lower right").tag(LinkKit.Edge.lower)
      Text("Full left").tag(LinkKit.Edge.left)
      Text("Top").tag(LinkKit.Edge.top)
      Text("Bottom").tag(LinkKit.Edge.bottom)
    }
  }
}

private struct SavedMac: View {
  @ObservedObject var link: LinkModel
  let peer: TrustedPeer
  @State private var confirming = false
  @State private var targetID: String?

  private var connected: Bool { peer.enabled && link.online.contains(peer.id) }

  var body: some View {
    VStack(alignment: .leading, spacing: 9) {
      HStack {
        Text("Saved Macs").moduleTitle()
        Spacer()
        Button("Pause All") { link.setPausedAll(true) }
          .buttonStyle(.borderless).controlSize(.small)
        Button("Add Mac", systemImage: "plus") { link.adding = true }
          .buttonStyle(.glass).controlSize(.small)
      }
      if link.peers.count > 1 {
        Picker("Mac", selection: Binding(get: { peer.id }, set: { link.selected = $0 })) {
          ForEach(link.peers) { mac in
            Text("\(mac.name) · \(link.attention.contains(mac.id) ? "Transfer" : link.status(mac))")
              .tag(mac.id)
          }
        }.labelsHidden().frame(maxWidth: .infinity).lineLimit(1).truncationMode(.middle)
      } else {
        Label(peer.name, systemImage: "desktopcomputer")
          .font(.headline).lineLimit(1).truncationMode(.middle).help(peer.name)
      }
      if confirming {
        // vx-bot/NOTE: A separate dialog can dismiss the transient menu bar panel.
        Text("Forget this Mac? You’ll need a new pairing key to reconnect.").supporting()
        HStack {
          Button("Cancel") { confirming = false }
          Button("Forget Mac", role: .destructive) { link.forget(peer) }
        }.controlSize(.small)
      } else {
        HStack(spacing: 8) {
          Image(systemName: connected ? "checkmark.circle.fill" : "circle")
            .foregroundStyle(connected ? Color.green : Color.secondary)
          Text(link.status(peer)).font(.callout)
          Spacer()
          if peer.enabled && !connected { Button("Retry") { link.retry(peer) } }
          Button(peer.enabled ? "Pause" : "Resume") { link.setEnabled(peer, !peer.enabled) }
          Button("Forget…", role: .destructive) { confirming = true }
        }.controlSize(.small).buttonStyle(.borderless)
      }
    }.panelCard()

    if !confirming && !peer.enabled {
      EdgePicker(edge: Binding(get: { peer.edge }, set: { link.setEdge(peer, $0) })).panelCard()
    }
    if !confirming && peer.enabled {
      if let share = link.shares[peer.id], link.attention.contains(peer.id) {
        ShareCard(share: share)
      }
      if connected && !peer.receiving { remote }
      if let share = link.shares[peer.id], !link.attention.contains(peer.id) {
        ShareCard(share: share)
      }
      VStack(alignment: .leading, spacing: 8) {
        Toggle("Control the other Mac", isOn: direction(sending: true))
        EdgePicker(edge: Binding(get: { peer.edge }, set: { link.setEdge(peer, $0) }))
        Toggle("Allow control of this Mac", isOn: direction(sending: false))
        Text(inputHint).supporting()
      }.toggleStyle(.switch).controlSize(.small).panelCard()
    }
  }

  private func direction(sending: Bool) -> Binding<Bool> {
    Binding(
      get: { sending ? peer.sendsInput(link.reverseInput) : peer.acceptsInput(link.reverseInput) },
      set: { value in
        if sending == peer.receiving {
          link.setReverseInput(peer, value)
        } else {
          link.setInput(peer, value)
        }
      })
  }

  private var inputHint: String {
    if peer.sendsInput(link.reverseInput) {
      if connected && !link.availableInput.contains(peer.id) {
        return "Turn on “Allow control of this Mac” in Panel on the other Mac."
      }
      let exit = peer.edge.opposite
      let side =
        exit == .left ? "left" : exit == .top ? "top" : exit == .bottom ? "bottom" : "right"
      return "Cross the selected edge to switch. Return through the other Mac’s \(side) edge."
    }
    if peer.acceptsInput(link.reverseInput) {
      return "\(peer.name) can type and click on this Mac."
    }
    return "Keyboard and pointer sharing is off in both directions."
  }

  @ViewBuilder private var remote: some View {
    let targets = link.remote[peer.id] ?? []
    let displays = targets.filter { !$0.isSystemOutput }
    if let target = displays.first(where: { $0.id == targetID }) ?? displays.first {
      VStack(alignment: .leading, spacing: 6) {
        if displays.count > 1 {
          Picker("Display", selection: Binding(get: { target.id }, set: { targetID = $0 })) {
            ForEach(displays) { Text($0.name).tag($0.id) }
          }.labelsHidden().frame(maxWidth: .infinity).lineLimit(1).truncationMode(.middle)
        } else {
          Text(target.name).moduleTitle().help(target.name)
        }
        remoteSliders(target)
      }.panelCard()
    }
    if let output = targets.first(where: \.isSystemOutput) {
      VStack(alignment: .leading, spacing: 6) {
        Text(output.name).moduleTitle().lineLimit(1).truncationMode(.middle).help(output.name)
        remoteSliders(output)
      }.panelCard()
    }
    if targets.isEmpty {
      Text("No remote controls available yet.").supporting().panelCard()
    }
  }

  private func remoteSliders(_ target: RemoteLevels) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      if let value = target.brightness {
        ControlSlider(key: .brightness, value: value) {
          link.setRemote(peer, target, .brightness, $0)
        }
      }
      if let value = target.contrast {
        ControlSlider(key: .contrast, value: value) {
          link.setRemote(peer, target, .contrast, $0)
        }
      }
      if let value = target.volume {
        ControlSlider(key: .volume, value: value) { link.setRemote(peer, target, .volume, $0) }
          .accessibilityLabel(target.isSystemOutput ? "Sound volume" : "Monitor volume")
      }
      if let muted = target.muted {
        Toggle(
          target.isSystemOutput ? "Mute" : "Mute monitor",
          isOn: Binding(
            get: { muted }, set: { link.setRemote(peer, target, .mute, $0 ? 1 : 0) })
        )
        .toggleStyle(.switch).controlSize(.small)
      }
    }.id(target.id)
  }
}

struct PrivacyButton: View {
  var body: some View {
    Button("Accessibility settings", systemImage: "hand.raised") {
      if let url = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
      {
        NSWorkspace.shared.open(url)
      }
    }.buttonStyle(.link).font(.callout)
  }
}

extension LinkModel {
  fileprivate func status(_ peer: TrustedPeer) -> String {
    guard peer.enabled else { return "Paused" }
    guard online.contains(peer.id) else { return "Waiting" }
    return peer.receiving ? "Receiving" : "Connected"
  }

  var shortStatus: String {
    if pausedAll { return "Paused" }
    switch state {
    case .inviting: return "Pairing"
    case .connecting: return "Connecting…"
    case .controlling: return "Controlling"
    default:
      if online.count > 1 { return "\(online.count) linked" }
      if let active = peers.first(where: { online.contains($0.id) }) { return status(active) }
      if peers.isEmpty { return "Not linked" }
      return peers.contains(where: { $0.enabled }) ? "Waiting" : "Paused"
    }
  }
}

extension Text {
  func supporting() -> some View {
    font(.callout).foregroundStyle(.primary.opacity(0.76)).fixedSize(
      horizontal: false, vertical: true)
  }
}
