import SwiftUI

struct PulseDrives: View {
  @AppStorage("pulse.ignoredVolumes") private var exclusions = Data()
  @AppStorage("pulse.diskImagesOnly") private var imagesOnly = false
  @State private var volumes = [PulseVolume]()
  @State private var refresh = 0
  @State private var working = false
  @State private var pending = [PulseDrive]()
  @State private var error: String?

  private var ignored: Set<String> {
    (try? JSONDecoder().decode(Set<String>.self, from: exclusions)) ?? []
  }

  var body: some View {
    let devices = PulseDrive.available(volumes, ignoring: ignored, imagesOnly: imagesOnly)
    let images = devices.filter(\.image)
    Menu {
      Toggle("Show Only Disk Images", isOn: $imagesOnly)
        .help("Hide external disks and exclude them from Eject All")
      Divider()
      if devices.isEmpty { Text(imagesOnly ? "No ejectable disk images" : "No ejectable drives") }
      if !devices.isEmpty {
        Button("Eject All…") { pending = devices }
        if !imagesOnly {
          Button("Eject Disk Images…") { pending = images }.disabled(images.isEmpty)
        }
        Divider()
        ForEach(devices) { drive in
          Button("Eject " + drive.name) { eject([drive]) }
        }
      }
      if !volumes.isEmpty || !ignored.isEmpty {
        Divider()
        Menu("Ignored Disks") {
          Text("Ignoring a volume protects its entire disk.")
          ForEach(volumes) { volume in
            Toggle(volume.name, isOn: ignore(volume))
          }
          if !ignored.isEmpty {
            Divider()
            Button("Clear Ignored Disks") { exclusions = Data() }
          }
        }
      }
    } label: {
      Image(systemName: working ? "hourglass" : "eject")
    }
    .menuIndicator(.hidden).fixedSize().disabled(working)
    .accessibilityLabel("Eject a drive").help("Eject external drives or disk images")
    .task(id: refresh) {
      let current = await Task.detached(priority: .utility) { PulseVolume.mounted() }.value
      if !Task.isCancelled { volumes = current }
    }
    .onReceive(
      NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)
    ) { _ in refresh += 1 }
    .onReceive(
      NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)
    ) { _ in refresh += 1 }
    .onReceive(
      NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didRenameVolumeNotification)
    ) { _ in refresh += 1 }
    .confirmationDialog(
      "Eject selected disks?",
      isPresented: Binding(get: { !pending.isEmpty }, set: { if !$0 { pending = [] } }),
      titleVisibility: .visible, presenting: pending
    ) { targets in
      Button("Eject") { eject(targets) }
      Button("Cancel", role: .cancel) {}
    } message: { targets in
      Text(targets.map(\.name).formatted())
    }
    .alert(
      "Couldn’t eject drive",
      isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })
    ) {
      Button("OK") { error = nil }
    } message: {
      Text(error ?? "")
    }
  }

  private func ignore(_ volume: PulseVolume) -> Binding<Bool> {
    Binding(
      get: { ignored.contains(volume.exclusion) },
      set: { flag in
        var updated = ignored
        if flag { updated.insert(volume.exclusion) } else { updated.remove(volume.exclusion) }
        if let data = try? JSONEncoder().encode(updated) { exclusions = data }
      })
  }

  private func eject(_ targets: [PulseDrive]) {
    let valid = PulseDrive.available(volumes, ignoring: ignored, imagesOnly: imagesOnly)
    guard !working, !targets.isEmpty, targets.allSatisfy(valid.contains) else { return }
    working = true
    Task {
      let issues = await Task.detached(priority: .userInitiated) {
        targets.compactMap { $0.eject() }
      }.value
      if !issues.isEmpty { error = issues.joined(separator: "\n") }
      working = false
      refresh += 1
    }
  }
}
