import Foundation
import Testing

@testable import LinkKit

@Test(arguments: [
  Message.adjust("Display", 1, 0.5), .inputAllowed(true), .inputAllowed(false, pause: .secureInput),
  .inputAllowed(true, pause: .secureInput),
  .inputAllowed(false, pause: .secureInput, wantsInput: true, appName: "Terminal"),
  .enter(0.35, .upper),
  .move(-9, 40), .button(false, true, 1), .key(12, true, 0, false), .media(2),
  .scroll(ScrollPacket(x: 1, y: -2, phase: 2)), .leave(0.5),
])
func fragmentedAndBatchedFrames(_ message: Message) throws {
  var data = try JSONEncoder().encode(message)
  data.append(10)
  var buffer = FrameBuffer()
  #expect(try buffer.receive(data.prefix(3)).isEmpty)
  #expect(try buffer.receive(data.dropFirst(3) + data) == [message, message])
  #expect(throws: (any Error).self) {
    _ = try buffer.receive(Data(repeating: 1, count: 16 * 1024 + 1))
  }
}

@Test func fragmentedGestureAndAdjacentFramesPreserveOrder() throws {
  let gesture = try #require(NativeGesture(Data(repeating: 0xFF, count: NativeGesture.maximumSize)))
  let frames: [Message] = [
    .gesture(gesture), .scroll(ScrollPacket(x: 3, y: 0, phase: 1)), .move(-9, 5), .gesture(gesture),
    .scroll(ScrollPacket(x: 0, y: 0, phase: 4)), .leave(0.7),
  ]
  var wire = Data()
  for message in frames { wire.append(try FrameBuffer.encode(message)) }
  var buffer = FrameBuffer()
  var received: [Message] = []
  for size in [1, 128, 4096, FrameBuffer.limit + 1, wire.count] {
    let chunk = wire.prefix(size)
    received += try buffer.receive(chunk)
    wire.removeFirst(chunk.count)
  }
  #expect(received == frames)
}

@Test func oversizedFrameCannotHideBehindCompleteMessages() throws {
  var buffer = FrameBuffer()
  var bytes = try FrameBuffer.encode(.move(1, -2))
  bytes.append(Data(repeating: 32, count: FrameBuffer.limit))
  #expect(try buffer.receive(bytes) == [.move(1, -2)])
  #expect(throws: Failure.invalid) {
    _ = try buffer.receive(FrameBuffer.encode(.ping))
  }
}

@Test(arguments: [true, false]) @MainActor func encryptedLoopback(matchingKey: Bool) async throws {
  let receiver = Channel()
  let sender = Channel()
  defer {
    receiver.stop()
    sender.stop()
  }
  var received = [Message]()
  var error = ""
  sender.onClose = { error = $0 }
  receiver.onClose = { error = $0 }
  receiver.onMessage = { received.append($0) }
  let secret = Channel.makeCode()
  try receiver.listen(code: secret, port: .any, loopback: true)
  for _ in 0..<60 where receiver.listeningPort == nil {
    try await Task.sleep(for: .milliseconds(50))
  }
  let port = try #require(receiver.listeningPort)
  // vx-bot/NOTE: 0xFF encodes as base64 slashes, the worst case for JSON escaping.
  // Two full-size gestures must cross a read boundary without losing adjacent frames.
  let gesture = try #require(NativeGesture(Data(repeating: 0xFF, count: NativeGesture.maximumSize)))
  let frames: [Message] = [
    .adjust("Display", 1, 0.5), .enter(0.4, .full), .gesture(gesture), .move(9, 3),
    .gesture(gesture), .leave(0.25),
  ]
  sender.onReady = { [weak sender] in
    for frame in frames { sender?.send(frame) }
  }
  try sender.connect(host: "127.0.0.1", code: matchingKey ? secret : Channel.makeCode(), port: port)
  for _ in 0..<100 where received.count < frames.count && error.isEmpty {
    try await Task.sleep(for: .milliseconds(50))
  }
  if !matchingKey {
    #expect(!error.isEmpty)
    #expect(!receiver.ready)
    #expect(received.isEmpty)
    return
  }
  #expect(error.isEmpty)
  #expect(received == frames)
}

@Test func pairingMetadataNeverGrantsInput() throws {
  var peer = TrustedPeer(id: UUID(), name: "Mini", receiving: true, enabled: true)
  peer.input = true
  peer.edge = .upper
  let data = try JSONEncoder().encode(peer)
  let metadata = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
  #expect(Set(metadata.keys) == ["id", "name", "receiving", "enabled"])
  let restored = try JSONDecoder().decode(TrustedPeer.self, from: data)
  #expect(restored.id == peer.id && restored.enabled && restored.receiving)
  #expect(!restored.input && restored.edge == .full)
}
