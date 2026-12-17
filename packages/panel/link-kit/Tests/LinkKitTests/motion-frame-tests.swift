import Foundation
import Testing

@testable import LinkKit

@Suite struct MotionFrameTests {
  private func scroll(_ pixels: Int) -> Message {
    .scroll(ScrollPacket(x: 0, y: pixels, phase: 2))
  }

  @Test func identicalFramesKeepEveryMoveAndUseOriginalScrollDelta() throws {
    var reader = FrameBuffer()
    let motion = Message.move(3, -2)
    let move = try FrameBuffer.encode(motion)
    let same = try FrameBuffer.encode(scroll(5))
    let next = try FrameBuffer.encode(scroll(6))
    let bytes = same + same + same + move + move + same + same + next
    let saved = try reader.receive(bytes, coalescingScroll: true)
    #expect(saved == [scroll(15), motion, motion, scroll(16)])
    let plain = try reader.receive(bytes)
    #expect(
      plain == [scroll(5), scroll(5), scroll(5), motion, motion, scroll(5), scroll(5), scroll(6)])
  }

  @Test func repeatedFragmentKeepsBoundariesAndScrollLimit() throws {
    var reader = FrameBuffer()
    let packet = try FrameBuffer.encode(scroll(-2048))
    let stop = try FrameBuffer.encode(.ping)
    let first = try reader.receive(packet + packet.prefix(3), coalescingScroll: true)
    #expect(first == [scroll(-2048)])
    let remaining = (packet + packet + packet + stop + packet).dropFirst(3)
    let second = try reader.receive(remaining, coalescingScroll: true)
    #expect(second == [scroll(-4096), scroll(-2048), .ping, scroll(-2048)])
  }

  @Test func invalidBytesAfterARepeatedMovementStillFail() throws {
    var reader = FrameBuffer()
    let move = try FrameBuffer.encode(.move(2, -1))
    var damaged = move
    damaged[damaged.endIndex - 2] = 33
    #expect(throws: DecodingError.self) {
      _ = try reader.receive(move + move + damaged, coalescingScroll: true)
    }
  }
}
