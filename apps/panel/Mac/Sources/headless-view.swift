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
        Label("Screen Sharing", systemImage: "rectangle.on.rectangle").moduleTitle()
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
        if access.busy.contains(peer.id) {
          HStack {
            ProgressView().controlSize(.small)
            Button("Cancel") { access.cancel(peer.id) }.buttonStyle(.glass)
          }
        } else {
          Button("Open Screen Sharing") { access.connect(peer.id) }.buttonStyle(.glass)
        }
      }
      if let message = access.messages[peer.id] { Text(message).supporting() }
    }
  }
}

struct HeadlessSetup: View {
  @ObservedObject var access: HeadlessAccess
  let peer: TrustedPeer
  @State private var host = ""
  @State private var user = ""
  @State private var password = ""
  @State private var automatic = true
  @State private var mode: ScreenSharingMode = .standard
  @State private var failure: String?
  @State private var work: Task<Void, Never>?

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Label("Connect after restart", systemImage: "desktopcomputer.and.arrow.down").font(
        .title3.bold())
      Text(
        "Enable Remote Login and Screen Sharing on \(peer.name). Verify its SSH host key in Terminal first."
      ).supporting()
      Form {
        TextField("Local hostname", text: $host, prompt: Text("mac-mini.local"))
        TextField("Account name", text: $user)
        SecureField("Remote password", text: $password)
        SharingModePicker(selection: $mode)
        Toggle("Connect after restart", isOn: $automatic)
      }.textFieldStyle(.roundedBorder).disabled(work != nil)
      Text(
        "Panel protects this login on this Mac. Approve FileVault unlock with Touch ID or this Mac’s password. Sign in manually at the remote Mac’s lock screen."
      ).supporting()
      if let failure { Text(failure).foregroundStyle(.orange).font(.callout) }
      HStack {
        if access.saved[peer.id] != nil {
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
        Button("Save", action: submit).keyboardShortcut(.defaultAction)
          .disabled(host.isEmpty || user.isEmpty || password.isEmpty || work != nil)
      }
    }
    .padding(22).frame(width: 440).fixedSize(horizontal: false, vertical: true)
    .onAppear {
      if let mac = access.saved[peer.id] {
        host = mac.host
        user = mac.user
        automatic = mac.automatic
        mode = mac.sharingMode
      }
    }
    .onDisappear {
      password = ""
      work?.cancel()
    }
  }

  private func submit() {
    failure = nil
    let address = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let name = user.trimmingCharacters(in: .whitespacesAndNewlines)
    var bytes = Data(password.utf8)
    password = ""
    work = Task {
      defer {
        bytes.resetBytes(in: bytes.indices)
        work = nil
      }
      do {
        try await access.save(
          id: peer.id, host: address, user: name, password: bytes, automatic: automatic,
          mode: mode)
        access.closeSettings()
      } catch {
        failure =
          (error as? HeadlessError)?.localizedDescription
          ?? HeadlessError.storage.localizedDescription
      }
    }
  }
}

struct LinkSettings: View {
  @ObservedObject var link: LinkModel
  @AppStorage(PreviewTransition.key) private var previewTransition = false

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
          "Experimental. Requires Screen Recording permission for Panel. When a linked pointer rests on a fitted spread or starts a swipe, Panel briefly captures the front Preview window to hide page flashes. Images stay in memory on this Mac."
        )
      }
    }.formStyle(.grouped)
  }
}
