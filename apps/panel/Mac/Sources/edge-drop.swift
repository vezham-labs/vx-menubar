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
    if let route, let destination, route != destination { close() }
    if let window {
      if window.frame.insetBy(dx: -8, dy: -8).contains(NSEvent.mouseLocation) { return }
      close()
    }
    guard let route, pending == nil else { return }
    destination = route
    dragging = true
    // vx-bot/NOTE: Keep pasteboard and window work out of the event tap.
    pending = Task { @MainActor [weak self] in
      guard let self, !Task.isCancelled else { return }
      pending = nil
      guard let share = share(route.id), share.canPrepare, dragging,
        NSPasteboard(name: .drag).availableType(from: [.fileURL, .string, .png, .tiff]) != nil
      else { return }
      present(route, share: share)
    }
  }

  func release() {
    guard dragging else { return }
    dragging = false
    pending?.cancel()
    pending = nil
    dismissal?.cancel()
    dismissal = Task { @MainActor [weak self] in
      do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
      self?.close()
    }
  }

  private func close() {
    pending?.cancel()
    pending = nil
    dismissal?.cancel()
    dismissal = nil
    window?.orderOut(nil)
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
    guard let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) else { return }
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
    .onDrop(of: [UTType.fileURL, .plainText, .image], isTargeted: nil) { [weak self] providers in
      guard let self, destination == route, share.drop(providers) else { return false }
      Task { @MainActor [weak self] in
        self?.close()
        self?.review(route.id)
      }
      return true
    }
    panel.contentView = NSHostingView(rootView: view)
    window = panel
    panel.orderFrontRegardless()
    dismissal = Task { @MainActor [weak self] in
      while !Task.isCancelled {
        do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
        if NSEvent.pressedMouseButtons & 1 == 0 {
          self?.release()
          return
        }
      }
    }
  }
}
