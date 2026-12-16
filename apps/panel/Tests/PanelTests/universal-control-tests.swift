import Foundation
import Testing

@testable import Panel

private let keyboard = UniversalMatch.Entry.heading("Link keyboard and mouse to")
private let mirror = UniversalMatch.Entry.heading("Mirror or extend to")
private let mini = UniversalMatch.Entry.device("Mac mini", marked: false, enabled: true)

@Test func onlyAnExactKeyboardMenuMatchCanConnect() {
  let other = UniversalMatch.Entry.device("Mac mini 2", marked: false, enabled: true)
  #expect(
    UniversalMatch.decide([mirror, mini, keyboard, other, mini], name: "Mac mini") == .connect(4))
  for entries in [
    [mirror, mini], [keyboard, other, mirror, mini], [keyboard, .separator, mini],
    [keyboard, .heading("Another section"), mini], [mini],
    [keyboard, .device("Mac mini", marked: false, enabled: false)],
  ] {
    #expect(UniversalMatch.decide(entries, name: "Mac mini") == .stop(.unavailable))
  }
}

@Test func neverToggleLinkedOrUncertainDevices() {
  let unreadable = UniversalMatch.Entry.device("Mac mini", marked: nil, enabled: true)
  #expect(UniversalMatch.decide([keyboard, unreadable], name: "Mac mini") == .stop(.unverified))
  let linked = UniversalMatch.Entry.device("Mac mini", marked: true, enabled: true)
  #expect(UniversalMatch.decide([keyboard, linked], name: "Mac mini") == .linked)
  #expect(UniversalMatch.decide([keyboard, linked, mini], name: "Mac mini") == .stop(.ambiguous))
  for name in ["", "Mac", " Mac mini", "Mac\nmini", String(repeating: "A", count: 63)] {
    #expect(!UniversalMatch.usable(name))
  }
  #expect(UniversalMatch.tile("vezham’s Mac mini, DELL SE2726D", matches: "vezham’s Mac mini"))
  #expect(!UniversalMatch.tile("Mac mini 2, DELL", matches: "Mac mini"))
}

@Test @MainActor func repeatedAutomaticChecksAreBoundedAndManualChecksRetry() async {
  let control = UniversalControl { _ in .linked }
  let id = UUID()
  func check(manual: Bool) async -> UniversalStatus {
    await withCheckedContinuation { continuation in
      control.check(id: id, name: "Mini", manual: manual) { continuation.resume(returning: $0) }
    }
  }
  #expect(await check(manual: false) == .linked)
  #expect(await check(manual: false) == .unverified)
  #expect(await check(manual: true) == .linked)
}

@Test @MainActor func cancelledCheckCannotReportSuccessInTheNextSession() async {
  let control = UniversalControl { _ in .linked }
  let id = UUID()
  var stale = false
  control.check(id: id, name: "Mini", manual: true) { _ in stale = true }
  control.cancel(id: id)
  let result: UniversalStatus = await withCheckedContinuation { continuation in
    control.check(id: id, name: "Mini", manual: false) { continuation.resume(returning: $0) }
  }
  #expect(result == .linked && !stale)
}
