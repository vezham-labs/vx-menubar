import AppKit
import LinkKit
import SwiftUI
import UniformTypeIdentifiers

struct SharedDrag: View {
  let item: SharedItem
  @State private var image: (original: Data, png: Data)?

  var body: some View {
    if item.kind.allows(name: item.name, size: item.data.count) {
      switch item.kind {
      case .file:
        handle("Drag to Finder").overlay { PromisedFileDrag(item: item) }
      case .text:
        if let text = String(data: item.data, encoding: .utf8) {
          handle("Drag to an app").onDrag { NSItemProvider(object: text as NSString) }
        }
      case .image:
        Group {
          if let image, image.original == item.data {
            handle("Drag to an app").onDrag {
              let provider = NSItemProvider()
              provider.suggestedName = "Image.png"
              provider.registerDataRepresentation(
                forTypeIdentifier: UTType.png.identifier, visibility: .all
              ) {
                completion in
                completion(image.png, nil)
                return nil
              }
              return provider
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

  private func handle(_ caption: String) -> some View {
    Label(caption, systemImage: "hand.draw").font(.callout).foregroundStyle(.secondary)
      .padding(.vertical, 4).contentShape(Rectangle())
  }
}

private struct PromisedFileDrag: NSViewRepresentable {
  let item: SharedItem

  func makeNSView(context: Context) -> Source { Source() }
  func updateNSView(_ view: Source, context: Context) { view.item = item }

  final class Source: NSView, NSDraggingSource {
    var item: SharedItem?
    private var dragging = false

    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    override func mouseDown(with event: NSEvent) { dragging = false }

    override func mouseDragged(with event: NSEvent) {
      guard !dragging, let item,
        let icon = NSImage(systemSymbolName: "doc", accessibilityDescription: item.name)
      else { return }
      let delegate = FileWriter(item)
      let provider = NSFilePromiseProvider(fileType: UTType.data.identifier, delegate: delegate)
      // vx-bot/NOTE: The promise delegate is weak. Finder may request the data
      // after Panel has dismissed its menu, so retain it with the individual promise.
      provider.userInfo = delegate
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

  init(_ item: SharedItem) { self.item = item }

  func filePromiseProvider(
    _ filePromiseProvider: NSFilePromiseProvider, fileNameForType fileType: String
  ) -> String {
    item.name
  }

  func filePromiseProvider(_ filePromiseProvider: NSFilePromiseProvider, writePromiseTo url: URL)
    async throws
  {
    try await item.save(to: url)
  }
}
