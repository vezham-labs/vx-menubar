import SwiftUI

struct PulseDrives: View {
  @State private var volumes = [URL]()
  @State private var error: String?

  var body: some View {
    Menu {
      if volumes.isEmpty { Text("No ejectable drives") }
      ForEach(volumes, id: \.self) { volume in
        Button("Eject " + volume.lastPathComponent) {
          do {
            try NSWorkspace.shared.unmountAndEjectDevice(at: volume)
          } catch {
            self.error = error.localizedDescription
          }
          reload()
        }
      }
    } label: {
      Image(systemName: "eject")
    }
    .menuIndicator(.hidden).fixedSize()
    .accessibilityLabel("Eject a drive").help("Eject a drive")
    .onAppear(perform: reload)
    .onReceive(
      NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)
    ) { _ in reload() }
    .onReceive(
      NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)
    ) { _ in reload() }
    .alert(
      "Couldn’t eject drive",
      isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })
    ) {
      Button("OK") { error = nil }
    } message: {
      Text(error ?? "")
    }
  }

  private func reload() {
    let keys: Set<URLResourceKey> = [
      .volumeIsLocalKey, .volumeIsEjectableKey, .volumeIsInternalKey,
    ]
    let drives =
      FileManager.default.mountedVolumeURLs(
        includingResourceValuesForKeys: Array(keys), options: .skipHiddenVolumes) ?? []
    volumes = drives.filter { url in
      guard let info = try? url.resourceValues(forKeys: keys) else { return false }
      return info.volumeIsLocal == true && info.volumeIsEjectable == true
        && info.volumeIsInternal == false
    }
  }
}
