import AppKit
import DisplayKit
import LinkKit
import SwiftUI

struct LinkView: View {
  @ObservedObject var link: LinkModel
  @State private var receiver = false
  var body: some View {
    VStack(alignment: .leading, spacing: 13) {
      if link.state == .idle {
        Picker("Role", selection: $receiver) {
          Text("Control a Mac").tag(false)
          Text("Receive here").tag(true)
        }.labelsHidden().pickerStyle(.segmented).controlSize(.large).frame(maxWidth: .infinity)
        if receiver {
          Label("Use this Mac as the receiver", systemImage: "desktopcomputer").font(.headline)
          Text(
            "Anyone with this one-time key can control this desktop and its display. Only share it with your own Mac."
          ).supporting()
          Button("Create pairing key", action: link.invite).buttonStyle(.glassProminent)
            .controlSize(.large).frame(maxWidth: .infinity)
        } else {
          Text("On the other Mac, choose Link → Receive here to create a pairing key.")
            .supporting()
          TextField("Host name or IP address", text: $link.host)
            .textFieldStyle(.roundedBorder).controlSize(.large)
          SecureField("One-time key", text: $link.code).textFieldStyle(.roundedBorder).controlSize(
            .large)
          Picker("Right edge", selection: $link.edge) {
            ForEach(Edge.allCases, id: \.self) { Text($0.rawValue).tag($0) }
          }
          Button("Connect", action: link.connect).buttonStyle(.glassProminent).controlSize(.large)
            .frame(maxWidth: .infinity)
            .disabled(link.host.isEmpty || Channel.normalize(link.code).count != 24)
        }
        Text(
          "Both Macs need Accessibility access and a connection to the same local network."
        ).supporting()
      } else {
        HStack {
          Image(systemName: "lock.shield.fill").foregroundStyle(.teal).font(.title2)
          Text(stateTitle).font(.headline)
          Spacer()
          if link.state == .connecting || link.state == .inviting {
            ProgressView().controlSize(.small)
          }
        }
        if link.state == .inviting {
          Text(
            "On the controller, enter this host and key within two minutes. Keep this key private."
          ).supporting()
          Text(link.localHost).font(.body.monospaced()).textSelection(.enabled)
          let characters = Array(link.code)
          Text(
            stride(from: 0, to: characters.count, by: 6).map {
              String(characters[$0..<min($0 + 6, characters.count)])
            }.joined(separator: " ")
          )
          .font(.system(size: 15, weight: .semibold, design: .monospaced)).minimumScaleFactor(0.7)
          .lineLimit(1)
        } else if link.state == .receiving {
          Text(
            "The paired Mac can control your keyboard and pointer. Move through the left edge to return."
          ).supporting()
        } else {
          Text(link.host).lineLimit(1)
          if !link.remote.isEmpty {
            VStack(spacing: 12) {
              ForEach([Control.brightness, .contrast, .volume], id: \.self) { key in
                if let value = link.remote[key] {
                  ControlSlider(key: key, value: value) { link.setRemote(key, $0) }
                }
              }
            }
          }
          Text(
            "Move through the right edge (\(link.edge.rawValue.lowercased())) to switch. Press Esc or cross the other Mac’s left edge to return."
          ).supporting()
        }
        Button("End session", role: .destructive) { link.stop() }
      }
      if !link.notice.isEmpty {
        Text(link.notice).foregroundStyle(.orange).font(.callout).fixedSize(
          horizontal: false, vertical: true)
      }
      PrivacyButton()
    }.panelCard()
  }
  private var stateTitle: String {
    switch link.state {
    case .inviting: "Waiting for controller"
    case .connecting: "Connecting…"
    case .receiving: "Receiving input"
    case .linked: "Ready to switch"
    case .controlling: "Controlling remote Mac"
    case .idle: "Link"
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
  var shortStatus: String {
    switch state {
    case .idle: "Not linked"
    case .inviting: "Waiting"
    case .connecting: "Connecting…"
    case .receiving: "Receiving"
    case .linked: "Connected"
    case .controlling: "Controlling"
    }
  }
}

extension Text {
  func supporting() -> some View {
    font(.callout).foregroundStyle(.primary.opacity(0.76)).fixedSize(
      horizontal: false, vertical: true)
  }
}
