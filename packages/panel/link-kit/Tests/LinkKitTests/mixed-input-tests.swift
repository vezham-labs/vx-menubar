import Foundation
import Testing

@testable import LinkKit

@Test @MainActor func dragKeysAndMomentumSurviveAFileTransfer() async throws {
  let sender = Channel(coalescingScroll: true)
  let receiver = Channel(coalescingScroll: true)
  defer {
    sender.onMessage = { _ in }
    receiver.onMessage = { _ in }
    sender.stop()
    receiver.stop()
  }

  let code = Channel.makeCode()
  try receiver.listen(code: code, port: .any, loopback: true, invitation: false)
  for _ in 0..<100 where receiver.listeningPort == nil {
    try await Task.sleep(for: .milliseconds(50))
  }
  try sender.connect(
    host: "127.0.0.1", code: code, port: #require(receiver.listeningPort))
  for _ in 0..<100 where !sender.ready || !receiver.ready {
    try await Task.sleep(for: .milliseconds(50))
  }
  try #require(sender.ready && receiver.ready)

  let input: [Message] = [
    .enter(0.5, .full), .button(false, true, 1), .move(8, -4), .button(false, false, 1),
    .key(7, true, 0, false), .key(7, false, 0, false),
    .scroll(.init(x: 0, y: 0, phase: 1)),
    .scroll(.init(x: -95, y: 0, phase: 2)),
    .scroll(.init(x: 12, y: 0, phase: 2)),
    .scroll(.init(x: 0, y: 0, phase: 4)),
    .scroll(.init(x: 0, y: 0, momentum: 1)),
    .scroll(.init(x: 0, y: 5, momentum: 2)),
    .scroll(.init(x: 0, y: 0, momentum: 3)), .leave(0.5),
  ]
  var sent = Transfer()
  var received = Transfer()
  var observed = [Message]()
  var injected = false
  let payload = Data((0..<131_093).map { UInt8(truncatingIfNeeded: $0) })
  sender.onMessage = { message in
    guard case .transfer(let packet) = message else {
      Issue.record("Unexpected reply to file transfer")
      return
    }
    if let next = sent.receive(packet) {
      sender.send(.transfer(next))
      // Exercise input between chunks while the first acknowledgement is outstanding.
      if !injected, case .chunk = next {
        injected = true
        for event in input { sender.send(event) }
      }
    }
  }
  receiver.onMessage = { message in
    guard case .transfer(let packet) = message else {
      #expect(received.phase == .receiving)
      observed.append(message)
      return
    }
    if let reply = received.receive(packet) { receiver.send(.transfer(reply)) }
    if received.phase == .pending, let approval = received.accept() {
      receiver.send(.transfer(approval))
    }
  }

  let offer = sent.start(kind: .file, name: "Sample.bin", data: payload)
  sender.send(.transfer(try #require(offer)))
  for _ in 0..<200 where sent.phase != .sent && sender.ready && receiver.ready {
    try await Task.sleep(for: .milliseconds(25))
  }
  #expect(observed == input)
  #expect(sent.phase == .sent)
  #expect(received.phase == .received)
  #expect(received.received == payload)
}
