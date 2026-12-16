import Foundation
import LinkKit
import Testing

@Test func splitUsesTheEntireRemoteEdge() {
  #expect(Edge.upper.remote(0.25) == 0.5)
  #expect(Edge.lower.remote(0.75) == 0.5)
  #expect(!Edge.upper.accepts(0.5))
  #expect(Edge.lower.accepts(0.5))
  #expect(Edge.left.isLeft)
  #expect(!Edge.full.isLeft)
  for edge in Edge.allCases {
    for percent in 0...100 {
      let fraction = Double(percent) / 100
      if edge.accepts(fraction) {
        #expect(abs(edge.home(edge.remote(fraction)) - fraction) < 1e-10)
      }
      #expect(abs(edge.remote(edge.home(fraction)) - fraction) < 1e-10)
    }
    #expect(!edge.accepts(-0.01))
    #expect(!edge.accepts(1.01))
    #expect(!edge.accepts(.nan))
    #expect(edge.remote(-1) == 0)
    #expect(edge.remote(2) == 1)
  }
}

@Test func routeConflictsAreSymmetric() throws {
  for edge in Edge.allCases {
    let encoded = try JSONEncoder().encode(edge)
    #expect(try JSONDecoder().decode(Edge.self, from: encoded) == edge)
    for peer in Edge.allCases {
      #expect(edge.overlaps(peer) == peer.overlaps(edge))
    }
    #expect(edge.overlaps(edge))
    #expect(edge.overlaps(.left) == (edge == .left))
    #expect(edge.overlaps(.top) == (edge == .top))
    #expect(edge.overlaps(.bottom) == (edge == .bottom))
    #expect(edge.overlaps(.full) == [Edge.full, .upper, .lower].contains(edge))
  }
  #expect(!Edge.upper.overlaps(.lower))
}

@Test func oppositeEdgesUseTheWholeReturnBoundary() {
  #expect(Edge.upper.opposite == .left)
  #expect(Edge.lower.opposite == .left)
  #expect(Edge.top.opposite == .bottom)
  #expect(Edge.bottom.opposite == .top)
  for edge in [Edge.full, .left, .top, .bottom] {
    #expect(edge.opposite.opposite == edge)
    #expect(!edge.overlaps(edge.opposite))
  }
}
