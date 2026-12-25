import AppKit
import SwiftUI

enum KeyboardLock: CaseIterable {
  case local, remote, both

  var local: Bool { self != .remote }
  var remote: Bool { self != .local }

  static func amber(_ scheme: ColorScheme) -> Color {
    scheme == .dark ? .orange : Color(red: 0.67, green: 0.31, blue: 0)
  }

  static func blue(_ scheme: ColorScheme) -> Color {
    scheme == .dark ? Color(red: 0.34, green: 0.73, blue: 1) : .blue
  }
}

struct LinkMenuState: Equatable {
  enum Mode { case disconnected, connecting, connected, controlling, receiving, paused }
  let mode: Mode
  var lock: KeyboardLock?

  static let disconnected = Self(mode: .disconnected)
  static let connecting = Self(mode: .connecting)
  static let connected = Self(mode: .connected)
  static let controlling = Self(mode: .controlling)
  static let receiving = Self(mode: .receiving)
  static let paused = Self(mode: .paused)

  var activeInput: Bool { mode == .controlling || mode == .receiving }
  var hasIndicator: Bool { mode != .disconnected }
  var height: CGFloat { mode == .receiving ? 22 : 18 }
  var width: CGFloat {
    let base: CGFloat = mode == .receiving ? 38 : mode == .paused ? 30 : 18
    return lock == nil ? base : base + 14
  }
}

struct LinkMenuGlyph: View {
  let state: LinkMenuState
  let panel: NSImage

  @Environment(\.colorScheme) private var scheme
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  @Environment(\.colorSchemeContrast) private var contrast

  // The solid arrow and glass tint use the two mint stops in the L1c artwork.
  private var mint: Color {
    scheme == .dark
      ? Color(red: 10 / 255, green: 189 / 255, blue: 165 / 255)
      : Color(red: 0, green: 123 / 255, blue: 113 / 255)
  }

  private var glyph: some View {
    Image(nsImage: panel)
      .resizable().renderingMode(.template)
      .frame(width: 18, height: 18)
      .overlay {
        switch state.mode {
        case .connecting:
          ZStack {
            if !reduceMotion {
              Circle().fill(.orange).phaseAnimator([false, true]) { content, expanding in
                content.scaleEffect(expanding ? 1 : 0.55).opacity(expanding ? 0.15 : 0.5)
              } animation: { _ in
                .easeInOut(duration: 0.8)
              }
            }
            Circle().fill(.orange).frame(width: 3, height: 3)
          }
          .frame(width: 5, height: 5)
          .offset(x: 5.25, y: 5.9)
        case .connected:
          if state.lock == nil {
            Circle().fill(.green).frame(width: 4, height: 4).offset(x: 5.25, y: 5.9)
          }
        case .controlling:
          arrow.foregroundStyle(mint)
        case .receiving:
          arrow
        case .disconnected, .paused:
          EmptyView()
        }
      }
  }

  private var arrow: some View {
    Path { path in
      path.move(to: CGPoint(x: 0, y: 1.75))
      path.addLine(to: CGPoint(x: 7.5, y: 1.75))
      path.move(to: CGPoint(x: 5.5, y: 0))
      path.addLine(to: CGPoint(x: 7.5, y: 1.75))
      path.addLine(to: CGPoint(x: 5.5, y: 3.5))
    }
    .stroke(style: StrokeStyle(lineWidth: 1.3, lineCap: .round, lineJoin: .round))
    .frame(width: 7.5, height: 3.5)
    .scaleEffect(x: state.mode == .receiving ? -1 : 1, y: 1)
    .offset(x: 3.25, y: state.mode == .receiving ? 5.9 : 6.4)
  }

  private func padlock(_ lock: KeyboardLock) -> some View {
    let amber = KeyboardLock.amber(scheme)
    let blue = KeyboardLock.blue(scheme)
    // A single symbol keeps the same footprint as protection changes sides.
    return Image(systemName: "lock.fill")
      .symbolRenderingMode(.monochrome)
      .font(.system(size: 12, weight: .semibold))
      .foregroundStyle(
        LinearGradient(
          stops: [
            .init(color: lock.local ? amber : blue, location: 0.5),
            .init(color: lock.remote ? blue : amber, location: 0.5),
          ],
          startPoint: .leading, endPoint: .trailing)
      )
      .frame(width: 12)
  }

  var body: some View {
    HStack(spacing: 2) {
      role
      if let lock = state.lock { padlock(lock) }
    }
  }

  @ViewBuilder private var role: some View {
    if state.mode == .receiving {
      let shape = RoundedRectangle(cornerRadius: 6)
      let tint =
        scheme == .dark
        ? mint.opacity(0.28)
        : Color(red: 98 / 255, green: 251 / 255, blue: 209 / 255).opacity(0.20)
      let material: Glass = reduceTransparency || contrast == .increased ? .regular : .clear
      glyph
        .foregroundStyle(scheme == .dark ? Color.white : Color(red: 0.05, green: 0.17, blue: 0.16))
        .frame(width: 38, height: state.height)
        // macOS 26 can discard the material's tint. Keep the color beneath native glass.
        .glassEffect(material, in: shape)
        .background(tint, in: shape)
    } else if state == .paused {
      HStack(spacing: 2) {
        glyph
        Image(systemName: "pause.fill")
          .font(.system(size: 10, weight: .semibold))
          .frame(width: 10)
      }
    } else {
      glyph
    }
  }
}

// Keep click handling, the tooltip, and VoiceOver on the status button.
@MainActor
final class LinkMenuBadge: NSHostingView<LinkMenuGlyph> {
  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  func attach(to button: NSStatusBarButton) {
    sizingOptions = []
    translatesAutoresizingMaskIntoConstraints = false
    setAccessibilityElement(false)
    button.addSubview(self)
    let width = rootView.state.width
    let spacer = NSImage(size: NSSize(width: width, height: rootView.state.height))
    spacer.accessibilityDescription = "Panel"
    button.image = spacer
    NSLayoutConstraint.activate([
      trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -6),
      centerYAnchor.constraint(equalTo: button.centerYAnchor),
      widthAnchor.constraint(equalToConstant: width),
      heightAnchor.constraint(equalToConstant: rootView.state.height),
    ])
  }
}
