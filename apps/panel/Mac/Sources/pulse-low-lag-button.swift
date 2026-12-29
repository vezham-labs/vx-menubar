import SwiftUI

// Only offer recovery when an earlier request left a pending change.
struct PulseLowLagRecovery: View {
  @ObservedObject var lag: PulseLowLag
  let linked: Bool
  @State private var confirmRestore = false

  var body: some View {
    if lag.needsRecoveryControl {
      VStack(alignment: .leading, spacing: 5) {
        HStack {
          Label("Peer-to-peer Wi-Fi", systemImage: "wifi")
          Spacer()
          switch lag.phase {
          case .retry:
            Button("Restore…") { confirmRestore = true }
          case .requesting, .active:
            Button("Stop") { lag.stop() }
          case .restoring, .stopping:
            Text("Restoring…")
          case .off:
            Button("Dismiss") { lag.message = nil }
          }
        }.buttonStyle(.glass).controlSize(.small)
        if let message = lag.message {
          Text(message).font(.caption).foregroundStyle(.secondary).fixedSize(
            horizontal: false, vertical: true)
        }
      }
      .panelCard()
      .onChange(of: lag.phase) { confirmRestore = false }
      .alert("Restore peer-to-peer Wi-Fi?", isPresented: $confirmRestore) {
        Button("Cancel", role: .cancel) {}
        Button("Restore") { lag.confirm(.restore, linked: linked) }
      } message: {
        Text(
          "Panel couldn’t confirm whether peer-to-peer Wi-Fi is on. Restore asks for administrator approval to enable it. Cancel if another app needs it off."
        )
      }
    }
  }
}
