import SwiftUI

struct PulseAlertSettings: View {
  @ObservedObject var alerts: PulseAlerts

  var body: some View {
    Section("Pulse alerts") {
      ForEach(PulseAlert.allCases, id: \.self) { kind in
        Toggle(
          kind.title,
          isOn: Binding(
            get: { alerts.enabled.contains(kind) }, set: { alerts.set(kind, enabled: $0) }))
      }
      .disabled(alerts.checking)
      PulseAlertCheckView(muted: alerts.muted)
      if alerts.blocked {
        Text("Allow Panel notifications in System Settings to receive alerts.")
          .font(.callout).foregroundStyle(.secondary)
      }
      Text(
        "Alerts appear below 20% on supported Bluetooth accessories, or when the startup disk has less than both 10% and 30 GB free."
      ).font(.caption).foregroundStyle(.secondary)
      Text(
        "Panel checks activity without recording. When macOS identifies the app, use the notification’s Mute action to silence its camera and microphone alerts."
      ).font(.caption).foregroundStyle(.secondary)
    }
    .onAppear { alerts.refresh() }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification))
    {
      _ in alerts.refresh()
    }

    if !alerts.muted.isEmpty {
      Section("Muted apps") {
        ForEach(alerts.muted.sorted(), id: \.self) { id in
          LabeledContent(PulseAlerts.appName(id)) {
            Button("Unmute") { alerts.mute(id, muted: false) }
          }.help(id)
        }
      }
    }
  }
}
