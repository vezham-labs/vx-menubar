import AppKit
import LinkKit
import SwiftUI
import UniformTypeIdentifiers

struct SharedDrag: View {
  let item: SharedItem
  let canPublish: @MainActor @Sendable () -> Bool
  @State private var image: (original: Data, png: Data)?

  var body: some View {
    if item.kind.allows(name: item.name, size: item.data.count) {
      switch item.kind {
      case .file:
        handle("Drag to Finder").overlay {
          PromisedFileDrag(item: item, canPublish: canPublish)
        }
      case .text:
        if String(data: item.data, encoding: .utf8) != nil {
          handle("Drag to an app").onDrag {
            Self.provider(item.data, type: .utf8PlainText, canPublish: canPublish)
          }
        }
      case .image:
        Group {
          if let image, image.original == item.data {
            handle("Drag to an app").onDrag {
              Self.provider(image.png, type: .png, canPublish: canPublish)
            }
          } else {
            Color.clear.frame(height: 1)
          }
        }.task(id: item.data) {
          guard let png = try? await SharedItem.image(item.data, requirePNG: true),
            !Task.isCancelled
          else { return }
          image = (item.data, png.data)
        }
      }
    }
  }

  // vx-bot/NOTE: AppKit can request either representation after the menu closes.
  static func provider(
    _ data: Data, type: UTType, canPublish: @escaping @MainActor @Sendable () -> Bool
  ) -> NSItemProvider {
    let provider = NSItemProvider()
    guard canPublish() else { return provider }
    if type == .png { provider.suggestedName = "Image.png" }
    provider.registerDataRepresentation(forTypeIdentifier: type.identifier, visibility: .all) {
      completion in
      Task { @MainActor in
        guard canPublish() else {
          completion(nil, CancellationError())
          return
        }
        completion(data, nil)
      }
      return nil
    }
    return provider
  }

  static func filePromise(
    _ item: SharedItem, canPublish: @escaping @MainActor @Sendable () -> Bool
  ) -> NSFilePromiseProvider? {
    guard item.kind == .file, item.kind.allows(name: item.name, size: item.data.count),
      canPublish()
    else { return nil }
    let delegate = FileWriter(item, canPublish: canPublish)
    let provider = NSFilePromiseProvider(fileType: UTType.data.identifier, delegate: delegate)
    // vx-bot/NOTE: Finder can request the file after the menu closes.
    // The delegate is weak, so retain it for the life of this promise.
    provider.userInfo = delegate
    return provider
  }

  private func handle(_ caption: String) -> some View {
    Label(caption, systemImage: "hand.draw").font(.callout).foregroundStyle(.secondary)
      .padding(.vertical, 4).contentShape(Rectangle())
  }
}

private struct PromisedFileDrag: NSViewRepresentable {
  let item: SharedItem
  let canPublish: @MainActor @Sendable () -> Bool

  func makeNSView(context: Context) -> Source { Source() }
  func updateNSView(_ view: Source, context: Context) { view.drag = self }

  final class Source: NSView, NSDraggingSource {
    var drag: PromisedFileDrag?
    private var dragging = false

    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    override func mouseDown(with event: NSEvent) { dragging = false }

    override func mouseDragged(with event: NSEvent) {
      guard !dragging, let drag,
        let provider = SharedDrag.filePromise(drag.item, canPublish: drag.canPublish),
        let icon = NSImage(systemSymbolName: "doc", accessibilityDescription: drag.item.name)
      else { return }
      let dragItem = NSDraggingItem(pasteboardWriter: provider)
      let location = convert(event.locationInWindow, from: nil)
      dragItem.setDraggingFrame(
        NSRect(x: location.x - 12, y: location.y - 12, width: 24, height: 24), contents: icon)
      dragging = true
      beginDraggingSession(with: [dragItem], event: event, source: self)
    }

    func draggingSession(
      _ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation { .copy }
  }
}

private final class FileWriter: NSObject, NSFilePromiseProviderDelegate, Sendable {
  let item: SharedItem
  let canPublish: @MainActor @Sendable () -> Bool

  init(_ item: SharedItem, canPublish: @escaping @MainActor @Sendable () -> Bool) {
    self.item = item
    self.canPublish = canPublish
  }

  func filePromiseProvider(
    _ filePromiseProvider: NSFilePromiseProvider, fileNameForType fileType: String
  ) -> String {
    item.name
  }

  func filePromiseProvider(_ filePromiseProvider: NSFilePromiseProvider, writePromiseTo url: URL)
    async throws
  {
    try await item.save(to: url, canPublish: canPublish)
  }
}
