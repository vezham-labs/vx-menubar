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
      Text(
        "The CPU alert fires once after 30 seconds at 85% or higher. Check Now shows only the current reading."
      )
      .font(.caption).foregroundStyle(.secondary)
      if alerts.blocked {
        Text("Allow Panel notifications in System Settings to receive alerts.")
          .font(.callout).foregroundStyle(.secondary)
      }
      Text(
        "Alerts appear below 20% on supported Bluetooth accessories, or when the startup disk has less than both 10% and 30 GB free."
      ).font(.caption).foregroundStyle(.secondary)
      Text(
        "Panel checks activity without recording. Camera and microphone use detected together for the same app share one alert. Use Mute to silence both for that app."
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
