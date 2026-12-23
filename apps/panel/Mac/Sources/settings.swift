import DisplayKit
import ServiceManagement
import SwiftUI

struct PanelSettings: View {
  @ObservedObject var model: PanelModel

  var body: some View {
    TabView {
      GeneralSettings(model: model)
        .tabItem { Label("General", systemImage: "gearshape") }
      DisplaySettings(model: model)
        .tabItem { Label("Displays", systemImage: "display.2") }
      KeyboardSettings(shortcuts: model.shortcuts)
        .tabItem { Label("Keyboard", systemImage: "keyboard") }
      LinkSettings(link: model.link)
        .tabItem { Label("Link", systemImage: "link") }
      PulseSettings(model: model)
        .tabItem { Label("Pulse", systemImage: "waveform.path.ecg") }
      MenuSettings(model: model)
        .tabItem { Label("Menu", systemImage: "slider.horizontal.3") }
    }
    .frame(width: 600, height: 510)
  }
}

private struct GeneralSettings: View {
  @ObservedObject var model: PanelModel
  @State private var status = SMAppService.mainApp.status
  @State private var issue: String?
  @State private var changing = false

  var body: some View {
    Form {
      Section("Startup") {
        Toggle(
          "Open Panel at login",
          isOn: Binding(
            get: { status == .enabled || status == .requiresApproval },
            set: updateLogin)
        )
        .disabled(changing)
        if status == .requiresApproval {
          Button("Review in Login Items…") { SMAppService.openSystemSettingsLoginItems() }
        }
        if let issue { Text(issue).font(.caption).foregroundStyle(.red) }
        Picker("When Panel starts", selection: $model.options.startup) {
          ForEach(StartupAction.allCases, id: \.self) { choice in
            Text(choice.rawValue).tag(choice)
          }
        }
        if model.options.startup == .restore {
          Toggle("Include monitor volume and mute", isOn: $model.options.restoreVolume)
          Text(
            "Panel reapplies the brightness, dimming and contrast you last set here for each connected display."
          ).supporting()
        } else if model.options.startup == .wait {
          Text("Panel waits to check displays until you first open the menu.").supporting()
        } else {
          Text("Read the current levels without adjusting the displays.").supporting()
        }
      }
      Section("Keyboard targets") {
        Picker("Brightness and contrast", selection: $model.options.brightnessTarget) {
          ForEach(KeyTarget.allCases.filter { $0 != .activeOutput }, id: \.self) { item in
            Text(item.rawValue).tag(item)
          }
        }
        Picker("Monitor volume and mute", selection: $model.options.volumeTarget) {
          ForEach(KeyTarget.allCases, id: \.self) { item in
            Text(item.rawValue).tag(item)
          }
        }
        Text("Active audio output leaves your Mac speakers and headphones under macOS control.")
          .supporting()
      }
      Section("Brightness") {
        Toggle("Smooth brightness changes", isOn: $model.options.smoothBrightness)
        Text("Reduce Motion in macOS takes precedence.").supporting()
      }
    }
    .formStyle(.grouped)
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification))
    { _ in
      status = SMAppService.mainApp.status
    }
  }

  private func updateLogin(_ enabled: Bool) {
    changing = true
    issue = nil
    Task { @MainActor in
      let service = SMAppService.mainApp
      do {
        if enabled { try service.register() } else { try await service.unregister() }
      } catch { issue = error.localizedDescription }
      status = service.status
      changing = false
    }
  }
}

private struct DisplaySettings: View {
  @ObservedObject var model: PanelModel
  @State private var selected: CGDirectDisplayID?

  var body: some View {
    Form {
      if let first = model.screens.first {
        let current = model.screens.first(where: { $0.id == selected }) ?? first
        Picker("Display", selection: Binding(get: { current.id }, set: { selected = $0 })) {
          ForEach(Array(model.screens.enumerated()), id: \.element.id) { index, display in
            Text("\(index + 1). \(display.name)").tag(display.id)
          }
        }
        DisplayPreferences(screen: current, refresh: model.refresh).id(current.id)
      } else {
        ContentUnavailableView("No displays available", systemImage: "display")
      }
      Button("Refresh Displays", action: model.refresh).disabled(model.probing)
    }
    .formStyle(.grouped)
  }
}

private struct DisplayPreferences: View {
  @ObservedObject var screen: Screen
  let refresh: () -> Void
  @State private var calibrating = false

  var body: some View {
    Section {
      LabeledContent(screen.identity.name, value: screen.resolution)
      Toggle("Respond to local keyboard controls", isOn: $screen.profile.keyboard)
      Toggle("Hide level indicator on this display", isOn: $screen.profile.hideIndicator)
      TextField("Display name", text: $screen.profile.name, prompt: Text(screen.identity.name))
      if !screen.builtIn {
        TextField(
          "Audio output name", text: $screen.profile.audioName, prompt: Text(screen.identity.name))
      }
    }
    Section("Show in Panel") {
      ForEach(Control.allCases.filter { $0 == .brightness || screen.values[$0] != nil }, id: \.self)
      { key in
        Toggle(
          key.title,
          isOn: Binding(
            get: { !screen.profile.hidden.contains(key) },
            set: { visible in
              if visible {
                screen.profile.hidden.remove(key)
              } else {
                screen.profile.hidden.insert(key)
              }
            }))
      }
    }
    if !screen.builtIn && !screen.identity.isVirtual {
      Section("Monitor hardware") {
        Button("Calibrate DDC/CI Controls…") { calibrating = true }
          .disabled(screen.hasPending)
          .sheet(isPresented: $calibrating) { MonitorCalibration(screen: screen, refresh: refresh) }
        if Control.allCases.contains(where: { screen.reading($0)?.isAssumed == true }) {
          Text("Write-only control values are estimates.").supporting()
        }
      }
    }
    Section("Brightness") {
      LabeledContent("Control", value: screen.modeLabel)
      Toggle("Always use an overlay for software dimming", isOn: $screen.profile.forceOverlay)
        .disabled(screen.hasPending)
      if screen.profile.forceOverlay {
        Text("The overlay can appear in screenshots and screen sharing.").supporting()
      }
      Toggle("Allow full black at zero", isOn: $screen.profile.allowBlack).disabled(
        screen.hasPending)
      if screen.profile.allowBlack {
        Text(
          "At zero the image disappears. Raise brightness to see it again. Panel never restores full black at launch."
        ).supporting()
      }
      if screen.hardwareMode != nil {
        Toggle(
          "Software only",
          isOn: Binding(
            get: { screen.preferSoftware },
            set: { value in
              screen.preferSoftware = value
              screen.selectMode()
              screen.updateNative()
            })
        ).disabled(screen.hasPending)
      }
      if screen.mode == .ddc && !screen.builtIn {
        Picker(
          "Dimming threshold",
          selection: Binding(get: { screen.switchPoint }, set: screen.setSwitchPoint)
        ) {
          Text("Hardware only").tag(0)
          ForEach(BrightnessScale.percentages, id: \.self) { value in
            Text("\(value)%").tag(value)
          }
        }.disabled(screen.hasPending)
      }
    }
  }
}
