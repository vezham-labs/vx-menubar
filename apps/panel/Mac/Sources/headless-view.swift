import LinkKit
import SwiftUI

private struct SharingModePicker: View {
  @Binding var selection: ScreenSharingMode

  var body: some View {
    Picker("Sharing type", selection: $selection) {
      ForEach(ScreenSharingMode.allCases, id: \.self) { mode in
        Text(mode.title).tag(mode)
      }
    }.pickerStyle(.menu)
  }
}

struct HeadlessControl: View {
  @ObservedObject var access: HeadlessAccess
  let peer: TrustedPeer

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Label("Headless Access", systemImage: "rectangle.on.rectangle").moduleTitle()
        Spacer()
        Button(access.saved[peer.id] == nil ? "Set Up…" : "Edit…") { access.configure(peer) }
          .buttonStyle(.borderless).controlSize(.small)
          .disabled(access.busy.contains(peer.id))
      }
      if let mac = access.saved[peer.id] {
        Text("\(mac.user)@\(mac.host)").lineLimit(1).truncationMode(.middle).font(.callout)
        SharingModePicker(
          selection: Binding(
            get: { mac.sharingMode },
            set: { access.setSharingMode(peer.id, $0) }
          )
        ).controlSize(.small).disabled(access.busy.contains(peer.id))
        Toggle(
          "Connect after restart",
          isOn: Binding(
            get: { access.saved[peer.id]?.automatic == true },
            set: { access.setAutomatic(peer.id, $0) }
          )
        ).controlSize(.small).toggleStyle(.switch)
        Button("Open Screen Sharing") { access.openScreenSharing(peer.id) }
          .buttonStyle(.glass).disabled(access.busy.contains(peer.id))
        HStack {
          if access.busy.contains(peer.id) {
            ProgressView().controlSize(.small)
            Button("Cancel") { access.cancel(peer.id) }.buttonStyle(.glass)
          } else {
            Button(access.recovery.contains(peer.id) ? "Retry" : "Unlock & Connect") {
              access.connect(peer.id)
            }.buttonStyle(.glass)
          }
          if access.recovery.contains(peer.id) {
            Button("Sign In Once…") { access.configure(peer, once: true) }.buttonStyle(.glass)
          }
        }
      }
      if let message = access.messages[peer.id] { Text(message).supporting() }
      if access.unverifiedSharing.contains(peer.id) {
        Button("Open Screen Sharing App…") { access.openSharingApp(peer.id) }.buttonStyle(.glass)
      }
    }
  }
}

struct HeadlessSetup: View {
  @ObservedObject var access: HeadlessAccess
  let peer: TrustedPeer
  let once: Bool
  @State private var password = ""
  @State private var automatic = true
  @State private var mode: ScreenSharingMode = .standard
  @State private var confirmed: HeadlessIdentity?
  @State private var failure: String?
  @State private var work: Task<Void, Never>?
  @State private var local: HeadlessIdentity?
  @State private var sent = false
  @State private var sharing = false

  private var mac: HeadlessMac? { access.saved[peer.id] }
  private var offer: HeadlessIdentity? { access.offers[peer.id] }
  private var ready: Bool {
    if once { return mac != nil && access.recovery.contains(peer.id) }
    return mac != nil || (offer != nil && confirmed == offer)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Label(
        once ? "Sign In Once" : "Headless Access", systemImage: "desktopcomputer.and.arrow.down"
      )
      .font(.title3.bold())
      if let mac {
        account(mac.user, mac.host, mac.fingerprint)
      } else if let offer {
        account(offer.user, offer.host, offer.fingerprint)
        Toggle(
          "I compared this fingerprint on both Macs and it matches",
          isOn: Binding(
            get: { confirmed == offer }, set: { confirmed = $0 ? offer : nil }
          )
        ).toggleStyle(.checkbox).disabled(work != nil)
      } else {
        Text("To connect to \(peer.name)").font(.headline)
        Text(
          "1. On that Mac, enable Remote Login and Screen Sharing in System Settings → General → Sharing.\n2. In Panel → Link, select this Mac and open Headless Access → Set Up.\n3. Choose “Set up this Mac for remote access” and send the setup details."
        )
        .fixedSize(horizontal: false, vertical: true)
        Text(
          access.online.contains(peer.id)
            ? "Waiting for setup details…" : "Connect both Macs in Link to exchange details."
        ).supporting()
      }
      if ready {
        Form {
          SecureField("Remote password", text: $password)
          if !once {
            SharingModePicker(selection: $mode)
            Toggle("Connect after restart", isOn: $automatic)
          }
        }.textFieldStyle(.roundedBorder).disabled(work != nil)
        Text(
          once
            ? "Enter the remote Mac’s password for one SSH sign-in. Panel won’t save it or change the saved login. Sign in manually at the lock screen."
            : "Panel protects this login on this Mac. Approve FileVault unlock with Touch ID or this Mac’s password. Apple Screen Sharing can remember its own login. Sign in manually at the remote lock screen."
        ).supporting()
      }
      if !once {
        Divider()
        DisclosureGroup("Set up this Mac for remote access", isExpanded: $sharing) {
          VStack(alignment: .leading, spacing: 8) {
            Text(
              "Enable Remote Login and Screen Sharing for your account. Send only this Mac’s hostname, account name and public SSH key to \(peer.name)."
            ).supporting()
            if let local {
              account(local.user, local.host, local.fingerprint)
            } else {
              Text("Enable Remote Login, then refresh.").supporting()
            }
            HStack {
              Button("Sharing Settings…") {
                if let url = URL(
                  string: "x-apple.systempreferences:com.apple.Sharing-Settings.extension")
                {
                  NSWorkspace.shared.open(url)
                }
              }
              Button("Refresh") {
                local = HeadlessIdentity.local()
                sent = false
              }
              Spacer()
              Button("Send Setup Details") {
                if let local { sent = access.share(local, with: peer.id) }
                failure = sent ? nil : "Refresh and check the Link connection."
              }.buttonStyle(.glass).disabled(local == nil || !access.online.contains(peer.id))
            }
            if sent {
              Text("Sent. Compare the fingerprint on both Macs within five minutes.").supporting()
            }
          }.padding(.top, 8)
        }.onChange(of: sharing) { _, open in
          if open {
            local = HeadlessIdentity.local()
            sent = false
          }
        }
      }
      if let failure { Text(failure).foregroundStyle(.orange).font(.callout) }
      HStack {
        if mac != nil && !once {
          Button("Remove Login", role: .destructive) {
            do {
              try access.remove(peer.id)
              access.closeSettings()
            } catch { failure = HeadlessError.storage.localizedDescription }
          }.disabled(work != nil)
        }
        Spacer()
        if work != nil { ProgressView().controlSize(.small) }
        Button("Cancel") {
          work?.cancel()
          access.closeSettings()
        }.keyboardShortcut(.cancelAction)
        Button(once ? "Sign In Once" : "Save", action: submit).keyboardShortcut(.defaultAction)
          .disabled(!ready || password.isEmpty || work != nil || access.busy.contains(peer.id))
      }
    }
    .padding(22).frame(width: 510).fixedSize(horizontal: false, vertical: true)
    .onAppear {
      if let mac {
        automatic = mac.automatic
        mode = mac.sharingMode
      }
    }
    .onChange(of: offer) { _, _ in
      confirmed = nil
      password = ""
    }
    .onChange(of: confirmed) { _, _ in password = "" }
    .onDisappear {
      password = ""
      work?.cancel()
    }
  }

  private func account(_ user: String, _ host: String, _ pin: String) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text("\(user)@\(host)").font(.headline)
      Text(pin).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
    }
  }

  private func submit() {
    guard ready, work == nil else { return }
    failure = nil
    var bytes = Data(password.utf8)
    password = ""
    if once {
      access.signInOnce(peer.id, password: bytes)
      bytes.resetBytes(in: bytes.indices)
      access.closeSettings()
      return
    }
    let details = confirmed
    work = Task {
      defer {
        bytes.resetBytes(in: bytes.indices)
        work = nil
      }
      do {
        try await access.save(
          id: peer.id, confirmed: details, password: bytes, automatic: automatic, mode: mode)
        access.closeSettings()
      } catch {
        failure =
          (error as? HeadlessError)?.localizedDescription
          ?? "Setup interrupted. Check the connection and try again."
      }
    }
  }
}

struct LinkSettings: View {
  @ObservedObject var link: LinkModel
  @AppStorage(PreviewTransition.key) private var previewTransition = false
  @AppStorage(PreviewTransition.readyKey) private var previewReady = false

  var body: some View {
    Form {
      if link.peers.isEmpty {
        Text("Pair a Mac from Panel → Link first.")
      } else if link.pausedAll {
        Text("Resume Link to use Screen Sharing.")
      } else {
        ForEach(link.peers) { peer in
          Section(peer.name) {
            if peer.enabled {
              HeadlessControl(access: link.headless, peer: peer)
            } else {
              Text("Resume this Mac in Link to connect.")
            }
          }
        }
      }
      Section {
        Toggle("Smooth Two Pages turns in Preview", isOn: $previewTransition)
        if previewTransition {
          Toggle("Keep a frame ready before swiping", isOn: $previewReady)
        }
        if previewTransition,
          let settings = URL(
            string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
        {
          Button("Screen Recording Settings…") { NSWorkspace.shared.open(settings) }
        }
      } header: {
        Text("Receiving swipes on this Mac")
      } footer: {
        Text(
          "Experimental. Requires Screen Recording access. Panel briefly holds the previous spread while Preview updates. Images stay in memory on this Mac."
        )
        Text(
          "By default, capture starts when the linked pointer rests on a fitted spread or a swipe begins. Keeping a frame ready captures the front Preview window while a fitted spread is visible and Link can receive input. The recording indicator may appear before you swipe."
        )
      }
    }.formStyle(.grouped)
  }
}
