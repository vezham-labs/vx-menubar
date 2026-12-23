import SwiftUI

enum PulseClick: String, CaseIterable, Codable {
  case controls = "Panel controls"
  case pulse = "Pulse"
  case preferences = "Preferences"
}
enum AwakeMode: String, CaseIterable, Codable {
  case system = "Keep tasks awake"
  case display = "Keep screen and tasks awake"
  case desk = "External display with lid closed"
  case deskTasks = "Tasks only with lid closed"

  var requiresDesk: Bool { self == .desk || self == .deskTasks }
  var keepsDisplayAwake: Bool { self == .display || self == .desk }
}
enum AwakeDuration: Int, CaseIterable, Codable {
  case untilOff = 0
  case ai = -1
  case quarter = 15
  case half = 30
  case hour = 60
  case two = 120
  case four = 240
  case eight = 480
  case twelve = 720
  var title: String {
    switch self {
    case .untilOff: "Until turned off"
    case .ai: "While AI tools are active"
    case .quarter, .half: "\(rawValue) min"
    case .hour: "1 hour"
    default: "\(rawValue / 60) hours"
    }
  }
}

struct PulseOptions: Codable, Equatable {
  var left = PulseClick.controls
  var right = PulseClick.preferences
  private var slots = Array(repeating: PulseMetric.none, count: PulseMetric.limit)
  var metrics: [PulseMetric] { PulseMetric.selected(slots) }
  var animateIcon = false
  var menuCharacter: PulseCharacter?
  var reverseIcon: Bool?

  func metric(at index: Int) -> PulseMetric {
    slots.indices.contains(index) ? slots[index] : .none
  }

  mutating func choose(_ value: PulseMetric, at index: Int) {
    guard (0..<PulseMetric.limit).contains(index), value == .none || !metrics.contains(value) else {
      return
    }
    while slots.count <= index { slots.append(.none) }
    slots[index] = value
  }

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
        Picker("Reading layout", selection: $model.pulseLayout) {
          ForEach(PulseLayout.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }.pickerStyle(.segmented)
        ForEach(0..<PulseMetric.limit, id: \.self) { index in
          let selection = model.pulseOptions.metric(at: index)
          Picker(
            "Reading \(index + 1)",
            selection: Binding(
              get: { model.pulseOptions.metric(at: index) },
              set: { model.pulseOptions.choose($0, at: index) })
          ) {
            ForEach(PulseMetric.allCases, id: \.self) { metric in
              Text(metric.rawValue).tag(metric)
                .disabled(
                  metric != .none && metric != selection
                    && model.pulseOptions.metrics.contains(metric))
            }
          }
        }
        Text(
          "Choose up to four different readings. Network speeds stay stacked. A dash means a sensor is unavailable. Accessory battery shows the lowest reported Bluetooth level."
        ).supporting()
        Toggle("Show Panel icon beside readings", isOn: $model.pulseOptions.showIcon)
        PulseCharacterSettings(options: $model.pulseOptions)
          .disabled(
            !model.pulseOptions.showIcon
              && (!model.pulseOptions.metrics.isEmpty || model.showNetworkSpeed))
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
      NetworkSpeedSettings(model: model)
      PulseAlertSettings(alerts: model.alerts)
      Section("Awake") {
        Picker("Mode", selection: $model.pulseOptions.mode) {
          ForEach(AwakeMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        Picker("Duration", selection: $model.pulseOptions.duration) {
          ForEach(AwakeDuration.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        if model.pulseOptions.duration == .ai {
          Text(
            "Estimates activity from CPU use by recognized tools including Codex, Claude and Ollama. Awake stops after five quiet minutes, including waits for remote responses."
          ).supporting()
        }
        Toggle("Show a coffee cup while active", isOn: $model.pulseOptions.showCup)
        if model.pulseOptions.mode.requiresDesk {
          PulseDeskReadiness()
          Text(
            model.pulseOptions.mode.keepsDisplayAwake
              ? "Awake keeps the external display and tasks awake."
              : "Awake keeps tasks running and lets the external display sleep."
          ).supporting()
          Text(
            "Connect power, an external display, keyboard and mouse. macOS controls lid sleep. Awake pauses if power or the display disconnects or your Mac gets too hot. Open the lid after overheating to resume once cool."
          ).supporting()
        } else {
          Text(
            "Awake pauses at 10% battery or under serious thermal pressure and resumes when power and temperature recover. Closing the lid or choosing Sleep still works."
          ).supporting()
        }
      }
      Section("Without an external display") {
        PulseLidControl(session: model.lidOverride)
      }
      Section("Clean Screen") {
        Picker("Duration", selection: $model.pulseOptions.cleaning) {
          ForEach(CleaningDuration.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        Text(
          "Cover all displays for cleaning. Hold the onscreen control to exit, or press Esc to finish immediately. With Accessibility access, Panel suppresses media, Fn and Dictation keys when macOS delivers them."
        ).supporting()
      }
    }
    .formStyle(.grouped)
  }
}
