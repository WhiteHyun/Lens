import CustomDump
import Foundation
import LensFoundation
import SidebarUI
import Testing
@testable import CollectionsFeature

struct OutlineDragTests {
  @dynamicMemberLookup
  private final class Pointer {
    var drag: OutlineDrag

    init(_ drag: OutlineDrag) {
      self.drag = drag
    }

    subscript<Value>(dynamicMember keyPath: KeyPath<OutlineDrag, Value>) -> Value {
      drag[keyPath: keyPath]
    }

    func point(at y: CGFloat) -> Bool {
      drag.point(at: y)
    }
  }

  private typealias Target = OutlineDrag.Target
  private typealias Gap = OutlineDrag.Gap

  private func id(_ n: Int) -> UUID {
    UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))!
  }

  private var tree: CollectionTree {
    CollectionTree(
      collections: [
        .init(id: id(100), name: "API", sortOrder: 0),
        .init(id: id(101), parentID: id(100), name: "Orders", sortOrder: 1),
        .init(id: id(102), name: "Health", sortOrder: 1),
        .init(id: id(103), name: "Empty", sortOrder: 2),
      ],
      requests: [
        .init(id: id(1), collectionID: id(100), sortOrder: 0),
        .init(id: id(2), collectionID: id(101), sortOrder: 0),
        .init(id: id(5), collectionID: id(101), sortOrder: 1),
        .init(id: id(3), collectionID: id(100), sortOrder: 2),
        .init(id: id(4), collectionID: id(102), sortOrder: 0),
      ],
    )
  }

  private func rows(expanded: Set<Int>) -> [CollectionsOutline.Row] {
    CollectionsOutline(tree: tree, requests: [:], expandedCollections: Set(expanded.map(id))).rows
  }

  private func drag(_ item: CollectionTree.Item, expanded: Set<Int>) throws -> Pointer {
    try Pointer(#require(OutlineDrag(item, in: rows(expanded: expanded), tree: tree)))
  }

  private func place(
    of item: CollectionTree.Item,
    without held: CollectionTree.Item,
    expanded: Set<Int>,
  ) throws -> OutlineLayout.Place {
    var rows = rows(expanded: expanded)
    let start = try #require(rows.firstIndex { $0.item == held })
    let end = rows[(start + 1)...].firstIndex { $0.depth <= rows[start].depth } ?? rows.endIndex
    rows.removeSubrange(start ..< end)
    return try #require(OutlineLayout(OutlineDrag.closingGroups(rows)).places.first { $0.id == item })
  }

  private func point(
    _ part: CGFloat,
    in item: CollectionTree.Item,
    without held: CollectionTree.Item,
    expanded: Set<Int>,
  ) throws -> CGFloat {
    try place(of: item, without: held, expanded: expanded).top + part * SidebarMetrics.rowHeight
  }

  @Test
  func `a drag starts where the row is, and nothing changes until the pointer leaves it`() throws {
    let rows = rows(expanded: [100])
    let drag = try drag(.request(id(3)), expanded: [100])
    let place = try #require(OutlineLayout(rows).places.first { $0.id == .request(id(3)) })

    expectNoDifference(drag.layout, OutlineLayout(rows))
    #expect(drag.restingTop == place.top)
    #expect(drag.point(at: place.span.lowerBound) == false)
    #expect(drag.point(at: place.span.upperBound - 0.5) == false)
    expectNoDifference(drag.target, drag.home)
    expectNoDifference(drag.target, Target(move: .init(collectionID: id(100), index: 2), gap: Gap(index: 3, depth: 1)))
  }

  @Test
  func `a request's row is the place before it, and the gap opens under the pointer`() throws {
    let held = CollectionTree.Item.request(id(5))
    let drag = try drag(held, expanded: [100, 101])

    let y = try point(0.9, in: .request(id(1)), without: held, expanded: [100, 101])
    #expect(drag.point(at: y))
    expectNoDifference(drag.target, Target(move: .init(collectionID: id(100), index: 0), gap: Gap(index: 1, depth: 1)))
    let gap = try #require(drag.layout.places.first { $0.id == held })
    #expect(gap.span.contains(y))
    #expect(gap.row.depth == 1)
    #expect(drag.held.map(\.depth) == [1])
    #expect(drag.point(at: y - 10) == false)
  }

  @Test
  func `the lower half of a header is inside the collection`() throws {
    let held = CollectionTree.Item.request(id(1))
    let drag = try drag(held, expanded: [100, 102])

    #expect(try drag.point(at: point(0.6, in: .collection(id(102)), without: held, expanded: [100, 102])))
    expectNoDifference(drag.target, Target(move: .init(collectionID: id(102), index: 0), gap: Gap(index: 4, depth: 1)))
    #expect(drag.closedReceiver == nil)

    #expect(try drag.point(at: point(0.6, in: .collection(id(101)), without: held, expanded: [100, 102])))
    expectNoDifference(drag.target, Target(move: .init(collectionID: id(101), index: 2), gap: nil))
    #expect(drag.closedReceiver == id(101))
    #expect(drag.held.map(\.depth) == [2])
    #expect(!drag.layout.places.contains { $0.id == held })
    #expect(try drag.restingTop == point(0, in: .collection(id(101)), without: held, expanded: [100, 102]))
  }

  @Test
  func `the upper half of a header is the place before the collection`() throws {
    let held = CollectionTree.Item.collection(id(103))
    let drag = try drag(held, expanded: [])

    #expect(try drag.point(at: point(0.4, in: .collection(id(100)), without: held, expanded: [])))
    expectNoDifference(drag.target, Target(move: .init(collectionID: nil, index: 0), gap: Gap(index: 0, depth: 0)))
    #expect(try drag.point(at: point(0.4, in: .collection(id(102)), without: held, expanded: [])))
    expectNoDifference(drag.target, Target(move: .init(collectionID: nil, index: 1), gap: Gap(index: 1, depth: 0)))
  }

  @Test
  func `below an open collection's last row are the ends of the collections it is in, innermost first`() throws {
    let held = CollectionTree.Item.request(id(3))
    let drag = try drag(held, expanded: [100, 101])
    let end = try place(of: .request(id(5)), without: held, expanded: [100, 101]).span.upperBound

    #expect(drag.point(at: 0))
    #expect(drag.point(at: end + 1))
    expectNoDifference(drag.target, Target(move: .init(collectionID: id(101), index: 2), gap: Gap(index: 5, depth: 2)))
    #expect(drag.point(at: end + 9))
    expectNoDifference(drag.target, drag.home)
    #expect(drag.point(at: end + 20) == false)
    #expect(try drag.point(at: point(0.6, in: .collection(id(102)), without: held, expanded: [100, 101])))
    #expect(drag.closedReceiver == id(102))
  }

  @Test
  func `below the last row is the end of the top level, and for a request the end of the last collection`() throws {
    let collection = try drag(.collection(id(100)), expanded: [])
    #expect(collection.point(at: 1000))
    expectNoDifference(collection.target, Target(move: .init(collectionID: nil, index: 2), gap: Gap(index: 2, depth: 0)))

    let request = try drag(.request(id(1)), expanded: [100])
    #expect(request.point(at: 1000))
    expectNoDifference(request.target, Target(move: .init(collectionID: id(103), index: 0), gap: nil))
    let open = try drag(.request(id(1)), expanded: [100, 103])
    #expect(open.point(at: 1000))
    expectNoDifference(open.target, Target(move: .init(collectionID: id(103), index: 0), gap: Gap(index: 5, depth: 1)))
  }

  @Test
  func `an open collection goes with its rows, and its card with it`() throws {
    let held = CollectionTree.Item.collection(id(101))
    let drag = try drag(held, expanded: [100, 101, 102])
    #expect(drag.held.map(\.item) == [held, .request(id(2)), .request(id(5))])
    #expect(drag.layout.cards.map(\.id) == [.collection(id(100)), .collection(id(102))])
    #expect(drag.joinsCard)
    #expect(!drag.holdsCard)

    #expect(try drag.point(at: point(0.4, in: .collection(id(102)), without: held, expanded: [100, 101, 102])))
    expectNoDifference(drag.target, Target(move: .init(collectionID: nil, index: 1), gap: Gap(index: 3, depth: 0)))
    #expect(drag.held.map(\.depth) == [0, 1, 1])
    #expect(drag.layout.cards.map(\.id) == [.collection(id(100)), held, .collection(id(102))])
    #expect(!drag.joinsCard)
    #expect(drag.holdsCard)

    let before = try #require(drag.layout.cards.last)
    #expect(try drag.point(at: point(0.6, in: .collection(id(102)), without: held, expanded: [100, 101, 102])))
    expectNoDifference(drag.target, Target(move: .init(collectionID: id(102), index: 0), gap: Gap(index: 4, depth: 1)))
    #expect(drag.held.map(\.depth) == [1, 2, 2])
    let after = try #require(drag.layout.cards.last)
    #expect(after.id == .collection(id(102)))
    #expect(after.height - before.height == 3 * SidebarMetrics.rowPitch)
    #expect(drag.joinsCard)
    #expect(!drag.holdsCard)
  }

  @Test
  func `over a closed collection an open one keeps its card, and a row has none`() throws {
    let expanded: Set = [100]
    let open = try drag(.collection(id(100)), expanded: expanded)
    #expect(open.point(at: 1000))
    #expect(try open.point(at: point(0.6, in: .collection(id(102)), without: .collection(id(100)), expanded: expanded)))
    #expect(open.closedReceiver == id(102))
    #expect(!open.joinsCard)
    #expect(open.holdsCard)

    let request = try drag(.request(id(1)), expanded: expanded)
    #expect(request.joinsCard)
    #expect(try request.point(at: point(0.6, in: .collection(id(102)), without: .request(id(1)), expanded: expanded)))
    #expect(request.closedReceiver == id(102))
    #expect(!request.joinsCard)
    #expect(!request.holdsCard)
  }

  @Test
  func `the card a row leaves ends at the row above it`() throws {
    let held = CollectionTree.Item.request(id(4))
    let drag = try drag(held, expanded: [100, 102])
    let empty = SidebarMetrics.rowHeight + 2 * SidebarMetrics.cardInset
    #expect(drag.layout.cards.last?.height == empty + SidebarMetrics.rowPitch)

    #expect(try drag.point(at: point(0.5, in: .request(id(1)), without: held, expanded: [100, 102])))
    #expect(drag.layout.cards.last?.height == empty)
  }

  @Test
  func `a collection that opens under the drag offers its first place`() throws {
    let held = CollectionTree.Item.request(id(1))
    let drag = try drag(held, expanded: [100])
    let y = try point(0.6, in: .collection(id(102)), without: held, expanded: [100])
    #expect(drag.point(at: y))
    #expect(drag.closedReceiver == id(102))

    let opened = try #require(drag.drag.over(rows(expanded: [100, 102]), tree: tree, pointer: y))
    expectNoDifference(opened.target, Target(move: .init(collectionID: id(102), index: 0), gap: Gap(index: 4, depth: 1)))
    #expect(opened.home == drag.home)
    #expect(drag.drag.over(rows(expanded: []), tree: tree, pointer: y) == nil)
  }

  @Test(arguments: [1, 9])
  func `a collection that opens under the drag takes it, wherever the pointer rests on its lower half`(
    past: CGFloat
  ) throws {
    let held = CollectionTree.Item.request(id(1))
    let drag = try drag(held, expanded: [100])
    let middle = try point(0.5, in: .collection(id(102)), without: held, expanded: [100])
    #expect(drag.point(at: middle + past))
    #expect(drag.closedReceiver == id(102))

    let opened = try #require(drag.drag.over(rows(expanded: [100, 102]), tree: tree, pointer: middle + past))
    #expect(opened.target.move == .init(collectionID: id(102), index: 0))
  }

  @Test
  func `returning home is where the drag began, wherever the pointer is`() throws {
    let rows = rows(expanded: [100])
    let drag = try drag(.collection(id(101)), expanded: [100])
    #expect(drag.point(at: 1000))
    drag.drag.returnHome()
    expectNoDifference(drag.target, drag.home)
    expectNoDifference(drag.layout, OutlineLayout(rows))
  }

  @Test
  func `every target is a move the outline allows, and a pointer going down visits them in order`() throws {
    let expanded: Set = [100, 101, 102, 103]
    let outline = CollectionsOutline(tree: tree, requests: [:], expandedCollections: Set(expanded.map(id)))
    for row in outline.rows {
      var drag = try #require(OutlineDrag(row.item, in: outline.rows, tree: tree))
      _ = drag.point(at: -1000)
      var gaps = [Int]()
      for y in stride(from: CGFloat(-20), to: 500, by: 1) {
        _ = drag.point(at: y)
        let move = drag.target.move
        #expect(outline.move(row.item, into: move.collectionID, at: move.index) == move)
        if let gap = drag.target.gap, drag.target != drag.home {
          gaps.append(gap.index)
          let top = drag.restingTop
          #expect(y > top - 2 * SidebarMetrics.rowPitch)
        }
      }
      #expect(gaps == gaps.sorted())
    }
  }
}
