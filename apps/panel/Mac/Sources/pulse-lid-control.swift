import SwiftUI

struct PulseLidControl: View {
  @ObservedObject var session: PulseLidOverride
  @State private var confirmRestore = false

  var body: some View {
    if session.phase != .off {
      VStack(alignment: .leading, spacing: 5) {
        HStack {
          Label("System sleep", systemImage: "macbook")
          Spacer()
          switch session.phase {
          case .off:
            EmptyView()
          case .requesting:
            Button("Cancel request") { session.stop() }
          case .active:
            if let end = session.deadline {
              TimelineView(.periodic(from: .now, by: 1)) { tick in
                Text(PulseAwakeButton.remaining(end.timeIntervalSince(tick.date)))
                  .monospacedDigit()
              }
            }
            Button("Stop") { session.stop() }
          case .recovery:
            Button("Restore sleep…") { confirmRestore = true }
          case .restoring, .stopping:
            Text("Restoring sleep…")
          }
        }.buttonStyle(.glass).controlSize(.small)
        if let message = session.message {
          Text(message).font(.caption).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        if session.phase == .active {
          Text("Sleep is disabled. Keep this Mac out of bags and cases.").supporting()
        }
      }
      .onChange(of: session.phase) { confirmRestore = false }
      .alert("Restore system sleep?", isPresented: $confirmRestore) {
        Button("Cancel", role: .cancel) {}
        Button("Restore sleep") { session.confirm(restoreOnly: true) }
      } message: {
        Text(
          "This enables normal sleep for all users. Check that another app doesn’t need sleep disabled. macOS will ask for administrator approval."
        )
      }
    }
  }
}
