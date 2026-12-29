import AppKit
import LinkKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class EdgeDrop {
  var share: (UUID) -> LinkShare? = { _ in nil }
  var review: (UUID) -> Void = { _ in }
  private var window: NSPanel?
  private(set) var destination: TrustedPeer?
  private var pending: Task<Void, Never>?
  private var dismissal: Task<Void, Never>?
  private var dragging = false

  func check(_ routes: [TrustedPeer]) {
    if let destination, !routes.contains(destination) || share(destination.id)?.canPrepare != true {
      close()
    }
  }

  func move(to route: TrustedPeer?) {
    if let destination {
      // vx-bot/NOTE: Only a visible target extends the active drag past the edge.
      // A new drag must validate its own pasteboard, even on the same route.
      if dragging, route == nil || route == destination {
        if let window, window.frame.insetBy(dx: -8, dy: -8).contains(NSEvent.mouseLocation) {
          return
        }
        if route != nil, pending != nil { return }
      }
      close()
    }
    guard let route else { return }
    destination = route
    dragging = true
    // vx-bot/NOTE: Keep pasteboard and window work out of the event tap.
    pending = Task { @MainActor [weak self] in
      guard let self, !Task.isCancelled else { return }
      guard let share = share(route.id), share.canPrepare,
        NSPasteboard(name: .drag).availableType(from: [.fileURL, .string, .png, .tiff]) != nil
      else {
        if !Task.isCancelled { close() }
        return
      }
      guard !Task.isCancelled else { return }
      pending = nil
      present(route, share: share)
    }
  }

  func release() {
    guard dragging else { return }
    // vx-bot/NOTE: AppKit may deliver onDrop after mouse-up for a visible panel.
    guard window != nil else {
      close()
      return
    }
    dragging = false
    dismissal?.cancel()
    dismissal = Task { @MainActor [weak self] in
      do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
      guard !Task.isCancelled else { return }
      self?.close()
    }
  }

  private func close() {
    pending?.cancel()
    pending = nil
    dismissal?.cancel()
    dismissal = nil
    if let window {
      Task { @MainActor in window.orderOut(nil) }
    }
    window = nil
    dragging = false
    destination = nil
  }

  static func frame(in area: CGRect, at point: CGPoint, edge: LinkKit.Edge) -> CGRect {
    let width = min(216, area.width)
    let height = min(66, area.height)
    var x = max(area.minX, min(point.x - width / 2, area.maxX - width))
    var y = max(area.minY, min(point.y - height / 2, area.maxY - height))
    if edge.isVertical {
      y = edge == .top ? area.maxY - height : area.minY
    } else {
      x = edge.isLeft ? area.minX : area.maxX - width
    }
    return CGRect(x: x, y: y, width: width, height: height)
  }

  private func present(_ route: TrustedPeer, share: LinkShare) {
    let point = NSEvent.mouseLocation
    guard let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) else {
      close()
      return
    }
    let frame = Self.frame(in: screen.frame, at: point, edge: route.edge)
    let panel = NSPanel(
      contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered, defer: false)
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hidesOnDeactivate = false
    panel.level = .popUpMenu
    panel.collectionBehavior = [.transient, .moveToActiveSpace, .fullScreenAuxiliary]
    let view = HStack {
      Image(systemName: "square.and.arrow.up").font(.title2)
      VStack(alignment: .leading) {
        Text(route.name).font(.headline).lineLimit(1).truncationMode(.middle)
        Text("Drop to review").font(.callout).foregroundStyle(.secondary)
      }
    }
    .padding(.horizontal, 12).frame(width: frame.width, height: frame.height)
    .glassEffect(.regular, in: .rect(cornerRadius: 18)).contentShape(Rectangle())
    .onDrop(of: [UTType.fileURL, .plainText, .image], isTargeted: nil) {
      [weak self, weak panel] providers in
      guard let self, let panel, window === panel, destination == route,
        self.share(route.id) === share, share.drop(providers, from: NSPasteboard(name: .drag))
      else { return false }
      Task { @MainActor [weak self] in
        guard let self else { return }
        if window === panel { close() }
        if self.share(route.id) === share { review(route.id) }
      }
      return true
    }
    panel.contentView = NSHostingView(rootView: view)
    window = panel
    panel.orderFrontRegardless()
    dismissal = Task { @MainActor [weak self] in
      while !Task.isCancelled {
        do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
        guard !Task.isCancelled else { return }
        if NSEvent.pressedMouseButtons & 1 == 0 {
          self?.release()
          return
        }
      }
    }
  }
}
