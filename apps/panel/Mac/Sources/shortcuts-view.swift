import SwiftUI

struct KeyboardSettings: View {
  @ObservedObject var shortcuts: ShortcutModel

  var body: some View {
    Form {
      Section {
        modePicker("Brightness and contrast", selection: $shortcuts.options.brightness)
        modePicker("Volume and mute", selection: $shortcuts.options.volume)
        Toggle(
          "Use F14 and F15 for brightness",
          isOn: Binding(
            get: { shortcuts.options.functionKeys }, set: shortcuts.setFunctionKeys
          )
        ).disabled(!shortcuts.options.brightness.usesShortcuts)
      } footer: {
        Text(
          "Turn on Media Keys in Panel for the standard Apple keys. Custom shortcuts and F14/F15 work independently."
        )
      }
      Section {
        Toggle("Brightness and contrast", isOn: $shortcuts.options.fineBrightness)
        Toggle("Volume", isOn: $shortcuts.options.fineVolume)
      } header: {
        Text("Use smaller steps by default")
      } footer: {
        Text("Hold Option and Shift with a media key to reverse the step size.")
      }
      Section {
        ForEach(ShortcutAction.allCases, id: \.self) { action in
          row(action)
        }
      } header: {
        Text("Global shortcuts")
      } footer: {
        Text(
          "Choose Record, then press a function key or a key combination. Press Escape to cancel or Delete to clear."
        )
      }
    }
    .formStyle(.grouped)
    .onDisappear { shortcuts.endRecording() }
    .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
      shortcuts.endRecording()
    }
    .alert(
      "Shortcut unavailable",
      isPresented: Binding(
        get: { shortcuts.warning != nil },
        set: { if !$0 { shortcuts.dismissWarning() } }
      )
    ) {
      Button("OK", role: .cancel) {}
    } message: {
      Text(shortcuts.warning ?? "")
    }
  }

  private func modePicker(_ title: String, selection: Binding<ShortcutMode>) -> some View {
    Picker(title, selection: selection) {
      ForEach(ShortcutMode.allCases, id: \.self) { Text($0.title).tag($0) }
    }.pickerStyle(.menu)
  }

  private func row(_ action: ShortcutAction) -> some View {
    let recording = shortcuts.recording == action
    let assigned = shortcuts.options.bindings[action]
    return LabeledContent(action.title) {
      HStack(spacing: 8) {
        Button {
          shortcuts.record(action)
        } label: {
          Text(recording ? "Press keys…" : assigned?.title ?? "Record").frame(minWidth: 104)
        }
        .accessibilityLabel(action.title)
        .accessibilityValue(recording ? "Recording" : assigned?.title ?? "Unassigned")
        .accessibilityHint(recording ? "Press Escape to cancel." : "Record a keyboard shortcut.")
        Button {
          shortcuts.assign(nil, to: action)
        } label: {
          Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
        }
        .buttonStyle(.borderless)
        .help("Clear shortcut")
        .accessibilityLabel("Clear shortcut for \(action.title)")
        .disabled(assigned == nil)
      }
    }.disabled(!shortcuts.options.enabled(action))
  }
}
