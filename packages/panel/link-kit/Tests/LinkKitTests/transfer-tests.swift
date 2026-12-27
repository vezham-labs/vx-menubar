import CryptoKit
import Foundation
import Testing

@testable import LinkKit

private func wire(_ message: TransferMessage?) throws -> TransferMessage {
  let encoded = try FrameBuffer.encode(.transfer(try #require(message)))
  #expect(encoded.count <= FrameBuffer.limit + 1)
  var decoder = FrameBuffer()
  let split = encoded.count / 2
  let partial = try decoder.receive(encoded.prefix(split))
  #expect(partial.isEmpty)
  let frames = try decoder.receive(encoded.suffix(from: split))
  guard frames.count == 1, case .transfer(let decoded) = frames[0] else { throw Failure.invalid }
  return decoded
}

@Test(arguments: [0, 1, 8192, 8193, 16384, 26000])
func transferWaitsForApprovalAndRoundTripsThroughBoundedFrames(_ count: Int) throws {
  // vx-bot/NOTE: An all-ones payload maximizes the number of slashes in base64.
  let bytes = Data(repeating: 255, count: count + 5).dropFirst(5)
  var sender = Transfer()
  var receiver = Transfer()
  let first = try wire(sender.start(kind: .file, name: "Capture.pdf", data: bytes))
  let item = try #require(sender.offer)
  #expect(first == .offer(item))
  #expect(item.size == count)
  #expect(sender.phase == .offering && sender.progress == 0)
  #expect(receiver.receive(first) == nil)
  #expect(receiver.phase == .pending && receiver.received == nil)
  var packet: TransferMessage? = try wire(receiver.accept())
  for _ in 0..<(count / 8192 + 3) {
    let response = sender.receive(try wire(packet))
    if sender.phase == .sent { break }
    #expect(receiver.received == nil)
    packet = receiver.receive(try wire(response))
  }
  #expect(sender.phase == .sent && sender.progress == 1)
  #expect(receiver.phase == .received && receiver.progress == 1)
  #expect(receiver.received == bytes)
  #expect(sender.received == nil)
  receiver.reset()
  #expect(receiver.phase == .idle && receiver.received == nil && receiver.offer == nil)
}

@Test func transferRejectsUnsafeNamesAndOversizedOrMalformedOffers() {
  var receiver = Transfer()
  let validDigest = Data(repeating: 1, count: 32)
  for name in [
    "", ".", "..", ".secret", "x/", "../a", "d\\a", "a:b", "a\0b", "a\nb", "a\u{202e}b", "   ",
    "x.", String(repeating: "ü", count: 128),
  ] {
    let item = TransferOffer(id: UUID(), kind: .file, name: name, size: 6, digest: validDigest)
    #expect(receiver.receive(.offer(item)) == .cancel(item.id))
  }
  for kind in [TransferKind.file, .text, .image] {
    #expect(kind.allows(name: "Vezham 01", size: kind.limit))
    for size in [-1, kind.limit + 1, .max] {
      let item = TransferOffer(
        id: UUID(), kind: kind, name: "Content", size: size, digest: validDigest)
      #expect(receiver.receive(.offer(item)) == .cancel(item.id))
    }
  }
  let item = TransferOffer(id: UUID(), kind: .text, name: "Text", size: 5, digest: Data())
  #expect(receiver.receive(.offer(item)) == .cancel(item.id))
  #expect(receiver.phase == .idle && receiver.offer == nil)
}

@Test func transferRejectsUnacceptedOrReorderedBytesAndInvalidAcknowledgements() throws {
  var receiver = Transfer()
  var sender = Transfer()
  let bytes = Data("Sample".utf8)
  let first = try wire(sender.start(kind: .text, name: "Text", data: bytes))
  let id = try #require(sender.offer?.id)
  #expect(receiver.receive(.chunk(id, 0, bytes)) == nil)
  #expect(receiver.phase == .idle)
  _ = receiver.receive(first)
  #expect(receiver.receive(.chunk(id, 0, bytes)) == .cancel(id))
  #expect(receiver.phase == .failed && receiver.received == nil)
  for (position, data) in [
    (1, bytes), (-1, bytes), (.max, bytes), (0, bytes + bytes), (0, Data()),
    (0, Data("tamper".utf8)),
  ] {
    receiver.reset()
    _ = receiver.receive(first)
    _ = receiver.accept()
    #expect(receiver.receive(.chunk(id, position, data)) == .cancel(id))
    #expect(receiver.phase == .failed && receiver.received == nil)
  }
  #expect(sender.receive(.accept(UUID())) == nil)
  #expect(sender.phase == .offering)
  #expect(sender.receive(.accept(id)) == .chunk(id, 0, bytes))
  #expect(sender.receive(.ack(id, 1)) == .cancel(id))
  #expect(sender.phase == .failed)
}

@Test func duplicateChunksAndCancellationReleasePartialBytes() throws {
  let bytes = Data(repeating: 4, count: 8193)
  for repeatFirst in [true, false] {
    var sender = Transfer()
    var receiver = Transfer()
    let first = try wire(sender.start(kind: .file, name: "Photo", data: bytes))
    _ = receiver.receive(first)
    let ack = try wire(receiver.accept())
    let partial = try wire(sender.receive(ack))
    _ = receiver.receive(partial)
    #expect(receiver.progress > 0 && receiver.progress < 1 && receiver.received == nil)
    let stop = try wire(repeatFirst ? receiver.receive(partial) : receiver.cancel())
    #expect(stop == .cancel(first.id))
    #expect(receiver.phase == (repeatFirst ? .failed : .cancelled))
    #expect(sender.receive(stop) == nil)
    #expect(sender.phase == .cancelled)
    #expect(receiver.received == nil && receiver.progress == 0)
    #expect(sender.receive(.ack(first.id, 8192)) == nil)
  }
}

@Test func simultaneousTransfersCannotAcceptEachOther() throws {
  var a = Transfer()
  var b = Transfer()
  let first = try wire(a.start(kind: .text, name: "A", data: Data("First".utf8)))
  let second = try wire(b.start(kind: .text, name: "B", data: Data("Second".utf8)))
  let rejectFirst = try wire(b.receive(first))
  let rejectSecond = try wire(a.receive(second))
  #expect(a.phase == .offering && b.phase == .offering)
  #expect(a.receive(rejectFirst) == nil)
  #expect(b.receive(rejectSecond) == nil)
  #expect(a.phase == .cancelled && b.phase == .cancelled)
}

@Test func transferRejectsInvalidTextAndImageEvenWithMatchingHash() {
  let bytes = Data([0xff, 0xff])
  for kind in [TransferKind.text, .image] {
    var transfer = Transfer()
    #expect(transfer.start(kind: kind, name: "Example", data: bytes) == nil)
    let item = TransferOffer(
      id: UUID(), kind: kind, name: "Example", size: bytes.count,
      digest: Data(SHA256.hash(data: bytes)))
    _ = transfer.receive(.offer(item))
    _ = transfer.accept()
    #expect(transfer.receive(.chunk(item.id, 0, bytes)) == .cancel(item.id))
    #expect(transfer.phase == .failed && transfer.received == nil)
  }
}

@Test func transferChecksTheMiddleOfThePayloadAndResetsBetweenOffers() throws {
  let first = Data(repeating: 1, count: 8192)
  let middle = Data(repeating: 2, count: 8192)
  let last = Data([3, 4, 5])
  let payload = first + middle + last
  var receiver = Transfer()
  for damaged in [true, false] {
    var sender = Transfer()
    let offer = try wire(sender.start(kind: .file, name: "Example", data: payload))
    let id = offer.id
    #expect(receiver.receive(offer) == nil)
    #expect(receiver.accept() == .accept(id))
    #expect(receiver.receive(.chunk(id, 0, first)) == .ack(id, 8192))
    let bytes = damaged ? first : middle
    #expect(receiver.receive(.chunk(id, 8192, bytes)) == .ack(id, 16384))
    #expect(receiver.received == nil)
    let response = receiver.receive(.chunk(id, 16384, last))
    if damaged {
      #expect(response == .cancel(id))
      #expect(receiver.phase == .failed && receiver.received == nil)
    } else {
      #expect(response == .ack(id, payload.count))
      #expect(receiver.received == payload)
    }
    receiver.reset()
  }
}
