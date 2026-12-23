import SwiftUI
import UserNotifications

// vx-bot/NOTE: A one-shot check has its own gate. It must neither consume the next
// scheduled alert nor request permission, enable monitoring or persist readings.
struct PulseAlertCheck: Equatable {
  let kind: PulseAlert
  let summary: String
  let triggered: Bool

  init(_ kind: PulseAlert, _ reading: PulseReading?, muted: Set<String>) {
    self.kind = kind
    var gate = PulseAlertGate()
    let notices = gate.changes(kind, reading: reading, muted: muted)
    triggered = !notices.isEmpty
    switch reading {
    case .recording(let apps):
      if apps.isEmpty {
        summary = "Idle"
      } else {
        summary = triggered ? "In use" : "In use · Muted"
      }
    case .batteries(let levels):
      if let level = levels.values.min() {
        summary = "Lowest battery \(level)%"
      } else {
        summary = "No reported levels"
      }
    case .cpu(let usage, _) where (0...100).contains(usage):
      summary = String(format: "%.1f%% now", usage)
    case .disk(let free, let total) where free >= 0 && free <= total && total > 0:
      summary = ByteCountFormatter.string(fromByteCount: free, countStyle: .file) + " free"
    default:
      summary = "Unavailable"
    }
  }

  var name: String {
    switch kind {
    case .camera: "Camera"
    case .microphone: "Microphone"
    case .battery: "Bluetooth"
    case .cpu: "CPU"
    case .disk: "Startup disk"
    case .awake: "Awake"
    }
  }
}

struct PulseAlertCheckView: View {
  let muted: Set<String>
  @State private var checking = false
  @State private var results: [PulseAlertCheck] = []
  @State private var delivery = ""

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack {
        Button("Check Now") { checking = true }.disabled(checking)
        if checking { ProgressView().controlSize(.small) }
        Text("Checks each condition once without sending notifications.")
          .font(.caption).foregroundStyle(.secondary)
      }
      if !results.isEmpty {
        ForEach(results, id: \.kind) { result in
          LabeledContent(result.name) {
            if result.triggered {
              Label(result.summary, systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange).accessibilityHint("Meets alert condition")
            } else {
              Text(result.summary)
            }
          }
        }
        Text(delivery).font(.callout).foregroundStyle(.secondary)
      }
    }
    .task(id: checking) {
      guard checking else { return }
      defer { checking = false }
      results = []
      let source = PulseAlertReader()
      var checks: [PulseAlertCheck] = []
      for kind in PulseAlert.readings {
        guard !Task.isCancelled else { return }
        let reading = await source.read(kind)
        checks.append(PulseAlertCheck(kind, reading, muted: muted))
      }
      let settings = await UNUserNotificationCenter.current().notificationSettings()
      guard !Task.isCancelled else { return }
      switch settings.authorizationStatus {
      case .authorized:
        delivery =
          settings.alertSetting == .enabled
          ? "macOS notifications are allowed." : "macOS banners are turned off for Panel."
      case .notDetermined:
        delivery =
          "Notification access hasn’t been requested. Enabling an alert asks for permission."
      case .denied:
        delivery = "Notifications are off for Panel in System Settings."
      default:
        delivery = "macOS may deliver notifications quietly."
      }
      results = checks
    }
  }
}
