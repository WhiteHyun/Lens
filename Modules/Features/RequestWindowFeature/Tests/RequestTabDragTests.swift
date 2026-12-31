import ComposableArchitecture
import CoreGraphics
import Foundation
import Testing
@testable import RequestWindowFeature

struct RequestTabDragTests {
  private let places: [RequestTabLayout.Place] = Self.places([1: 100, 2: 40, 3: 180, 4: 60])
  private let wide = RequestTabDrag.Sight(scrolled: -4, width: 600)

  private static func places(_ widths: KeyValuePairs<Int, CGFloat>) -> [RequestTabLayout.Place] {
    var x: CGFloat = 0
    return widths.map { id, width in
      defer { x += width + RequestTabLayout.markWidth }
      return RequestTabLayout.Place(id: UUID(id), x: x, titleWidth: width, isCut: false)
    }
  }

  private func drag(_ id: Int) throws -> RequestTabDrag {
    try #require(RequestTabDrag(UUID(id), among: places, grab: 10))
  }

  @Test
  func `a tab goes with the pointer, held where it was taken`() throws {
    var drag = try drag(2)
    let stays = drag.move(to: 130, in: wide)
    #expect(!stays)
    #expect(drag.x == 116)
    #expect(drag.newPlace == nil)
    expectNoDifference(drag.offsets, [:])

    _ = drag.move(to: 150, in: wide)
    #expect(drag.x == 136)
    expectNoDifference(drag.offsets, [:])
  }

  @Test
  func `the others part by its width as it passes the middle of each`() throws {
    var narrow = try drag(2)
    let reaches = narrow.move(to: 227, in: wide)
    #expect(!reaches)
    let passes = narrow.move(to: 228, in: wide)
    #expect(passes)
    #expect(narrow.newPlace == 2)
    expectNoDifference(narrow.offsets, [UUID(3): -56])

    var broad = try drag(3)
    let stays = broad.move(to: 158, in: wide)
    #expect(!stays)
    let back = broad.move(to: 157, in: wide)
    #expect(back)
    #expect(broad.newPlace == 1)
    expectNoDifference(broad.offsets, [UUID(2): 196])
    let front = broad.move(to: -200, in: wide)
    #expect(front)
    #expect(broad.x == 0)
    #expect(broad.newPlace == 0)
    expectNoDifference(broad.offsets, [UUID(1): 196, UUID(2): 196])
  }

  @Test
  func `let go, it stands between those it parted`() throws {
    var drag = try drag(1)
    _ = drag.move(to: 214, in: wide)
    #expect(drag.newPlace == 2)
    drag.settle()
    #expect(drag.x == 252)

    drag.returnHome()
    #expect(drag.x == 0)
    #expect(drag.newPlace == nil)
    expectNoDifference(drag.offsets, [:])
  }

  @Test
  func `it stays in sight, and takes another place as the strip goes on under it`() throws {
    var sight = RequestTabDrag.Sight(scrolled: -4, width: 200)
    var drag = try drag(1)
    _ = drag.move(to: 900, in: sight)
    #expect(drag.x == 76)
    #expect(drag.newPlace == 1)

    sight.scrolled = 140
    let passes = drag.move(to: 900, in: sight)
    #expect(passes)
    #expect(drag.x == 220)
    #expect(drag.newPlace == 2)

    sight.scrolled = 248
    _ = drag.move(to: 900, in: sight)
    #expect(drag.x == 328)
    #expect(drag.newPlace == 3)
  }

  @Test
  func `a strip narrower than the tab shows where it starts`() throws {
    var drag = try drag(3)
    let sight = RequestTabDrag.Sight(scrolled: 100, width: 90)
    _ = drag.move(to: 500, in: sight)
    #expect(drag.x == 104)
  }

  @Test
  func `tabs that come and go under it leave it with the pointer`() throws {
    var held = try drag(4)
    _ = held.move(to: 200, in: wide)
    #expect(held.x == 186)
    #expect(held.newPlace == 2)

    var fewer = try #require(held.over(Self.places([2: 40, 3: 180, 4: 60])))
    _ = fewer.move(to: 200, in: wide)
    #expect(fewer.x == 186)
    #expect(fewer.newPlace == nil)
    expectNoDifference(fewer.offsets, [:])

    var more = try #require(held.over(Self.places([1: 20, 2: 40, 3: 180, 4: 60, 5: 30])))
    _ = more.move(to: 200, in: wide)
    #expect(more.x == 186)
    #expect(more.newPlace == 2)
    expectNoDifference(more.offsets, [UUID(3): 76])
  }

  @Test
  func `a tab that is gone or alone isn't dragged`() throws {
    let held = try drag(4)
    #expect(held.over(Self.places([1: 100, 2: 40])) == nil)
    #expect(held.over(Self.places([4: 60])) == nil)
    #expect(RequestTabDrag(UUID(9), among: places, grab: 0) == nil)
  }
}
