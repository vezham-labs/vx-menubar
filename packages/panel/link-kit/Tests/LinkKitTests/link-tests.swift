import Foundation
import LinkKit
import Testing

@Test func splitWithoutGap() {
  for y in 0...900 {
    let f = Double(y) / 900
    #expect(Edge.upper.accepts(f) != Edge.lower.accepts(f))
  }
  #expect(Edge.upper.home(1) == 0.5)
  #expect(Edge.lower.home(0) == 0.5)
  #expect(Edge.full.home(0.76) == 0.76)
}

@Test func framedInput() throws {
  var data = try JSONEncoder().encode(Message.move(-9, 40))
  data.append(10)
  var buffer = FrameBuffer()
  #expect(try buffer.receive(data.prefix(3)).isEmpty)
  #expect(try buffer.receive(data.dropFirst(3) + data) == [.move(-9, 40), .move(-9, 40)])
  #expect(throws: (any Error).self) {
    _ = try buffer.receive(Data(repeating: 1, count: 16 * 1024 + 1))
  }
}

@Test(arguments: [true, false]) @MainActor func encryptedLoopback(matchingKey: Bool) async throws {
  let receiver = Channel()
  let sender = Channel()
  defer {
    receiver.stop()
    sender.stop()
  }
  var result: Message?
  var error = ""
  sender.onClose = { error = $0 }
  receiver.onClose = { error = $0 }
  receiver.onMessage = { result = $0 }
  let secret = Channel.makeCode()
  try receiver.listen(code: secret, port: .any, loopback: true)
  for _ in 0..<60 where receiver.listeningPort == nil {
    try await Task.sleep(for: .milliseconds(50))
  }
  let port = try #require(receiver.listeningPort)
  sender.onReady = { [weak sender] in sender?.send(.move(25, 10)) }
  try sender.connect(host: "127.0.0.1", code: matchingKey ? secret : Channel.makeCode(), port: port)
  for _ in 0..<100 where result == nil && error.isEmpty {
    try await Task.sleep(for: .milliseconds(50))
  }
  if !matchingKey {
    #expect(!error.isEmpty)
    #expect(!receiver.ready)
    #expect(result == nil)
    return
  }
  #expect(error.isEmpty)
  #expect(result == .move(25, 10))
}
