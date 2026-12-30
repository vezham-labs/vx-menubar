import AppKit
import LinkKit
import SwiftUI

struct LinkView: View {
  @ObservedObject var link: LinkModel
  var availableHeight: CGFloat = 530
  @State private var contentHeight: CGFloat = 530

  private var selected: TrustedPeer? {
    link.peers.first { $0.id == link.selected } ?? link.peers.first
  }

  var body: some View {
    // vx-bot/NOTE: The hosting panel asks for an unconstrained fitting size.
    // Measure the cards inside the scroll view to keep the footer outside the viewport.
    ScrollView {
      modules.onGeometryChange(for: CGFloat.self) {
        $0.size.height
      } action: {
        contentHeight = ceil($0)
      }
    }
    .frame(width: 292, height: min(contentHeight, availableHeight))
    .clipped()
    .panelGlassViewport()
    .scrollBounceBehavior(.basedOnSize)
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
      if let failure = link.inputFailure, !link.pausedAll {
        VStack(alignment: .leading, spacing: 8) {
          Text(failure.message).font(.callout).foregroundStyle(.orange)
            .fixedSize(horizontal: false, vertical: true)
          Button("Retry input", action: link.retryInput).buttonStyle(.glass)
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
          Text("Link a Mac").tag(false)
          Text("Receive here").tag(true)
        }.labelsHidden().pickerStyle(.segmented).controlSize(.large)
        if link.receiver {
          if let error = link.invitationError {
            Label(error, systemImage: "clock.badge.exclamationmark")
              .font(.callout.weight(.medium)).fixedSize(horizontal: false, vertical: true)
            LocalNetworkHelp()
          }
          Text(
            "The paired Mac can adjust this Mac’s displays and sound. Only share the key with a Mac you trust."
          ).supporting()
          Toggle("Allow control of this Mac", isOn: $link.allowInput)
            .toggleStyle(.switch).controlSize(.small)
          if link.allowInput {
            Text("The paired Mac can type, click and use gestures on this Mac.").supporting()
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
          ? "Allows display, sound, keyboard and pointer control. Transfers require approval."
          : "Allows display and sound control. Transfers require approval."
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
    if let title = link.discoveryState?.helpTitle {
      LocalNetworkHelp(title: title, retry: link.retryDiscovery)
    }
    SecureField("One-time key", text: $link.code)
      .textFieldStyle(.roundedBorder).controlSize(.large)
    Toggle("Control the other Mac", isOn: $link.allowInput)
      .toggleStyle(.switch).controlSize(.small)
    if link.allowInput {
      Text("Choose the switching edge in Panel after pairing.").supporting()
    }
    let hasTarget =
      link.service.isEmpty
      ? !link.host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      : link.nearby.contains(link.service)
    Button("Pair Mac", action: link.connect)
      .buttonStyle(.glassProminent).controlSize(.large).frame(maxWidth: .infinity)
      .disabled(!hasTarget || Channel.normalize(link.code).count != 24)
  }
}

private struct SavedMac: View {
  @ObservedObject var link: LinkModel
  let peer: TrustedPeer
  @State private var confirming = false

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
            Text("\(mac.name) · \(link.status(mac))")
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
        if peer.enabled {
          if !connected { LocalNetworkHelp() }
          Toggle(
            "Try direct Wi-Fi",
            isOn: Binding(
              get: { link.directWiFi.contains(peer.id) },
              set: { link.setDirectWiFi(peer, enabled: $0) })
          )
          .help("Turn this on for this pair on both Macs. Changing it reconnects Link.")
          if link.directWiFi.contains(peer.id) {
            switch link.transport(for: peer) {
            case .directWiFi: Text("Using direct Wi-Fi").supporting()
            case .localNetwork:
              Text("Using the local network. Enable direct Wi-Fi on both Macs to try it.")
                .supporting()
            case .unknown:
              Text("Enable on both Macs. Link can still use the local network.").supporting()
            }
          }
        }
      }
    }.panelCard()

    if !confirming && peer.enabled {
      HeadlessControl(access: link.headless, peer: peer).panelCard()
      InputSharing(link: link, peer: peer)
    }
  }
}

private struct InputSharing: View {
  @ObservedObject var link: LinkModel
  let peer: TrustedPeer

  private var sending: Bool { peer.sendsInput(link.reverseInput) }
  private var accepting: Bool { peer.acceptsInput(link.reverseInput) }

  var body: some View {
    VStack(alignment: .leading, spacing: 9) {
      Label("Keyboard & Trackpad", systemImage: "keyboard").moduleTitle()
      Toggle("Control the other Mac", isOn: direction(sending: true))
      Toggle("Allow control of this Mac", isOn: direction(sending: false))
      if !sending && !accepting {
        Text("Keyboard and pointer sharing is off.").supporting()
      } else if !link.accessible {
        Text("Allow Panel in Accessibility to share the keyboard and pointer.").supporting()
        PrivacyButton()
      } else if !link.inputBlocked, let lock = link.secureInputLock(for: peer) {
        SecureInputDetails(
          lock: lock, peer: peer.name, localApp: link.localSecureApp,
          remoteApp: link.remoteSecureApps[peer.id])
      } else if !link.inputBlocked {
        if accepting {
          Text("This Mac accepts typing and clicks from \(peer.name).").supporting()
        }
        if sending {
          if link.online.contains(peer.id) && !link.availableInput.contains(peer.id) {
            Text("On the other Mac, enable “Allow control of this Mac” and check Accessibility.")
              .supporting()
          } else {
            Text(
              "Cross the \(peer.edge.positionName) edge to switch. Return through the other Mac’s \(peer.edge.opposite.positionName) edge."
            ).supporting()
          }
          Text("Disconnect Universal Control on the same edge to prevent conflicts.").supporting()
          Text("While controlling, press ⌃⌥⌘⌫ to pause all Macs.").supporting()
            .accessibilityLabel(
              "While controlling, press Control Option Command Delete to pause all Macs.")
        }
      }
      if sending || accepting {
        Divider()
        Toggle(
          "Share Secure Input app name",
          isOn: Binding(
            get: { link.sharingSecureApp.contains(peer.id) },
            set: { link.setShareSecureApp(peer.id, enabled: $0) }))
        Text("Send this Mac’s reported app name to \(peer.name) only during Secure Input.")
          .supporting()
      }
    }
    .toggleStyle(.switch).controlSize(.small).panelCard()
  }

  private func direction(sending: Bool) -> Binding<Bool> {
    Binding(
      get: { sending ? self.sending : accepting },
      set: { value in
        if sending == peer.receiving {
          link.setReverseInput(peer, value)
        } else {
          link.setInput(peer, value)
        }
      })
  }
}

private struct SecureInputDetails: View {
  @Environment(\.colorScheme) private var scheme
  let lock: KeyboardLock
  let peer: String
  let localApp: String?
  let remoteApp: String?

  var body: some View {
    Divider()
    Text("Keyboard sharing paused").font(.callout.weight(.semibold))
    if lock.local { row("This Mac", localApp, KeyboardLock.amber(scheme)) }
    if lock.remote { row(peer, remoteApp, KeyboardLock.blue(scheme)) }
    Text("The pointer still works. App names are reported by macOS.").supporting()
    if lock.remote && remoteApp == nil {
      Text("To see the app, check app name sharing in Link on \(peer).").supporting()
    }
  }

  private func row(_ device: String, _ name: String?, _ color: Color) -> some View {
    HStack(spacing: 6) {
      Image(systemName: "lock.fill").foregroundStyle(color).accessibilityHidden(true)
      Text(device).lineLimit(1).truncationMode(.middle).help(device)
      Spacer(minLength: 2)
      if let name {
        if let icon = NSWorkspace.shared.runningApplications.first(where: {
          $0.localizedName == name
        })?.icon {
          Image(nsImage: icon).resizable().frame(width: 18, height: 18).accessibilityHidden(true)
        }
        Text(name).lineLimit(1).help(name).privacySensitive()
      } else {
        Text("App unavailable").foregroundStyle(.secondary)
      }
    }
    .font(.callout.weight(.medium))
    .accessibilityElement(children: .combine)
  }
}

extension LinkDiscovery.State {
  var helpTitle: String? {
    switch self {
    case .policyDenied: "Local Network access is blocked"
    case .waiting: "Waiting for the network"
    case .failed: "Can’t search for Macs"
    case .ready(let names): names.isEmpty ? "No Mac listed?" : nil
    }
  }
}

private struct LocalNetworkHelp: View {
  var title: String?
  var retry: (() -> Void)?

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      if let title { Text(title).font(.callout.weight(.semibold)) }
      Text("On both Macs, turn on Panel in System Settings → Privacy & Security → Local Network.")
        .supporting()
      HStack {
        Button("Privacy & Security", systemImage: "gearshape") {
          if let url = URL(
            string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork")
          {
            NSWorkspace.shared.open(url)
          }
        }
        .buttonStyle(.link)
        .accessibilityHint("Opens System Settings. Choose Local Network and turn on Panel.")
        if let retry {
          Spacer()
          Button("Search Again", action: retry).buttonStyle(.glass).controlSize(.small)
        }
      }.font(.callout)
    }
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
    if controllingID == peer.id { return "Controlling" }
    if receivingID == peer.id { return "Receiving input" }
    if inputBlocked && (peer.sendsInput(reverseInput) || peer.acceptsInput(reverseInput)) {
      return "Input paused"
    }
    if secureInputLock(for: peer) != nil { return "Secure Input" }
    return "Connected"
  }

  var shortStatus: String {
    if pausedAll { return "Paused" }
    if controllingID != nil { return "Controlling" }
    if receivingID != nil { return "Receiving" }
    if inputBlocked { return "Input paused" }
    if menuStatus.state.lock != nil { return "Secure Input" }
    switch state {
    case .inviting: return "Pairing"
    case .connecting: return "Connecting…"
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
