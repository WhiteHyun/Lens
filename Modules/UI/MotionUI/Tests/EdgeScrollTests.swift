import Foundation
import MotionUI
import Testing

struct EdgeScrollTests {
  private func steps(
    _ moves: [(pointer: CGFloat, time: TimeInterval)],
    length: CGFloat = 400,
    zone: CGFloat = 60,
  ) -> [CGFloat] {
    var scroll = EdgeScroll(zone: zone)
    return moves.map { scroll.step(pointer: $0.pointer, length: length, at: $0.time) }
  }

  @Test
  func `the list scrolls after a moment at its edge, faster toward it`() {
    #expect(steps([(200, 0), (350, 1), (350, 1.2), (350, 1.25), (352, 1.27), (390, 1.29)]) == [0, 0, 0, 1, 4.5, 8])
    #expect(steps([(350, 0), (350, 0.3), (330, 0.4), (350, 0.5), (350, 0.8)]) == [0, 1, 0, 0, 1])
  }

  @Test
  func `going back stops it until the pointer turns to the edge again`() {
    #expect(steps([(20, 0), (20, 0.3), (35, 0.4), (41, 0.5), (30, 0.6), (16, 0.7)]) == [0, -1, -1, 0, 0, -8])
  }

  @Test
  func `a short list doesn't scroll by itself`() {
    #expect(steps([(5, 0), (5, 1)], length: 240) == [0, 0])
  }

  @Test
  func `a narrower zone starts nearer the end, and goes on past it`() {
    #expect(steps([(370, 0), (370, 1)], zone: 24) == [0, 0])
    #expect(steps([(380, 0), (380, 0.25), (420, 0.3)], zone: 24) == [0, 1, 8])
    #expect(steps([(10, 0), (10, 0.25), (-300, 0.3)], length: 100, zone: 24) == [0, -1, -8])
  }
}
