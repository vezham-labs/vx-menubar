import DisplayKit
import SwiftUI

extension Control {
  var title: String {
    switch self {
    case .brightness: "Brightness"
    case .contrast: "Contrast"
    case .volume: "Volume"
    case .mute: "Mute"
    }
  }
}

struct MonitorCalibration: View {
  @ObservedObject var screen: Screen
  let refresh: () -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var draft: DDCSettings
  @State private var selection = Control.brightness

  init(screen: Screen, refresh: @escaping () -> Void) {
    self.screen = screen
    self.refresh = refresh
    _draft = State(initialValue: screen.ddc)
  }

  private var issue: String? {
    for control in Control.allCases {
      if let error = draft.validationError(for: control) { return "\(control.title) • \(error)" }
    }
    return nil
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text(screen.name).font(.headline).lineLimit(1)
      Form {
        Section("DDC/CI connection") {
          Stepper("Read attempts    \(draft.attempts)", value: $draft.attempts, in: 1...5)
          Stepper(
            "Reply delay    \(draft.delayMilliseconds) ms", value: $draft.delayMilliseconds,
            in: 10...200, step: 10)
        }
        Section {
          Picker("Control", selection: $selection) {
            ForEach(Control.allCases, id: \.self) { control in
              Text(control.title).tag(control)
            }
          }.pickerStyle(.segmented).labelsHidden()
          CommandEditor(
            control: selection, profile: $draft[selection], reading: screen.reading(selection)
          )
          .id(selection)
        }
      }
      .formStyle(.grouped)
      if let issue { Text(issue).foregroundStyle(.red).font(.callout) }
      HStack {
        Button("Restore Defaults") { draft = DDCSettings() }
        Spacer()
        Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
        Button("Apply") {
          screen.applyCalibration(draft)
          refresh()
          dismiss()
        }.keyboardShortcut(.defaultAction)
          .disabled(issue != nil || draft == screen.ddc || screen.hasPending)
      }
    }
    .padding(18).frame(width: 500, height: 550)
  }
}

private struct CommandEditor: View {
  let control: Control
  @Binding var profile: DDCControlSettings
  let reading: Level?

  private func hex(_ code: UInt8) -> String { String(format: "0x%02X", code) }

  var body: some View {
    Toggle("Enable hardware control", isOn: $profile.enabled)
    if profile.enabled {
      if let reading {
        LabeledContent(
          reading.isAssumed ? "Assumed value" : "Monitor reading",
          value:
            "\(reading.current) / \(reading.isAssumed ? reading.maximum : reading.deviceMaximum)")
      } else {
        Text("No reading available. Check the monitor’s DDC/CI setting and cable.").supporting()
      }
      LabeledContent("Control codes") {
        Menu {
          Button("Use standard code") { profile.codes = [] }
          Divider()
          ForEach(DDCSettings.allowedCodes, id: \.self) { code in
            Toggle(
              hex(code),
              isOn: Binding(
                get: { profile.codes.contains(code) },
                set: { selected in
                  if selected {
                    profile.codes.append(code)
                  } else {
                    profile.codes.removeAll { $0 == code }
                  }
                }))
          }
        } label: {
          Text(
            profile.codes.isEmpty
              ? "\(hex(control.rawValue)) (Standard)"
              : profile.codes.map(hex).joined(separator: ", "))
        }.fixedSize()
      }
      Text(
        "Select only codes supported by your monitor. Panel reads the first code and writes to each selected code."
      ).supporting()
      if control != .mute {
        number("Minimum", value: $profile.minimum)
        number("Maximum (0 for automatic)", value: $profile.maximum)
        LabeledContent("Response curve") {
          Slider(value: $profile.curve, in: 0.25...4, step: 0.05).frame(width: 150)
          Text(profile.curve, format: .number.precision(.fractionLength(2))).monospacedDigit()
            .frame(width: 42)
        }
        Toggle("Reverse direction", isOn: $profile.inverted)
      }
      Toggle("Write only", isOn: $profile.writeOnly)
      if profile.writeOnly {
        number("Assumed starting value", value: $profile.initialValue)
        Text(
          control == .mute
            ? "Use 1 for muted or 2 for unmuted."
            : "For monitors that accept commands but cannot report levels. Enter a maximum and the current raw value. Panel skips startup restoration for this control."
        ).supporting()
      }
    }
  }

  private func number(_ title: String, value: Binding<Int>) -> some View {
    LabeledContent(title) {
      TextField(title, value: value, format: .number.grouping(.never))
        .multilineTextAlignment(.trailing).labelsHidden().frame(width: 80)
    }
  }
}
