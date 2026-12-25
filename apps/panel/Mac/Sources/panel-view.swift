import DisplayKit
import LinkKit
import SwiftUI

struct PanelView: View {
  static let inset: CGFloat = 12
  static let spacing: CGFloat = 12
  static let cardShape = RoundedRectangle(cornerRadius: 24, style: .continuous)
  @ObservedObject var model: PanelModel
  @ObservedObject private var link: LinkModel
  let footerSizeChanged: (CGSize) -> Void
  @State private var footerSize = CGSize.zero
  private enum LocalView { case clean, pulse }
  @State private var localView: LocalView?
  let availableHeight: CGFloat

  init(
    model: PanelModel, availableHeight: CGFloat, startPulse: Bool = false,
    footerSizeChanged: @escaping (CGSize) -> Void
  ) {
    _localView = State(initialValue: startPulse ? .pulse : nil)
    self.model = model
    self.availableHeight = availableHeight
    link = model.link
    self.footerSizeChanged = footerSizeChanged
  }

  private var connectedMacs: [TrustedPeer] {
    link.peers.filter { $0.enabled && link.online.contains($0.id) }
  }

  private var showsEdges: Bool { !link.peers.isEmpty }

  var body: some View {
    GlassEffectContainer(spacing: 4) {
      VStack(spacing: Self.spacing) {
        if model.showLink {
          LinkView(link: model.link, availableHeight: availableHeight)
        } else if localView == .pulse {
          PulseView(pulse: model.pulse, model: model, availableHeight: availableHeight) {
            localView = .clean
          }
        } else if localView == .clean {
          CleanView(clean: model.clean, totals: model.totals)
        } else {
          QuickControls(link: link, showLink: $model.showLink)
          if !connectedMacs.isEmpty {
            MacPicker(macs: connectedMacs, attention: link.attention, selection: $link.targetMac)
          }
          if let peer = connectedMacs.first(where: { $0.id == link.targetMac }) {
            ConnectedMacControls(link: link, peer: peer).id(peer.id)
          } else {
            if model.options.showSystemAudio
              && (model.audio.volume != nil || model.audio.muted != nil)
            {
              AudioCard(model: model)
            }
            displayList
            LocalControls(pulse: model.pulse, clean: model.clean) {
              localView = .pulse
            } openClean: {
              localView = .clean
            }
          }
          if let error = model.error {
            HStack {
              Text(error).font(.callout)
              Spacer()
              Button("Dismiss", systemImage: "xmark.circle.fill") { model.error = nil }
                .labelStyle(.iconOnly).buttonStyle(.borderless)
            }.panelCard()
          }
        }
        Group {
          if model.showLink || localView != nil {
            Button {
              if model.showLink { model.link.dismissInvitation() }
              model.showLink = false
              localView = nil
            } label: {
              Label("Back to Panel", systemImage: "chevron.left")
                .padding(.horizontal, 10).frame(height: 24).contentShape(Capsule())
            }
            .buttonStyle(.plain).capsuleControl().keyboardShortcut("[")
          } else if showsEdges || model.options.footer != .hidden {
            HStack(spacing: 10) {
              if showsEdges { SwitchEdgeMenu(link: link) }
              if model.options.footer != .hidden {
                footer
              }
            }.padding(.top, 4)
          }
        }
        .onGeometryChange(for: CGSize.self) {
          $0.size
        } action: {
          footerSize = $0
          footerSizeChanged($0)
        }
      }
      .frame(width: localView == .pulse ? 340 : 292).padding(Self.inset)
    }
    .environment(\.sliderOptions, model.options.sliders)
    .background { PanelBackdrop(footerSize: footerSize) }
    .onChange(of: link.attention) { _, pending in
      if !pending.isEmpty { localView = nil }
    }
    .onChange(
      of: !model.showLink && localView == nil && !showsEdges && model.options.footer == .hidden
    ) {
      _, hidden in
      if hidden {
        footerSize = .zero
        footerSizeChanged(.zero)
      }
    }
    .task {
      model.refresh()
      while !Task.isCancelled {
        try? await Task.sleep(for: .seconds(2))
        if !Task.isCancelled { model.poll() }
      }
    }
  }

  private var footer: some View {
    Menu {
      Button("Preferences…", action: model.openPreferences).keyboardShortcut(",")
      Divider()
      Button("Display Settings…") { openSettings("Displays") }
      Button("Sound Settings…") { openSettings("Sound") }
      Button(
        Mirroring.isMirrored ? "Stop Mirroring" : "Mirror Displays", action: model.toggleMirroring
      )
      .disabled(!Mirroring.canToggle)
      Button("Refresh Devices", action: model.refresh).keyboardShortcut("r")
      Divider()
      Button("Quit Panel") { NSApp.terminate(nil) }.keyboardShortcut("q")
    } label: {
      HStack(spacing: 5) {
        if model.probing { ProgressView().controlSize(.mini) }
        if model.options.footer == .icon {
          Image(systemName: "gearshape").font(.system(size: 13))
        } else {
          Text("Panel Settings").font(.system(size: 12, weight: .medium))
        }
      }
      .padding(.horizontal, 10).frame(height: 24).contentShape(Capsule())
    }
    .moduleMenu().capsuleControl()
    .accessibilityLabel("Panel Settings").help("Panel Settings")
  }

  @ViewBuilder private var displayList: some View {
    if model.screens.isEmpty {
      Label("No active displays", systemImage: "display").panelCard()
    } else {
      ViewThatFits(in: .vertical) {
        screenCards
        ScrollView { screenCards }.frame(height: 300)
      }.frame(maxHeight: 325).fixedSize(horizontal: false, vertical: true)
    }
  }

  private var listedScreens: [Screen] {
    switch model.options.displayFilter {
    case .all: return model.screens
    case .external: return model.screens.filter { !$0.builtIn }
    case .current:
      let id =
        NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }?.cgDirectDisplayID
        ?? CGMainDisplayID()
      return model.screens.filter { Mirroring.group(for: $0.id) == Mirroring.group(for: id) }
    }
  }

  private var screenCards: some View {
    VStack(spacing: 12) {
      ForEach(listedScreens) { display in
        DisplayCard(screen: display, single: listedScreens.count == 1)
      }
    }
  }
}

private struct PanelBackdrop: View {
  let footerSize: CGSize
  @Environment(\.panelMaterial) private var material

  var body: some View {
    if let backdrop = material.backdrop {
      let feather: CGFloat = 9
      let margin = 4 * feather
      // vx-bot/NOTE: Scale only the system material to reduce its blur footprint.
      // Keep the mask and glass in panel coordinates so their edges stay sharp.
      GeometryReader { proxy in
        let scale: CGFloat = 1 / 30
        Rectangle().fill(backdrop)
          .frame(width: proxy.size.width / scale, height: proxy.size.height / scale)
          .scaleEffect(scale, anchor: .topLeading)
      }
      .mask {
        PanelMaterialMask(footerSize: footerSize)
          .padding([.horizontal, .bottom], margin)
          .blur(radius: feather)
      }
      .padding([.horizontal, .bottom], -margin)
      .allowsHitTesting(false)
      .accessibilityHidden(true)
    }
  }
}

struct PanelMaterialMask: View {
  let footerSize: CGSize

  var body: some View {
    VStack(spacing: -PanelView.spacing) {
      RoundedRectangle(cornerRadius: 34)
      if footerSize != .zero {
        Capsule().frame(width: footerSize.width, height: footerSize.height + 2 * PanelView.spacing)
      }
    }
    .padding([.horizontal, .top], PanelView.inset / 2)
    .padding(.bottom, 8)
  }
}

@MainActor private func openSettings(_ pane: String) {
  if let url = URL(string: "x-apple.systempreferences:com.apple.\(pane)-Settings.extension") {
    NSWorkspace.shared.open(url)
  }
}

private struct QuickControls: View {
  @ObservedObject var link: LinkModel
  @Binding var showLink: Bool

  var body: some View {
    HStack(spacing: PanelView.spacing) {
      QuickControl(
        title: "Link", status: link.shortStatus, icon: "link", active: link.state != .idle
      ) {
        if let target = link.targetMac { link.selected = target }
        showLink = true
      }
      .help("Manage linked Macs and keyboard and pointer access")
      QuickControl(
        title: "Media Keys", status: link.mediaKeys ? "On" : "Off",
        icon: "keyboard.fill", active: link.mediaKeys
      ) {
        link.setMedia(!link.mediaKeys)
      }
      .accessibilityRepresentation {
        Toggle(
          "Use brightness and volume keys on this Mac",
          isOn: Binding(get: { link.mediaKeys }, set: { link.setMedia($0) }))
      }
      .help(
        "Use this Mac’s media keys locally. Choose targets in Preferences."
      )
    }
    if !link.notice.isEmpty {
      VStack(alignment: .leading, spacing: 5) {
        Text(link.notice).supporting()
        if !link.accessible { PrivacyButton() }
      }.panelCard()
    }
  }

}

private struct QuickControl: View {
  let title: String
  let status: String
  let icon: String
  var active = false
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      HStack(spacing: 6) {
        Disc(icon: icon, active: active, size: 36)
        VStack(alignment: .leading, spacing: 2) {
          Text(title).moduleTitle()
          Text(status).font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(.primary.opacity(0.74)).minimumScaleFactor(0.85)
        }.lineLimit(1)
      }
      .padding(.horizontal, 14).frame(width: 140, height: 64, alignment: .leading)
      .contentShape(Capsule())
    }
    .buttonStyle(.plain).capsuleControl()
    .accessibilityLabel(title).accessibilityValue(status)
  }
}

private struct LocalControls: View {
  let pulse: PulseModel
  @ObservedObject var clean: CleanModel
  let openPulse: () -> Void
  let openClean: () -> Void
  @State private var sample = PulseMenuSample()

  var body: some View {
    HStack(spacing: PanelView.spacing) {
      QuickControl(
        title: "Pulse",
        status: pulse.recentHealth()
          ?? (sample.memory == nil ? "Mac health" : sample.title(.memory)),
        icon: "waveform.path.ecg", action: openPulse
      )
      .help("Show live status for this Mac")
      QuickControl(
        title: "Clean", status: clean.phase.tileStatus(free: sample.disk),
        icon: "sparkles", active: clean.busy, action: openClean
      )
      .help("Review cleanup on this Mac with Mole CLI")
    }
    .task {
      while !Task.isCancelled {
        sample = await Self.read()
        try? await Task.sleep(for: .seconds(10))
      }
    }
  }

  @concurrent private static func read() async -> PulseMenuSample {
    var sampler = PulseMenuSampler(metrics: [.memory, .disk])
    return sampler.sample(at: 0)
  }
}

extension Screen {
  var visibleControls: [Control] {
    Control.allCases.filter {
      !profile.hidden.contains($0) && ($0 == .brightness || values[$0] != nil)
    }
  }
}

private struct DisplayCard: View {
  @ObservedObject var screen: Screen
  let single: Bool
  private var title: String { single && screen.profile.name.isEmpty ? "Display" : screen.name }
  private var visible: [Control] { screen.visibleControls }

  var body: some View {
    if !visible.isEmpty {
      LevelModule(
        title: title,
        details: "\(screen.name) • \(screen.resolution)",
        optionsDisabled: screen.isConfiguring,
        singleLevel: visible.count == 1 && !screen.mode.software
      ) {
        options
      } content: {
        HStack(spacing: 10) {
          if !visible.contains(.brightness) {
            if let key = visible.first, key != .mute, let value = screen.values[key] {
              ControlSlider(key: key, value: value) { screen.change(key, $0) }
            } else {
              Spacer()
            }
          } else if let value = screen.values[.brightness] {
            ControlSlider(key: .brightness, value: value) { screen.change(.brightness, $0) }
          } else {
            Text("Checking brightness…").font(.caption).foregroundStyle(.secondary)
            Spacer()
          }
          Menu {
            options
          } label: {
            Disc(icon: screen.builtIn ? "laptopcomputer" : "display", active: !screen.mode.software)
          }
          .moduleMenu().disabled(screen.isConfiguring)
          .accessibilityLabel("Display options for \(screen.name)")
          .help("\(screen.name) • \(screen.modeLabel)")
        }
        if visible.contains(.brightness) && (screen.mode.software || screen.usingOverlay) {
          Text(
            screen.mode == .gamma
              ? (screen.preferSoftware || screen.identity.isVirtual || screen.builtIn
                || !screen.ddc[.brightness].enabled
                ? "Gamma dimming leaves the backlight unchanged."
                : "DDC/CI unavailable. Using gamma dimming.")
              : "Using an overlay. Screenshots and screen sharing may appear darker."
          )
          .supporting().padding(.vertical, 6)
        }
        ForEach(visible.dropFirst().filter { $0 != .mute }, id: \.self) { key in
          if let value = screen.values[key] {
            ControlSlider(key: key, value: value) { screen.change(key, $0) }
          }
        }
        if visible.contains(.mute), let muted = screen.values[.mute] {
          Toggle(
            "Mute monitor",
            isOn: Binding(get: { muted == 1 }, set: { screen.change(.mute, $0 ? 1 : 0) })
          )
          .toggleStyle(.switch).controlSize(.small).padding(.vertical, 5)
        }
        if let message = screen.problem { Text(message).font(.caption).foregroundStyle(.orange) }
      }
    }
  }

  @ViewBuilder private var options: some View {
    Text(screen.name)
    Text("\(screen.resolution) • \(screen.modeLabel)")
    Divider()
    // vx-bot/NOTE: Disabling the menus themselves dims the title and icon on every slider write.
    adjustments.disabled(screen.hasPending)
    Divider()
    Button("Display Settings…") { openSettings("Displays") }
  }

  @ViewBuilder private var adjustments: some View {
    if screen.mode == .ddc && !screen.builtIn {
      let point = screen.switchPoint
      Menu(point == 0 ? "Dimming threshold (Off)" : "Dimming threshold (\(point)%)") {
        Picker(
          "Dimming threshold",
          selection: Binding(get: { screen.switchPoint }, set: { screen.setSwitchPoint($0) })
        ) {
          Text("Hardware only").tag(0)
          ForEach(BrightnessScale.percentages, id: \.self) { percent in
            Text(
              percent == BrightnessScale.defaultPercent ? "\(percent)% (Default)" : "\(percent)%"
            )
            .tag(percent)
          }
        }
        .pickerStyle(.inline)
      }
      if screen.usingOverlay { Text("Overlay dimming may appear in captures.") }
    }
    Button(
      screen.hardwareMode == .ddc && screen.switchPoint > 0
        ? "Use combined brightness" : "Use hardware brightness"
    ) {
      screen.preferSoftware = false
      screen.selectMode()
      screen.updateNative()
    }.disabled(screen.hardwareMode == nil || !screen.mode.software)
    Button("Use software only") {
      screen.preferSoftware = true
      screen.selectMode()
    }.disabled(screen.mode.software)
    if screen.mode.software || (screen.isCombined && screen.softwareLevel < 1) {
      Button("Remove dimming") {
        screen.change(.brightness, screen.isCombined ? screen.scale.threshold : 1)
      }
    }
  }
}

private struct AudioCard: View {
  @ObservedObject var model: PanelModel

  private var deviceIcon: String? {
    if model.audio.name.localizedCaseInsensitiveContains("EarPods") { return "earpods" }
    if model.audio.name.localizedCaseInsensitiveContains("AirPods") { return "airpods" }
    return nil
  }

  private var icon: String {
    model.audio.muted == true ? "speaker.slash.fill" : deviceIcon ?? "speaker.fill"
  }

  var body: some View {
    LevelModule(title: "Sound", details: model.audio.name) {
      options
    } content: {
      HStack(spacing: 8) {
        Button(action: model.mute) {
          Image(systemName: icon).font(.system(size: 14)).frame(width: 13, height: 26)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(model.audio.muted == nil)
        .accessibilityLabel(model.audio.muted == true ? "Unmute" : "Mute")
        .help(model.audio.muted == true ? "Unmute" : "Mute")
        if let volume = model.audio.volume {
          LevelSlider(name: "Volume", amount: volume, change: model.volume)
          if deviceIcon == nil {
            Image(systemName: "speaker.wave.3.fill")
              .font(.system(size: 15)).accessibilityHidden(true)
          }
        } else {
          Spacer()
        }
        Menu {
          options
        } label: {
          Disc(icon: "airplayaudio")
        }
        .moduleMenu().accessibilityLabel("Sound options").help(model.audio.name)
      }
    }
  }

  @ViewBuilder private var options: some View {
    Text(model.audio.name)
    if let muted = model.audio.muted {
      Button(muted ? "Unmute" : "Mute", action: model.mute)
    }
    Button("Sound Settings…") { openSettings("Sound") }
  }
}

private struct LevelModule<Options: View, Content: View>: View {
  let title: String
  let details: String
  var optionsDisabled = false
  var singleLevel = true
  @ViewBuilder let options: () -> Options
  @ViewBuilder let content: () -> Content
  @State private var hovering = false
  @FocusState private var headerFocused: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Menu(content: options) {
        HStack {
          Text(title).moduleTitle()
          Spacer()
          Image(systemName: "chevron.forward")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary).frame(width: 10)
            .opacity(hovering || headerFocused ? 1 : 0)
            .accessibilityHidden(true)
        }
        .frame(height: 20).contentShape(Rectangle())
      }
      .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
      .focused($headerFocused).disabled(optionsDisabled).help(details)
      content().environment(\.levelModuleHovered, singleLevel && hovering)
    }
    .padding(.leading, 16).padding(.trailing, 14).padding(.vertical, 9)
    .frame(maxWidth: .infinity, alignment: .leading)
    .contentShape(PanelView.cardShape)
    .panelGlass(in: PanelView.cardShape)
    .onHover { hovering = $0 }
  }
}
