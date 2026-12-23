import SwiftUI

struct PulseLidControl: View {
  @ObservedObject var session: PulseLidOverride
  var compact = false
  @State private var confirmation: Request?

  private enum Request { case start, restore }

  var body: some View {
    if !compact || session.phase != .off {
      VStack(alignment: .leading, spacing: 5) {
        HStack {
          Label("Closed lid", systemImage: "macbook")
          Spacer()
          switch session.phase {
          case .off:
            Button("Start 15 min…") { confirmation = .start }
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
            Button("Restore sleep…") { confirmation = .restore }
          case .restoring, .stopping:
            Text("Restoring sleep…")
          }
        }.buttonStyle(.glass).controlSize(.small)
        if let message = session.message {
          Text(message).font(.caption).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        if !compact && session.phase == .off {
          Text(
            "Run without an external display while connected to power. This temporarily disables sleep for the whole Mac, including manual Sleep. Keep the Mac uncovered on a hard surface."
          ).supporting()
        } else if session.phase == .active {
          Text("Sleep is disabled. Keep this Mac out of bags and cases.").font(.caption)
        }
      }
      .alert(
        confirmation == .restore
          ? "Restore system sleep?" : "Disable system sleep for up to 15 minutes?",
        isPresented: Binding(get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }),
        presenting: confirmation
      ) { request in
        Button("Cancel", role: .cancel) {}
        if request == .restore {
          Button("Restore sleep") { session.confirm(restoreOnly: true) }
        } else {
          Button("Start 15 minutes", role: .destructive) { session.confirm(restoreOnly: false) }
        }
      } message: { request in
        if request == .restore {
          Text(
            "This enables normal sleep for all users. Check that another app doesn’t need sleep disabled. macOS will ask for administrator approval."
          )
        } else {
          Text(
            "Even manual Sleep will be unavailable. Keep the lid open until the timer starts. Stay connected to power with the battery above 20%. Panel stops on power loss or overheating. If recovery fails, reopen Pulse and choose Restore sleep. macOS will ask for administrator approval."
          )
        }
      }
    }
  }
}
