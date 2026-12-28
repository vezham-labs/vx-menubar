import Foundation
import Testing

@testable import LinkKit

private func scroll(_ x: Int, _ y: Int, phase: Int64 = 2, momentum: Int64 = 0) -> Message {
  .scroll(ScrollPacket(x: x, y: y, phase: phase, momentum: momentum))
}

private func encoded(_ messages: [Message]) throws -> Data {
  var bytes = Data()
  for message in messages { bytes.append(try FrameBuffer.encode(message)) }
  return bytes
}

@Test func onlyContactBoundariesCarrySourceTimesAcrossReads() throws {
  let samples: [ScrollPacket] = [
    .init(x: 0, y: 0, phase: 1), .init(x: 0, y: -30, phase: 2),
    .init(x: 0, y: -6, phase: 4), .init(x: 0, y: -4, momentum: 1),
    .init(x: 0, y: 0, momentum: 3), .init(x: 0, y: 0, phase: 8),
  ]
  let tick: UInt64 = 9_007_199_254_740_993
  for (i, sample) in samples.enumerated() {
    let timed = sample.recordingContactTime(at: tick)
    #expect(timed.beginTimestamp == (i == 0 ? tick : nil))
    #expect(timed.liftTimestamp == (i == 2 || i == 5 ? tick : nil))
    #expect(sample.recordingContactTime(at: 0) == sample)
    let bytes = try encoded([.scroll(timed)])
    let split = bytes.count / 2
    var buffer = FrameBuffer()
    #expect(try buffer.receive(bytes.prefix(split), coalescingScroll: true).isEmpty)
    let result = try buffer.receive(bytes.dropFirst(split), coalescingScroll: true)
    #expect(result == [.scroll(timed)])
  }
}

@Test func scrollBurstPreservesPixelsAndPhaseBoundaries() throws {
  var buffer = FrameBuffer()
  let begin = scroll(0, 0, phase: 1)
  let change = scroll(-3, 12)
  let end = scroll(0, 0, phase: 4)
  let coast = scroll(-1, 2, phase: 0, momentum: 2)
  let stop = scroll(0, 0, phase: 0, momentum: 3)
  let messages = [begin] + Array(repeating: change, count: 32) + [end, coast, coast, stop]
  let bytes = try encoded(messages)
  #expect(try buffer.receive(bytes) == messages)
  let received = try buffer.receive(bytes, coalescingScroll: true)
  #expect(received == [begin, scroll(-96, 384), end, scroll(-2, 4, phase: 0, momentum: 2), stop])
}

@Test func bendsDoNotHideTheFirstDecisionAcrossFragmentedReads() throws {
  let began = scroll(0, 7, phase: 1)
  let first = scroll(8, 0)
  let bend = scroll(90, 0)
  let end = scroll(0, 0, phase: 4)
  let stream = [began, first, bend, end]
  let bytes = try encoded(stream)
  // Retain the seven points on begin even when a read ends partway
  // through either change. The first change locks the vertical axis.
  for cut in 0...bytes.count {
    var reader = FrameBuffer()
    let head = try reader.receive(bytes.prefix(cut), coalescingScroll: true)
    let tail = try reader.receive(bytes.dropFirst(cut), coalescingScroll: true)
    #expect(head + tail == stream)
  }
}

@Test func lockedScrollStillCombinesLaterMotionWithoutChangingMomentum() throws {
  let begin = scroll(0, 0, phase: 1)
  let lock = scroll(-8, -1)
  let bend = scroll(-1, -9)
  let end = scroll(0, 0, phase: 4)
  let coast = scroll(-1, -2, phase: 0, momentum: 2)
  var reader = FrameBuffer()
  let input = [begin, lock, bend, bend, end, coast, coast]
  let output = try reader.receive(encoded(input), coalescingScroll: true)
  #expect(output == [begin, lock, scroll(-2, -18), end, scroll(-2, -4, phase: 0, momentum: 2)])

  // Once the lock has reached the receiver, later reads cannot overwrite it.
  let prefix = try encoded([begin, lock])
  #expect(try reader.receive(prefix, coalescingScroll: true) == [begin, lock])
  let tail = try encoded([lock, bend, end])
  #expect(try reader.receive(tail, coalescingScroll: true) == [scroll(-9, -10), end])
}

@Test func scrollBurstNeverWaitsForAnotherRead() throws {
  let update = scroll(0, 3)
  let packet = try encoded([update])
  var buffer = FrameBuffer()
  #expect(try buffer.receive(packet + packet.prefix(2), coalescingScroll: true) == [update])
  #expect(try buffer.receive(packet.dropFirst(2), coalescingScroll: true) == [update])
}

@Test func scrollBurstPreservesLimitsAndBarriers() throws {
  let change = scroll(3, -2)
  let sum = scroll(6, -4)
  let gesture = try #require(NativeGesture(Data(repeating: 0, count: 8)))
  let barriers: [Message] = [
    .enter(0.5, .full), .leave(0.5), .move(2, 3), .button(false, false, 1),
    .key(45, true, 0, false), .gesture(gesture), .media(2), .ping,
    scroll(0, 0), scroll(-1, -1), scroll(1, 3), scroll(0, -1),
    scroll(1, -1, phase: 0), scroll(1, -1, phase: 1), scroll(1, -1, phase: 8),
    scroll(1, -1, phase: 0, momentum: 2), scroll(1, -1, momentum: 2),
    scroll(Int.max, Int.min), scroll(4097, -1), scroll(1, -4097),
  ]
  var buffer = FrameBuffer()
  for barrier in barriers {
    let bytes = try encoded([change, change, barrier, change, change])
    #expect(try buffer.receive(bytes, coalescingScroll: true) == [sum, barrier, sum])
  }
  let bytes = try encoded([scroll(2048, -2048), scroll(2048, -2048), change, change])
  #expect(try buffer.receive(bytes, coalescingScroll: true) == [scroll(4096, -4096), sum])
}

@Test @MainActor func onlySavedPeerChannelsOptIntoScrollCoalescing() throws {
  #expect(!Channel().coalescingScroll)
  #expect(!Pairing(name: "Air", receiving: true).channel.coalescingScroll)
  let peer = TrustedPeer(id: UUID(), name: "Mini", receiving: true, enabled: true)
  let store = MemorySecrets().open()
  try store.save(peer, secret: Channel.makeCode())
  var saved: Channel?
  let pool = Connections(store: store) { _, _, channel in saved = channel }
  pool.resume()
  defer { pool.suspend() }
  #expect(saved?.coalescingScroll == true)
}
