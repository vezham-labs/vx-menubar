import DisplayKit
import Foundation

enum StartupAction: String, CaseIterable, Codable {
  case read = "Read current levels"
  case restore = "Restore saved levels"
  case wait = "Wait until Panel opens"
}

enum DisplayListFilter: String, CaseIterable, Codable {
  case all = "All displays"
  case external = "External displays"
  case current = "Display under pointer"
}

enum MenuIcon: String, CaseIterable, Codable {
  case always = "Always"
  case external = "With an external display"
  case sliders = "When sliders are available"
  case hidden = "Hidden"

  func visible(linked: Bool, waiting: Bool, external: Bool, sliders: Bool) -> Bool {
    // vx-bot/NOTE: Keep an active Link session visible and reachable.
    if linked { return true }
    switch self {
    case .always: return true
    case .external: return waiting || external
    case .sliders: return waiting || sliders
    case .hidden: return false
    }
  }
}

enum MenuFooter: String, CaseIterable, Codable {
  case text = "Text"
  case icon = "Icon"
  case hidden = "Hidden"
}

enum IndicatorStyle: String, CaseIterable, Codable {
  case panel = "Panel"
  case system = "macOS (Experimental)"
  case hidden = "Off"
}

struct SliderOptions: Codable, Equatable {
  var percentage = false
  var ticks = false
  var snap = false
  var wheel = false

  func drag(_ value: Double) -> Double {
    let nearest = (value * 4).rounded() / 4
    return snap && abs(nearest - value) <= 0.03 ? nearest : value
  }
}

struct PanelOptions: Codable, Equatable {
  var startup = StartupAction.read
  var smoothBrightness = true
  var restoreVolume = false
  var brightnessTarget = KeyTarget.pointer
  var volumeTarget = KeyTarget.activeOutput
  var sliders = SliderOptions()
  var menuIcon = MenuIcon.always
  var footer = MenuFooter.text
  var displayFilter = DisplayListFilter.all
  var showSystemAudio = true
  var indicator = IndicatorStyle.panel
  var separateScale = false
}

struct DisplayProfile: Codable, Equatable {
  var name = ""
  var audioName = ""
  var preferSoftware = false
  var keyboard = true
  var forceOverlay = false
  var allowBlack = false
  var hidden = Set<Control>()
  var hideIndicator = false
}

struct SavedLevels: Codable, Equatable {
  var brightness: Double?
  var hardware: Double?
  var software: Double?
  var contrast: Double?
  var audibleVolume: Double?
  var muted: Bool?

  func audioRestore(hasVolume: Bool, hasMute: Bool) -> [(Control, Double)] {
    // vx-bot/NOTE: Leave volume untouched if the display cannot honor a saved mute.
    if muted == true && !hasMute { return [] }
    // vx-bot/NOTE: Losing the volume read must not unmute at an unknown level.
    if muted == false && audibleVolume != nil && !hasVolume { return [] }
    var result = [(Control, Double)]()
    if hasVolume, let audibleVolume { result.append((.volume, audibleVolume)) }
    if hasMute, let muted { result.append((.mute, muted ? 1 : 0)) }
    return result
  }

  func position(for scale: BrightnessScale) -> Double? {
    guard let hardware, let software else { return nil }
    return scale.position(hardware: hardware, software: software)
  }
}

struct Preferences<Value: Codable> {
  let defaults: UserDefaults
  let key: String

  func read(or fallback: Value) -> Value {
    guard let data = defaults.data(forKey: key),
      let value = try? JSONDecoder().decode(Value.self, from: data)
    else { return fallback }
    return value
  }

  func write(_ value: Value) {
    guard let data = try? JSONEncoder().encode(value) else { return }
    defaults.set(data, forKey: key)
  }
}
