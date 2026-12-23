import SwiftUI

struct CleanMenu: View {
  let compact: Bool

  var body: some View {
    Menu {
      Text("This Mac • Mole CLI")
      Button("Preview Cleanup in Terminal…") { launch("preview-cleanup") }
      Button("Open Mole CLI…") { launch("mole") }
    } label: {
      HStack(spacing: 4) {
        Image(systemName: "sparkles")
        if !compact { Text("Clean") }
      }
      .font(.system(size: 12, weight: .medium))
      .padding(.horizontal, compact ? 7 : 10)
      .frame(height: 24).contentShape(Capsule())
    }
    .moduleMenu().capsuleControl()
    .accessibilityLabel("Clean this Mac")
    .help("Review cleanup on this Mac with Mole CLI")
  }

  private func launch(_ resource: String) {
    Task { @MainActor in
      do {
        let workspace = NSWorkspace.shared
        guard let script = Bundle.main.url(forResource: resource, withExtension: "command"),
          FileManager.default.isExecutableFile(atPath: script.path),
          let terminal = workspace.urlForApplication(withBundleIdentifier: "com.apple.Terminal")
        else { throw CocoaError(.fileNoSuchFile) }
        let options = NSWorkspace.OpenConfiguration()
        options.addsToRecentItems = false
        try await workspace.open([script], withApplicationAt: terminal, configuration: options)
      } catch {
        let alert = NSAlert(error: error)
        alert.messageText = "Couldn’t open Mole in Terminal"
        alert.runModal()
      }
    }
  }
}
