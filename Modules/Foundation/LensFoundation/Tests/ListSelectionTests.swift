import CoreGraphics
import Testing
@testable import LensFoundation

struct SelectionDirectionTests {
  private let rows = ["a", "b", "c"]

  @Test
  func `the arrows go from row to row and stop at the ends`() {
    #expect(SelectionDirection.down.next(after: "a", in: rows) == "b")
    #expect(SelectionDirection.down.next(after: "c", in: rows) == "c")
    #expect(SelectionDirection.up.next(after: "c", in: rows) == "b")
    #expect(SelectionDirection.up.next(after: "a", in: rows) == "a")
  }

  @Test(arguments: [nil, "gone"])
  func `with no row selected they come in from their end`(current: String?) {
    #expect(SelectionDirection.down.next(after: current, in: rows) == "a")
    #expect(SelectionDirection.up.next(after: current, in: rows) == "c")
  }

  @Test
  func `an empty list has no next row`() {
    #expect(SelectionDirection.down.next(after: "a", in: []) == nil)
    #expect(SelectionDirection.up.next(after: nil, in: [String]()) == nil)
  }
}

struct RestingPointerTests {
  @Test
  func `rows that appear or move under a pointer at rest are nobody's choice`() {
    var pointer = RestingPointer()
    let shown = pointer.move(to: CGPoint(x: 100, y: 100))
    let trembled = pointer.move(to: CGPoint(x: 101, y: 100))
    let moved = pointer.move(to: CGPoint(x: 100, y: 104))
    #expect([shown, trembled, moved] == [false, false, true])

    pointer.rest()
    let scrolled = pointer.move(to: CGPoint(x: 100, y: 104))
    let movedAgain = pointer.move(to: CGPoint(x: 100, y: 110))
    #expect([scrolled, movedAgain] == [false, true])
  }
}
