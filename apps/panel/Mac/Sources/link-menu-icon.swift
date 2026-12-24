import AppKit
import SwiftUI

enum LinkMenuState: Equatable {
  case disconnected, connecting, connected, controlling, receiving, paused, secureInput

  var activeInput: Bool { self == .controlling || self == .receiving }
  var hasIndicator: Bool { self != .disconnected }
  var height: CGFloat { self == .receiving ? 22 : 18 }
  var width: CGFloat {
    switch self {
    case .receiving: 38
    case .paused: 30
    case .secureInput: 32
    default: 18
    }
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
        switch state {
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
          Circle().fill(.green).frame(width: 4, height: 4).offset(x: 5.25, y: 5.9)
        case .controlling:
          arrow.foregroundStyle(mint)
        case .receiving:
          arrow
        case .disconnected, .paused, .secureInput:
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
    .scaleEffect(x: state == .receiving ? -1 : 1, y: 1)
    .offset(x: 3.25, y: state == .receiving ? 5.9 : 6.4)
  }

  var body: some View {
    if state == .receiving {
      let shape = RoundedRectangle(cornerRadius: 6)
      let tint =
        scheme == .dark
        ? mint.opacity(0.28)
        : Color(red: 98 / 255, green: 251 / 255, blue: 209 / 255).opacity(0.20)
      let material: Glass = reduceTransparency || contrast == .increased ? .regular : .clear
      glyph
        .foregroundStyle(scheme == .dark ? Color.white : Color(red: 0.05, green: 0.17, blue: 0.16))
        .frame(width: state.width, height: state.height)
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
    } else if state == .secureInput {
      HStack(spacing: 2) {
        glyph
        Image(systemName: "lock.fill")
          .font(.system(size: 12, weight: .semibold))
          .foregroundStyle(scheme == .dark ? Color.orange : Color(red: 0.67, green: 0.31, blue: 0))
          .frame(width: 12)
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
