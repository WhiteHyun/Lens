import CoreGraphics
import MotionUI
import Testing

struct LineDragTests {
  private let widths: [CGFloat] = [100, 40, 200, 60]

  private func places(from start: Int, to distances: [CGFloat], among places: ClosedRange<Int> = 0 ... 3) throws -> [Int] {
    var drag = try #require(LineDrag(start, of: widths, among: places))
    return distances.map { distance in
      _ = drag.move(to: distance)
      return drag.target
    }
  }

  @Test
  func `the others make way as it passes the middle of each`() throws {
    #expect(try places(from: 0, to: [19, 20, 139, 140, 269, 270]) == [0, 1, 1, 2, 2, 3])
    #expect(try places(from: 3, to: [-100, -101, -220, -221, -290, -291]) == [3, 2, 2, 1, 1, 0])
  }

  @Test
  func `a move says when it comes to another place, once`() throws {
    var drag = try #require(LineDrag(1, of: widths, among: 0 ... 3))
    let moves = [60, 99, 100, 180, 99, 0].map { drag.move(to: $0) }
    #expect(moves == [false, false, true, false, true, false])
  }

  @Test
  func `those it passed stand aside by its own width`() throws {
    var drag = try #require(LineDrag(0, of: widths, among: 0 ... 3))
    _ = drag.move(to: 150)
    #expect(widths.indices.map(drag.offset(at:)) == [150, -100, -100, 0])
    #expect(drag.order(of: ["a", "b", "c", "d"]) == ["b", "c", "a", "d"])

    var back = try #require(LineDrag(3, of: widths, among: 0 ... 3))
    _ = back.move(to: -230)
    #expect(widths.indices.map(back.offset(at:)) == [0, 60, 60, -230])
    #expect(back.order(of: ["a", "b", "c", "d"]) == ["a", "d", "b", "c"])
  }

  @Test
  func `let go, everything stands where the new order has it`() throws {
    for start in widths.indices {
      for distance in stride(from: CGFloat(-400), through: 400, by: 10) {
        var drag = try #require(LineDrag(start, of: widths, among: 0 ... 3))
        _ = drag.move(to: distance)
        drag.settle()

        let stands = widths.indices.map { widths[..<$0].reduce(0, +) + drag.offset(at: $0) }
        let order = drag.order(of: Array(widths.indices))
        var end: CGFloat = 0
        for index in order {
          #expect(stands[index] == end)
          end += widths[index]
        }
      }
    }
  }

  @Test
  func `it goes no farther than its places`() throws {
    var drag = try #require(LineDrag(2, of: widths, among: 1 ... 3))
    _ = drag.move(to: -500)
    #expect(drag.offset == -40)
    #expect(drag.target == 1)
    _ = drag.move(to: 500)
    #expect(drag.offset == 60)
    #expect(drag.target == 3)
  }

  @Test
  func `back home is where it was picked up`() throws {
    var drag = try #require(LineDrag(2, of: widths, among: 0 ... 3))
    _ = drag.move(to: -500)
    drag.returnHome()
    #expect(widths.indices.map(drag.offset(at:)) == [0, 0, 0, 0])
    #expect(drag.target == drag.start)
  }

  @Test
  func `one with nowhere else to go isn't dragged`() {
    #expect(LineDrag(0, of: [100], among: 0 ... 0) == nil)
    #expect(LineDrag(0, of: widths, among: 1 ... 3) == nil)
    #expect(LineDrag(1, of: widths, among: 0 ... 4) == nil)
  }
}
