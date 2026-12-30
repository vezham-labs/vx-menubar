import DisplayKit
import SwiftUI

struct PanelMaterial {
  let glass: Glass
  let backdrop: Material?

  init(reduceTransparency: Bool, contrast: ColorSchemeContrast) {
    // vx-bot/NOTE: Clear needs a material behind it to keep the controls readable.
    let useBackdrop = !reduceTransparency && contrast != .increased
    glass = useBackdrop ? .clear : .regular
    backdrop = useBackdrop ? .ultraThinMaterial : nil
  }
}

// vx-bot/NOTE: Resolve the same shapes used by Liquid Glass into one backdrop
// mask. This keeps the spaces between controls lighter without stacking materials.
struct PanelGlassAreas: PreferenceKey {
  struct Area {
    let shape: AnyShape
    let bounds: Anchor<CGRect>
    var viewport: Anchor<CGRect>?
  }

  static var defaultValue: [Area] { [] }

  static func reduce(value: inout [Area], nextValue: () -> [Area]) {
    value.append(contentsOf: nextValue())
  }
}

private struct PanelGlass<S: Shape>: ViewModifier {
  let shape: S
  let interactive: Bool
  @Environment(\.panelMaterial) private var material

  func body(content: Content) -> some View {
    content
      .glassEffect(material.glass.interactive(interactive), in: shape)
      .anchorPreference(key: PanelGlassAreas.self, value: .bounds) { bounds in
        [PanelGlassAreas.Area(shape: AnyShape(shape), bounds: bounds)]
      }
  }
}

extension View {
  func panelGlassViewport() -> some View {
    transformAnchorPreference(key: PanelGlassAreas.self, value: .bounds) { areas, viewport in
      for index in areas.indices { areas[index].viewport = viewport }
    }
  }

  func panelGlass(in shape: some Shape, interactive: Bool = true) -> some View {
    modifier(PanelGlass(shape: shape, interactive: interactive))
  }

  func capsuleControl() -> some View {
    panelGlass(in: .capsule)
  }

  func panelCard() -> some View {
    padding(16).frame(maxWidth: .infinity, alignment: .leading)
      .panelGlass(in: PanelView.cardShape, interactive: false)
  }

  func moduleTitle() -> some View {
    font(.system(size: 12.5, weight: .semibold)).lineLimit(1).truncationMode(.middle)
  }

  func moduleMenu() -> some View {
    menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
  }
}

struct Disc: View {
  let icon: String
  var active = false
  var size: CGFloat = 26
  var body: some View {
    Image(systemName: icon)
      .font(.system(size: size == 26 ? 14 : 17, weight: .medium))
      .foregroundStyle(active ? Color(red: 0, green: 0.4, blue: 1) : Color.primary)
      .frame(width: size, height: size)
      .background(active ? Color.white : Color.primary.opacity(0.22), in: Circle())
      .compositingGroup().contentShape(Circle())
  }
}

struct ControlSlider: View {
  let key: Control
  let value: Double
  let change: @MainActor (Double) -> Void
  var body: some View {
    let brightness = key == .brightness
    let title = brightness ? "Brightness" : key == .contrast ? "Contrast" : "Volume"
    let icon =
      brightness
      ? "sun.min.fill" : key == .contrast ? "circle.lefthalf.filled" : "speaker.wave.2.fill"
    HStack(spacing: 6) {
      Image(systemName: icon).font(.system(size: 14)).frame(width: 15).accessibilityHidden(true)
      LevelSlider(name: title, amount: value, change: change)
      if brightness {
        Image(systemName: "sun.max.fill").font(.system(size: 16)).frame(width: 16)
          .accessibilityHidden(true)
      }
    }.frame(height: 26)
  }
}

extension EnvironmentValues {
  @Entry var levelModuleHovered = false
  @Entry var sliderOptions = SliderOptions()

  var panelMaterial: PanelMaterial {
    PanelMaterial(
      reduceTransparency: accessibilityReduceTransparency, contrast: colorSchemeContrast)
  }
}

struct LevelSlider: View {
  let name: String
  let amount: Double
  let change: @MainActor (Double) -> Void

  @Environment(\.sliderOptions) private var options
  @Environment(\.levelModuleHovered) private var moduleHovered
  @Environment(\.layoutDirection) private var direction
  @State private var interaction = SliderInteraction()
  @FocusState private var focused: Bool
  @AccessibilityFocusState private var accessibilityFocused: Bool
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private var keyboardEvent: Bool {
    switch NSApp.currentEvent?.type {
    case .keyDown, .keyUp: true
    default: false
    }
  }

  var body: some View {
    let thumb = interaction.thumb(
      accessibilityFocused: accessibilityFocused, moduleHovered: moduleHovered)
    HStack(spacing: 6) {
      Slider(
        value: Binding(get: { amount }, set: { change(keyboardEvent ? $0 : options.drag($0)) }),
        in: 0...1
      ) {
        Text(name)
      } ticks: {
        if options.ticks {
          SliderTick(0.25)
          SliderTick(0.50)
          SliderTick(0.75)
        }
      } onEditingChanged: { editing in
        interaction.editingChanged(editing, keyboard: keyboardEvent)
      }
      .labelsHidden()
      .controlSize(.small)
      .sliderThumbVisibility(thumb)
      .tint(Color(nsColor: .textColor))
      .focusable(interactions: .edit)
      .focused($focused)
      .accessibilityFocused($accessibilityFocused)
      .focusEffectDisabled(!interaction.keyboardFocused && !accessibilityFocused)
      .onChange(of: focused) { _, focused in
        interaction.keyboardFocused = focused && (keyboardEvent || !interaction.hovering)
      }
      .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
        guard press.modifiers.intersection([.command, .control]).isEmpty else { return .ignored }
        interaction.keyboardFocused = true
        let forward: KeyEquivalent = direction == .leftToRight ? .rightArrow : .leftArrow
        let increase = press.key == .upArrow || press.key == forward
        let step = press.modifiers.contains([.option, .shift]) ? 1.0 / 64 : 1.0 / 16
        let next = min(1, max(0, amount + (increase ? step : -step)))
        if amount != next { change(next) }
        return .handled
      }
      .frame(height: 26)
      .contentShape(Rectangle())
      .onHover { interaction.hovering = $0 }
      .transaction(value: thumb) { transaction in
        if reduceMotion { transaction.disablesAnimations = true }
      }
      .help("\(name) \(amount.formatted(.percent.precision(.fractionLength(0))))")
      .overlay {
        if options.wheel {
          SliderWheel { delta in change(min(1, max(0, amount + delta))) }
            .accessibilityHidden(true)
        }
      }
      if options.percentage {
        Text(amount, format: .percent.precision(.fractionLength(0)))
          .font(.caption.monospacedDigit()).frame(width: 36, alignment: .trailing)
          .accessibilityHidden(true)
      }
    }
  }
}

struct SliderInteraction {
  var hovering = false
  var keyboardFocused = false
  private var editing = false

  mutating func editingChanged(_ active: Bool, keyboard: Bool) {
    editing = active
    // vx-bot/NOTE: A pointer click can leave the slider focused after the pointer exits.
    if active { keyboardFocused = keyboard }
  }

  func thumb(accessibilityFocused: Bool, moduleHovered: Bool = false) -> Visibility {
    moduleHovered || hovering || editing || keyboardFocused || accessibilityFocused
      ? .visible : .hidden
  }
}
