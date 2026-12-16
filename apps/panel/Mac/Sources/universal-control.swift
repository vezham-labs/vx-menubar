import AppKit

enum UniversalStatus: Equatable, Sendable {
  case checking, linked, unavailable, ambiguous, needsAccess, unverified, busy

  var isLinked: Bool { self == .linked }

  var title: String {
    switch self {
    case .checking: "Checking…"
    case .linked: "Linked"
    case .unavailable: "Mac not listed"
    case .ambiguous: "Check Mac name"
    case .needsAccess: "Permission needed"
    case .unverified: "Unconfirmed"
    case .busy: "Check paused"
    }
  }

  var detail: String {
    switch self {
    case .checking: "Looking for this Mac in Displays…"
    case .linked: "macOS reported a linked keyboard and mouse."
    case .unavailable:
      "Keep both Macs awake and nearby. Check the Apple Account, Wi-Fi, Bluetooth and Handoff on both."
    case .ambiguous: "Use a unique computer name and check the Mac in Displays."
    case .needsAccess: "Allow Panel in Accessibility to check and reconnect in Displays."
    case .unverified: "Verify Link Keyboard and Mouse in Displays. Choose this Mac if it’s listed."
    case .busy: "Try again after leaving secure input or closing other display controls."
    }
  }
}

// vx-bot/NOTE: Treat the peer’s advertised name only as a lookup key. Never
// operate on a fuzzy match, an ambiguous label or a different menu section.
enum UniversalMatch {
  enum Entry: Equatable {
    case heading(String)
    case device(String, marked: Bool?, enabled: Bool)
    case separator
  }

  enum Decision: Equatable {
    case linked
    case connect(Int)
    case stop(UniversalStatus)
  }

  static func usable(_ name: String) -> Bool {
    !name.isEmpty && name != "Mac" && name.count < 63
      && name == name.trimmingCharacters(in: .whitespacesAndNewlines)
      && !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
  }

  static func tile(_ label: String, matches name: String) -> Bool {
    label == name
      || (label.hasPrefix(name + ", ") && !label.dropFirst(name.count + 2).contains(", "))
  }

  static func decide(_ entries: [Entry], name: String) -> Decision {
    guard usable(name) else { return .stop(.ambiguous) }
    var keyboard = false
    var matches = [Int]()
    for (index, entry) in entries.enumerated() {
      switch entry {
      case .heading(let heading):
        keyboard = heading.lowercased() == "link keyboard and mouse to"
      case .separator:
        keyboard = false
      case .device(let label, _, _):
        if keyboard && label == name { matches.append(index) }
      }
    }
    guard let index = matches.first else { return .stop(.unavailable) }
    guard matches.count == 1 else { return .stop(.ambiguous) }
    guard case .device(_, let marked, let enabled) = entries[index] else {
      return .stop(.unverified)
    }
    guard let marked else { return .stop(.unverified) }
    if marked { return .linked }
    return enabled ? .connect(index) : .stop(.unavailable)
  }
}

@MainActor
final class UniversalControl {
  typealias Probe = @Sendable (String) async -> UniversalStatus
  private let probe: Probe
  private var lastCheck = [UUID: ContinuousClock.Instant]()
  private var pending = [UUID: Task<Void, Never>]()
  private static var tail: Task<Void, Never>?

  init(probe: @escaping Probe = { name in await UniversalControlSettings().check(name) }) {
    self.probe = probe
  }

  func check(
    id: UUID, name: String, manual: Bool,
    completion: @escaping @MainActor (UniversalStatus) -> Void
  ) {
    guard pending[id] == nil else { return }
    guard UniversalMatch.usable(name) else { return completion(.ambiguous) }
    if !manual, let previous = lastCheck[id], previous.duration(to: .now) < .seconds(30) {
      return completion(.unverified)
    }
    // vx-bot/NOTE: System Settings has a single Displays pane shared by all peers.
    let previous = Self.tail
    let work = Task { [weak self, probe] in
      await previous?.value
      guard !Task.isCancelled else { return }
      self?.lastCheck[id] = .now
      let status = await probe(name)
      guard !Task.isCancelled, let self else { return }
      pending[id] = nil
      completion(status)
    }
    pending[id] = work
    Self.tail = work
  }

  func cancel(id: UUID) {
    pending.removeValue(forKey: id)?.cancel()
  }

  func cancelAll() {
    for task in pending.values { task.cancel() }
    pending.removeAll()
  }

  static func arrangeDisplays() {
    let previous = tail
    tail = Task {
      await previous?.value
      await UniversalControlSettings().arrange()
    }
  }
}
