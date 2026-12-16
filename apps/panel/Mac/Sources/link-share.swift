import AppKit
import Combine
import LinkKit

@MainActor
final class LinkShare: ObservableObject {
  let peer: String
  private let send: (TransferMessage) -> Void
  var showReview: () -> Void = {}
  private let attention: (Bool) -> Void
  private let allowed: () -> Bool
  private var connected = true
  private var lastChange = ContinuousClock.now
  private var transfer = Transfer()
  private var activeOperation: UUID?
  @Published private(set) var prepared: SharedItem?
  @Published private(set) var phase: Transfer.Phase = .idle
  @Published private(set) var progress = 0.0
  @Published private(set) var working = false
  @Published private(set) var message = ""
  var offer: TransferOffer? { transfer.offer }
  var ready: Bool { phase == .idle && prepared == nil && !working }
  var receivedItem: SharedItem? {
    guard let data = transfer.received, let offer else { return nil }
    return SharedItem(kind: offer.kind, name: offer.name, data: data)
  }

  init(
    peer: String, allowed: @escaping () -> Bool, send: @escaping (TransferMessage) -> Void,
    attention: @escaping (Bool) -> Void
  ) {
    self.peer = peer
    self.allowed = allowed
    self.send = send
    self.attention = attention
  }

  private func clear() {
    activeOperation = nil
    working = false
    prepared = nil
    transfer.reset()
    phase = .idle
    progress = 0
    message = ""
    attention(false)
  }

  func disconnect() {
    connected = false
    clear()
  }

  func cancel() {
    let response = transfer.cancel()
    clear()
    if connected, let response { send(response) }
  }

  func expire(now: ContinuousClock.Instant = .now) {
    guard !ready, !working, lastChange.duration(to: now) >= .seconds(120) else { return }
    cancel()
    message = "Transfer expired."
  }

  @discardableResult
  func prepare(
    reviewAfterPicking: Bool = false, _ load: @escaping @MainActor () async throws -> SharedItem
  ) -> Bool {
    guard connected, ready, allowed() else { return false }
    let operation = UUID()
    activeOperation = operation
    message = ""
    working = true
    Task {
      defer {
        if activeOperation == operation {
          working = false
          activeOperation = nil
        }
      }
      do {
        guard activeOperation == operation, connected, allowed() else { return }
        let item = try await load()
        guard activeOperation == operation, connected, allowed() else { return }
        prepared = item
        lastChange = .now
        attention(true)
        if reviewAfterPicking { showReview() }
      } catch is CancellationError {
      } catch {
        guard activeOperation == operation else { return }
        message = error.localizedDescription
      }
    }
    return true
  }

  // vx-bot/NOTE: The menu is a nonactivating panel. Without activation,
  // AppKit can open the standalone picker behind the previous app.
  private static func present(_ dialog: NSSavePanel) async -> NSApplication.ModalResponse {
    NSApp.activate(ignoringOtherApps: true)
    dialog.level = .floating
    return await dialog.begin()
  }

  func chooseFile() {
    prepare(reviewAfterPicking: true) {
      let dialog = NSOpenPanel()
      dialog.allowsMultipleSelection = false
      dialog.canChooseDirectories = false
      dialog.resolvesAliases = false
      dialog.prompt = "Choose"
      guard await Self.present(dialog) == .OK, let url = dialog.url else {
        throw CancellationError()
      }
      return try await SharedItem.load(file: url)
    }
  }

  func offerPrepared() {
    guard connected, allowed(), let item = prepared else { return }
    guard let request = transfer.start(kind: item.kind, name: item.name, data: item.data) else {
      clear()
      message = "This item can’t be shared."
      return
    }
    prepared = nil
    synchronize()
    send(request)
  }

  func accept() {
    guard connected, allowed(), let response = transfer.accept() else { return }
    synchronize()
    send(response)
  }

  func receive(_ message: TransferMessage) {
    guard connected else { return }
    if case .offer = message {
      guard !working, prepared == nil, allowed() else {
        send(.cancel(message.id))
        return
      }
      if phase == .sent || phase == .failed || phase == .cancelled { clear() }
    }
    let response = transfer.receive(message)
    if transfer.offer?.id == message.id { synchronize() }
    if let response { send(response) }
  }

  private func synchronize() {
    lastChange = .now
    if phase != transfer.phase {
      phase = transfer.phase
      if phase == .pending { message = "" }
      attention(phase == .pending || phase == .received)
    }
    if transfer.progress == 1 || abs(progress - transfer.progress) >= 0.01 {
      progress = transfer.progress
    }
  }

  func useItem() {
    guard !working, connected, allowed(), let item = receivedItem else { return }
    let operation = UUID()
    activeOperation = operation
    working = true
    message = ""
    Task {
      defer {
        if activeOperation == operation {
          working = false
          activeOperation = nil
        }
      }
      do {
        guard activeOperation == operation, connected, allowed() else { return }
        if item.kind == .file {
          let dialog = NSSavePanel()
          dialog.nameFieldStringValue = item.name
          dialog.isExtensionHidden = false
          guard await Self.present(dialog) == .OK, let url = dialog.url,
            activeOperation == operation, connected, allowed()
          else { return }
          try await item.save(to: url)
        } else {
          try await item.copy()
        }
        guard activeOperation == operation else { return }
        clear()
        message = item.kind == .file ? "File saved." : "Copied to this Mac."
      } catch {
        guard activeOperation == operation else { return }
        message = error.localizedDescription
      }
    }
  }
}
