import SwiftUI

struct PulseLowLagButton: View {
  @ObservedObject var lag: PulseLowLag
  let linked: Bool
  @State private var confirmation: PulseLowLag.Request?

  var body: some View {
    Button {
      switch lag.phase {
      case .off:
        if lag.canStart(linked: linked) { confirmation = .pause }
      case .retry: confirmation = .restore
      case .requesting, .active: lag.stop()
      case .stopping, .restoring: break
      }
    } label: {
      Text(title).font(.system(size: 10, weight: .medium))
        .foregroundStyle(lag.phase == .active ? Color.accentColor : .primary)
    }
    .buttonStyle(.glass).controlSize(.mini)
    .disabled(lag.phase == .stopping || lag.phase == .restoring)
    .help("Temporarily pause peer-to-peer Wi-Fi to check for lag")
    .onChange(of: lag.phase) { confirmation = nil }
    .alert(
      confirmation == .restore ? "Restore AWDL?" : "Try Low Lag for 15 minutes?",
      isPresented: Binding(get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }),
      presenting: confirmation
    ) { request in
      Button("Cancel", role: .cancel) {}
      Button(request == .restore ? "Restore" : "Pause AWDL") {
        lag.confirm(request, linked: linked)
      }
    } message: { request in
      if request == .restore {
        Text(
          "Panel couldn’t confirm whether peer-to-peer Wi-Fi is on. Restore asks for administrator approval to enable it. Cancel if another app needs it off."
        )
      } else {
        Text(
          "Pausing peer-to-peer Wi-Fi (AWDL) interrupts AirDrop and may affect AirPlay, Handoff and Universal Control. It may not reduce lag. macOS will ask for administrator approval for osascript. Panel restores AWDL when Wi-Fi changes, Link connects, you stop or quit, the Mac sleeps, or 15 minutes pass."
        )
      }
    }
    .alert(
      "Low Lag",
      isPresented: Binding(
        get: { lag.message != nil }, set: { if !$0 { lag.message = nil } })
    ) {
      Button("OK") { lag.message = nil }
    } message: {
      Text(lag.message ?? "")
    }
  }

  private var title: String {
    switch lag.phase {
    case .off: "Low Lag"
    case .requesting: "Cancel"
    case .active: "Stop"
    case .stopping, .restoring: "Restoring…"
    case .retry: "Restore"
    }
  }
}

struct PulseLowLagRecovery: View {
  @ObservedObject var lag: PulseLowLag
  let linked: Bool

  var body: some View {
    if lag.needsRecoveryControl {
      HStack {
        Label("Low Lag", systemImage: "wifi")
        Spacer()
        PulseLowLagButton(lag: lag, linked: linked)
      }.panelCard()
    }
  }
}
