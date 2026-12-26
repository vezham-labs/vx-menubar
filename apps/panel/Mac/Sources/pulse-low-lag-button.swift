import SwiftUI

struct PulseLowLagButton: View {
  @ObservedObject var lag: PulseLowLag
  let linked: Bool
  @State private var confirming = false

  var body: some View {
    Button {
      switch lag.phase {
      case .off: confirming = lag.canStart(linked: linked)
      case .retry: confirming = true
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
    .alert(
      lag.phase == .retry ? "Restore AWDL?" : "Try Low Lag for 15 minutes?",
      isPresented: $confirming
    ) {
      Button("Cancel", role: .cancel) {}
      Button(lag.phase == .retry ? "Restore" : "Pause AWDL") { lag.confirm(linked: linked) }
    } message: {
      if lag.phase == .retry {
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
