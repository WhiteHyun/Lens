import CustomDump
import Foundation
import LensFoundation
import Testing
@testable import Lens

struct SpaceDotDragTests {
  private let spaces = [
    Space.makeDefault(),
    Space(name: "A", colorHex: "#9A2D3F", sortOrder: 1),
    Space(name: "B", colorHex: "#1A8580", sortOrder: 2),
    Space(name: "C", colorHex: "#1A8580", sortOrder: 3),
    Space(name: "Team", colorHex: "#1A8580", sortOrder: 0),
  ]

  private var movable: Set<UUID> {
    Set(spaces[1 ... 3].map(\.id))
  }

  private func drag(_ index: Int) throws -> SpaceDotDrag {
    try #require(SpaceDotDrag(spaces[index].id, among: spaces, movable: movable))
  }

  @Test
  func `a dot goes with the pointer, and the others make way for it`() throws {
    var drag = try drag(1)

    let stays = drag.move(to: 6)
    #expect(!stays)
    #expect(spaces.indices.map { drag.offset(at: $0) } == [0, 6, 0, 0, 0])
    #expect(!drag.hasMoved)

    let moves = drag.move(to: 26)
    #expect(moves)
    #expect(spaces.indices.map { drag.offset(at: $0) } == [0, 26, -14, -14, 0])
    expectNoDifference(drag.order, [0, 2, 3, 1, 4].map { spaces[$0].id })

    drag.settle()
    #expect(drag.offset(at: 1) == 28)
    #expect(drag.isSettling)
  }

  @Test
  func `a dot goes back to the front, but never before the Default Space or past the local ones`() throws {
    var drag = try drag(3)

    let toFront = drag.move(to: -500)
    #expect(toFront)
    #expect(spaces.indices.map { drag.offset(at: $0) } == [0, 14, 14, -28, 0])
    expectNoDifference(drag.order, [0, 3, 1, 2, 4].map { spaces[$0].id })

    let toEnd = drag.move(to: 500)
    #expect(toEnd)
    #expect(drag.offset(at: 3) == 0)
    #expect(!drag.hasMoved)
    expectNoDifference(drag.order, spaces.map(\.id))
  }

  @Test
  func `a dot with nowhere else to go stays put`() {
    #expect(SpaceDotDrag(spaces[0].id, among: spaces, movable: movable) == nil)
    #expect(SpaceDotDrag(spaces[4].id, among: spaces, movable: movable) == nil)
    #expect(SpaceDotDrag(spaces[1].id, among: spaces, movable: [spaces[1].id]) == nil)
    #expect(SpaceDotDrag(UUID(), among: spaces, movable: movable) == nil)
  }
}
