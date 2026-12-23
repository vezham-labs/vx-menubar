import AppKit
import Combine
import IOKit.ps
import SwiftUI
import notify

// vx-bot/NOTE: AC loss and thermal pressure need a prompt response even while the
// dashboard is closed. The session timer still checks for missed events.
@MainActor
final class PulseDeskMonitor {
  private var powerToken: Int32?
  private var events: AnyCancellable?

  init(changed: @escaping @MainActor @Sendable () -> Void) {
    var token: Int32 = 0
    let result = notify_register_dispatch(kIOPSNotifyPowerSource, &token, .main) { _ in
      MainActor.assumeIsolated { changed() }
    }
    if result == NOTIFY_STATUS_OK { powerToken = token }
    let center = NotificationCenter.default
    events = Publishers.Merge3(
      center.publisher(for: NSApplication.didChangeScreenParametersNotification),
      center.publisher(for: ProcessInfo.thermalStateDidChangeNotification),
      NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
    )
    .receive(on: DispatchQueue.main)
    .sink { _ in MainActor.assumeIsolated { changed() } }
  }

  isolated deinit {
    if let powerToken { notify_cancel(powerToken) }
  }
}

struct PulseDeskReadiness: View {
  @State private var state: PulseDeskState?
  @State private var monitor: PulseDeskMonitor?

  var body: some View {
    Text(state?.readiness ?? "Checking power and displays…").supporting()
      .onAppear {
        state = .current()
        monitor = PulseDeskMonitor { [state = $state] in state.wrappedValue = .current() }
      }
      .onDisappear { monitor = nil }
  }
}
