import DisplayKit
import SwiftUI

struct MenuSettings: View {
  @ObservedObject var model: PanelModel

  var body: some View {
    Form {
      Section("Menu") {
        Picker("Menu bar icon", selection: $model.options.menuIcon) {
          ForEach(MenuIcon.allCases, id: \.self) { item in Text(item.rawValue).tag(item) }
        }
        Toggle("Show network speed in the menu bar", isOn: $model.showNetworkSpeed)
        Text("Download and upload rates on this Mac’s primary connection include local transfers.")
          .supporting()
        Picker("Settings button", selection: $model.options.footer) {
          ForEach(MenuFooter.allCases, id: \.self) { item in Text(item.rawValue).tag(item) }
        }
        if model.options.menuIcon != .always || model.options.footer == .hidden {
          Text(
            "Right-click the menu bar icon or open Panel again from Finder to return to Preferences. The icon stays visible during Link sessions."
          ).supporting()
          Button("Quit Panel") { NSApp.terminate(nil) }
        }
        Picker("Displays", selection: $model.options.displayFilter) {
          ForEach(DisplayListFilter.allCases, id: \.self) { item in
            Text(item.rawValue).tag(item)
          }
        }
        Toggle("Show system sound", isOn: $model.options.showSystemAudio)
        Text("Choose which controls appear for each monitor in Displays.").supporting()
      }
      Section("Sliders") {
        Toggle("Show percentages", isOn: $model.options.sliders.percentage)
        Toggle("Show tick marks", isOn: $model.options.sliders.ticks)
        Toggle("Snap to quarter marks when dragging", isOn: $model.options.sliders.snap)
        Toggle("Scroll over a slider to adjust it", isOn: $model.options.sliders.wheel)
      }
      Section("Keyboard feedback") {
        Picker("Level indicator", selection: $model.options.indicator) {
          ForEach(IndicatorStyle.allCases, id: \.self) { style in Text(style.rawValue).tag(style) }
        }
        Toggle("Show backlight and dimming on separate scales", isOn: $model.options.separateScale)
          .disabled(model.options.indicator == .hidden)
        if model.options.indicator == .system {
          Text(
            "The macOS indicator uses a private system service. Some displays may omit the percentage."
          ).supporting()
        }
      }
    }
    .formStyle(.grouped)
  }
}

struct IndicatorReading: Sendable {
  let amount: Double
  let phase: String?

  init(value: Double, scale: BrightnessScale?) {
    guard let scale, scale.percent > 0 else {
      amount = value
      phase = nil
      return
    }
    let levels = scale.levels(at: value)
    let software = value < scale.threshold
    amount = software ? levels.software : levels.hardware
    phase = software ? "Dimming" : "Backlight"
  }
}

struct SliderWheel: NSViewRepresentable {
  var change: (Double) -> Void

  final class Receiver: NSView {
    var change: ((Double) -> Void)?

    override func hitTest(_ point: NSPoint) -> NSView? {
      // vx-bot/NOTE: Leave clicks, drags, focus and accessibility to the native slider.
      NSApp.currentEvent?.type == .scrollWheel ? super.hitTest(point) : nil
    }

    override func scrollWheel(with event: NSEvent) {
      guard event.momentumPhase.isEmpty else { return }
      let sign: CGFloat = userInterfaceLayoutDirection == .rightToLeft ? 1 : -1
      let raw = event.scrollingDeltaY + sign * event.scrollingDeltaX
      let delta = raw * (event.isDirectionInvertedFromDevice ? -1 : 1)
      change?(delta / (event.hasPreciseScrollingDeltas ? 400 : 32))
    }
  }

  func makeNSView(context: Context) -> Receiver { Receiver() }
  func updateNSView(_ nsView: Receiver, context: Context) { nsView.change = change }
}
