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
  private let clock: () -> ContinuousClock.Instant
  private var lastChange: ContinuousClock.Instant
  private var transfer = Transfer()
  private var activeOperation: Task<Void, Never>?
  private var receipt: UUID?
  @Published private var review: Review?
  var prepared: SharedItem? { review?.item }

  private struct Review: Sendable {
    let item: SharedItem
    let transfer: Transfer
    let request: TransferMessage

    // vx-bot/NOTE: Hashing a full file on the main actor stalls pointer input.
    // Stage it privately, without sending an offer until the user confirms.
    @concurrent static func prepare(_ item: SharedItem) async throws -> Review? {
      try Task.checkCancellation()
      var transfer = Transfer()
      guard let request = transfer.start(kind: item.kind, name: item.name, data: item.data)
      else { return nil }
      return Review(item: item, transfer: transfer, request: request)
    }
  }

  @Published private(set) var phase: Transfer.Phase = .idle
  @Published private(set) var progress = 0.0
  @Published private(set) var working = false
  private var dropStarted: ContinuousClock.Instant?
  var loadingDrop: Bool { dropStarted != nil }
  @Published private(set) var message = ""
  var offer: TransferOffer? { transfer.offer }
  var ready: Bool { phase == .idle && prepared == nil && !working }
  // vx-bot/NOTE: Idle is also used for expiry and reconnect. A blocked share
  // stays idle without advertising itself as a drop destination.
  var canPrepare: Bool { connected && ready && allowed() }
  var receivedItem: SharedItem? {
    guard let data = transfer.received, let offer else { return nil }
    return SharedItem(kind: offer.kind, name: offer.name, data: data)
  }

  // vx-bot/NOTE: A drag provider can outlive the review. The peer may reuse
  // an offer ID, so bind the provider to this local receipt.
  var canPublish: @MainActor @Sendable () -> Bool {
    { [weak self, receipt] in
      guard let self, let receipt else { return false }
      return self.receipt == receipt && self.connected && self.phase == .received && self.allowed()
    }
  }

  init(
    peer: String, allowed: @escaping () -> Bool, send: @escaping (TransferMessage) -> Void,
    attention: @escaping (Bool) -> Void, clock: @escaping () -> ContinuousClock.Instant = { .now }
  ) {
    self.peer = peer
    self.allowed = allowed
    self.send = send
    self.attention = attention
    self.clock = clock
    lastChange = clock()
  }

  private func clear() {
    // vx-bot/NOTE: Cancel the work itself so a suspended save or copy checks
    // cancellation before publishing the file or replacing the pasteboard.
    activeOperation?.cancel()
    activeOperation = nil
    dropStarted = nil
    working = false
    review = nil
    receipt = nil
    transfer.reset()
    phase = .idle
    progress = 0
    message = ""
    attention(false)
  }

  // vx-bot/NOTE: Attention is keyed by peer. A stale menu action must never
  // clear a new offer after that peer reconnects.
  func disconnect() {
    guard connected else { return }
    connected = false
    clear()
  }

  func cancel() {
    guard connected else { return }
    let response = transfer.cancel()
    clear()
    if connected, let response { send(response) }
  }

  // vx-bot/NOTE: A completed result can be dismissed. A received item still
  // holds data for Save or Copy, so it must follow the normal expiry path.
  private var showingResult: Bool {
    phase == .sent || phase == .failed || phase == .cancelled
  }

  func expire(now: ContinuousClock.Instant? = nil) {
    // vx-bot/NOTE: A silent drag source must not reserve the share indefinitely.
    // Open pickers and save sheets still wait for the user's response.
    guard !ready, !working || loadingDrop,
      (dropStarted ?? lastChange).duration(to: now ?? clock()) >= .seconds(120)
    else { return }
    if showingResult {
      clear()
      return
    }
    cancel()
    message = "Transfer expired."
  }

  private func perform(_ work: @escaping @MainActor () async throws -> Void) {
    message = ""
    working = true
    activeOperation = Task {
      defer {
        if !Task.isCancelled {
          activeOperation = nil
          dropStarted = nil
          working = false
        }
      }
      do {
        guard !Task.isCancelled, connected, allowed() else { return }
        try await work()
      } catch is CancellationError {
      } catch {
        guard !Task.isCancelled else { return }
        message = error.localizedDescription
      }
    }
  }

  func drop(_ providers: [NSItemProvider], from board: NSPasteboard) -> Bool {
    guard canPrepare, providers.count == 1, let provider = providers.first else { return false }
    let file: URL?
    do {
      file = try SharedItem.droppedFile(on: board, provider: provider)
    } catch {
      message = error.localizedDescription
      return false
    }
    let started = prepare { [self] in
      if let file { return try await SharedItem.load(file: file) }
      return try await SharedItem.load(provider) { connected && allowed() }
    }
    if started { dropStarted = clock() }
    return started
  }

  @discardableResult
  func prepare(
    reviewAfterPicking: Bool = false, _ load: @escaping @MainActor () async throws -> SharedItem
  ) -> Bool {
    guard canPrepare else { return false }
    perform { [self] in
      let item = try await load()
      guard !Task.isCancelled, connected, allowed() else { return }
      let candidate = try await Review.prepare(item)
      guard !Task.isCancelled, connected, allowed() else { return }
      guard let candidate else {
        message = "This item can’t be shared."
        return
      }
      review = candidate
      lastChange = clock()
      attention(true)
      if reviewAfterPicking { showReview() }
    }
    return true
  }

  // vx-bot/NOTE: The menu is a nonactivating panel. Without activation,
  // AppKit can open the standalone picker behind the previous app.
  private static func present(_ dialog: NSSavePanel) async throws -> URL {
    NSApp.activate(ignoringOtherApps: true)
    dialog.level = .floating
    return try await selectedURL {
      guard await dialog.begin() == .OK else { return nil }
      return dialog.url
    } cancel: { [weak dialog] in
      dialog?.cancel(nil)
    }
  }

  // vx-bot/NOTE: A disconnected picker can return a selection before AppKit
  // processes its cancellation. Never pass that URL to a reader or writer.
  static func selectedURL(
    _ present: @MainActor () async -> URL?, cancel: @escaping @MainActor @Sendable () -> Void
  ) async throws -> URL {
    let url = try await withTaskCancellationHandler {
      try Task.checkCancellation()
      return await present()
    } onCancel: {
      Task { @MainActor in cancel() }
    }
    try Task.checkCancellation()
    guard let url else { throw CancellationError() }
    return url
  }

  func chooseFile() {
    prepareFile {
      let dialog = NSOpenPanel()
      dialog.allowsMultipleSelection = false
      dialog.canChooseDirectories = false
      dialog.resolvesAliases = false
      dialog.prompt = "Choose"
      return try await Self.present(dialog)
    }
  }

  func prepareFile(_ select: @escaping @MainActor () async throws -> URL) {
    prepare(reviewAfterPicking: true) { [self] in
      let url = try await select()
      // vx-bot/NOTE: Secure Input can start while the picker is open.
      guard !Task.isCancelled, connected, allowed() else { throw CancellationError() }
      return try await SharedItem.load(file: url)
    }
  }

  func offerPrepared() {
    guard connected, allowed(), let review else { return }
    transfer = review.transfer
    self.review = nil
    synchronize()
    send(review.request)
  }

  func accept() {
    guard connected, allowed(), let response = transfer.accept() else { return }
    synchronize()
    send(response)
  }

  func receive(_ message: TransferMessage) {
    guard connected else { return }
    switch message {
    case .offer:
      guard !working, prepared == nil, allowed() else {
        send(.cancel(message.id))
        return
      }
      if showingResult { clear() }
    case .cancel:
      break
    case .ack(_, let end) where end == offer?.size:
      // vx-bot/NOTE: A valid final ACK confirms bytes already delivered.
      // Transfer still checks the ID, phase and offset before marking it sent.
      break
    case .accept, .chunk, .ack:
      // vx-bot/NOTE: Secure Input may begin between two packets. Ignore
      // unrelated identifiers and still let either peer cancel.
      if message.id == offer?.id, phase == .offering || phase == .sending || phase == .receiving,
        !allowed()
      {
        cancel()
        self.message = "Transfer interrupted."
        return
      }
    }
    // vx-bot/NOTE: Even a sub-percent chunk is activity. An ignored response is not.
    let previous = transfer.progress
    let response = transfer.receive(message)
    if phase != transfer.phase || previous != transfer.progress { synchronize() }
    if let response { send(response) }
  }

  private func synchronize() {
    lastChange = clock()
    if phase != transfer.phase {
      if transfer.phase == .received { receipt = UUID() }
      phase = transfer.phase
      if phase == .pending { message = "" }
      attention(phase == .pending || phase == .received)
    }
    if transfer.progress == 1 || abs(progress - transfer.progress) >= 0.01 {
      progress = transfer.progress
    }
  }

  func useItem() {
    let authorize = canPublish
    useItem { [self] item in
      if item.kind == .file {
        let dialog = NSSavePanel()
        dialog.nameFieldStringValue = item.name
        dialog.isExtensionHidden = false
        let url = try await Self.present(dialog)
        guard !Task.isCancelled, connected, allowed() else { throw CancellationError() }
        try await item.save(to: url, canPublish: authorize)
      } else {
        try await item.copy(canPublish: authorize)
      }
    }
  }

  func useItem(_ write: @escaping @MainActor (SharedItem) async throws -> Void) {
    guard !working, connected, allowed(), let item = receivedItem else { return }
    perform { [self] in
      defer {
        // vx-bot/NOTE: A save sheet may outlast the transfer timeout. Leave a
        // full retry window after cancellation or a destination collision.
        if !Task.isCancelled, phase == .received { lastChange = clock() }
      }
      try await write(item)
      guard !Task.isCancelled else { return }
      activeOperation = nil
      clear()
      message = item.kind == .file ? "File saved." : "Copied to this Mac."
    }
  }
}
