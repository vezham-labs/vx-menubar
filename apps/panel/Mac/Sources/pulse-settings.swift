import SwiftUI

enum PulseClick: String, CaseIterable, Codable {
  case controls = "Panel controls"
  case pulse = "Pulse"
  case preferences = "Preferences"
}
enum PulseMetric: String, CaseIterable, Codable {
  case none = "None"
  case processor = "CPU"
  case memory = "Memory"
  case both = "CPU and memory"
}
enum AwakeMode: String, CaseIterable, Codable {
  case system = "Keep tasks awake"
  case display = "Keep screen and tasks awake"
}
enum AwakeDuration: Int, CaseIterable, Codable {
  case untilOff = 0
  case quarter = 15
  case half = 30
  case hour = 60
  case two = 120
  case four = 240
  var title: String { self == .untilOff ? "Until turned off" : "\(rawValue) min" }
}

struct PulseOptions: Codable, Equatable {
  var left = PulseClick.controls
  var right = PulseClick.preferences
  var metric = PulseMetric.none
  var showIcon = true
  var showCup = true
  var mode = AwakeMode.display
  var duration = AwakeDuration.untilOff
  var cleaning = CleaningDuration.minute
}

struct PulseSettings: View {
  @ObservedObject var model: PanelModel
  var body: some View {
    Form {
      Section("Menu bar") {
        Picker("Live readings", selection: $model.pulseOptions.metric) {
          ForEach(PulseMetric.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        Toggle("Show Panel icon beside readings", isOn: $model.pulseOptions.showIcon)
        Picker("Left click", selection: $model.pulseOptions.left) {
          ForEach(PulseClick.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        Picker("Right click", selection: $model.pulseOptions.right) {
          ForEach(PulseClick.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        Text(
          "Option-click always opens Panel controls. Open Panel from Finder for Preferences. Set global shortcuts in Keyboard."
        ).supporting()
      }
      PulseAlertSettings(alerts: model.alerts)
      Section("Awake") {
        Picker("Mode", selection: $model.pulseOptions.mode) {
          ForEach(AwakeMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        Picker("Duration", selection: $model.pulseOptions.duration) {
          ForEach(AwakeDuration.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        Toggle("Show a coffee cup while active", isOn: $model.pulseOptions.showCup)
        Text(
          "Applies the next time you start Awake. Closing the lid, manual sleep and low battery can still put the Mac to sleep."
        ).supporting()
      }
      Section("Clean Screen") {
        Picker("Stop automatically", selection: $model.pulseOptions.cleaning) {
          ForEach(CleaningDuration.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        Text(
          "Temporarily cover the displays for cleaning. Escape exits immediately. Panel uses existing Accessibility access to suppress brightness and volume keys."
        ).supporting()
      }
    }
    .formStyle(.grouped)
  }
}
