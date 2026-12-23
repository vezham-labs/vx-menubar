import CoreWLAN

// vx-bot/NOTE: Listen for changes without requesting the Wi-Fi name, access
// point identity or location. Only observe Wi-Fi hardware, never awdl0.
@MainActor
final class PulseWiFiWatch: NSObject, CWEventDelegate {
  private let client: CWWiFiClient
  private let interfaces: Set<String>
  private let changed: @MainActor () -> Void

  init(changed: @escaping @MainActor () -> Void) throws {
    let instance: CWWiFiClient? = CWWiFiClient()
    guard let instance, let names = instance.interfaceNames(), !names.isEmpty else {
      throw CocoaError(.featureUnsupported)
    }
    client = instance
    interfaces = Set(names)
    self.changed = changed
    super.init()
    client.delegate = self
    try client.startMonitoringEvent(with: .linkDidChange)
    try client.startMonitoringEvent(with: .ssidDidChange)
  }

  isolated deinit {
    client.delegate = nil
    try? client.stopMonitoringAllEvents()
  }

  nonisolated func ssidDidChangeForWiFiInterface(withName name: String) { update(name) }

  nonisolated func linkDidChangeForWiFiInterface(withName name: String) { update(name) }

  nonisolated func clientConnectionInvalidated() { update(nil) }

  nonisolated func clientConnectionInterrupted() { update(nil) }

  nonisolated private func update(_ name: String?) {
    Task { @MainActor [weak self] in
      guard let self, name.map(interfaces.contains) ?? true else { return }
      changed()
    }
  }
}
