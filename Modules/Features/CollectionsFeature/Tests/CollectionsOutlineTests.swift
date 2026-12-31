import Foundation
import LensDatabase
import LensFoundation
import Testing
@testable import CollectionsFeature

struct CollectionsOutlineTests {
  private func id(_ n: Int) -> UUID {
    UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))!
  }

  private var tree: CollectionTree {
    CollectionTree(
      collections: [
        .init(id: id(100), name: "API", sortOrder: 0),
        .init(id: id(101), parentID: id(100), name: "Orders", sortOrder: 1),
        .init(id: id(102), name: "Health", sortOrder: 1),
      ],
      requests: [
        .init(id: id(1), collectionID: id(100), sortOrder: 0),
        .init(id: id(2), collectionID: id(101), sortOrder: 0),
        .init(id: id(3), collectionID: id(100), sortOrder: 2),
        .init(id: id(4), collectionID: id(102), sortOrder: 0),
      ],
    )
  }

  private var requests: [UUID: [String]] {
    [
      id(1): ["List users", "GET", "https://api.test/users"],
      id(2): ["Create order", "POST", "https://api.test/orders"],
      id(3): ["Login", "POST", "https://api.test/login"],
      id(4): ["Ping", "GET", "https://health.test/ping"],
    ]
  }

  private func outline(search: String = "", expanded: Set<UUID> = []) -> CollectionsOutline {
    CollectionsOutline(tree: tree, requests: requests, searchText: search, expandedCollections: expanded)
  }

  @Test
  func `open collections show what they hold, indented, with nested request counts`() {
    let rows = outline(expanded: [id(100)]).rows

    #expect(rows.map(\.item) == [
      .collection(id(100)),
      .request(id(1)),
      .collection(id(101)),
      .request(id(3)),
      .collection(id(102)),
    ])
    #expect(rows.map(\.depth) == [0, 1, 1, 1, 0])
    #expect(rows[0].requestCount == 3)
    #expect(rows[2].isExpanded == false)
  }

  @Test
  func `only the last visible descendant closes an expanded top-level group`() {
    let open = outline(expanded: [id(100), id(101), id(102)]).rows
    #expect(open.filter(\.endsGroup).map(\.item) == [.request(id(3)), .request(id(4))])

    let filtered = outline(search: "order").rows
    #expect(filtered.filter(\.endsGroup).map(\.item) == [.request(id(2))])
    #expect(outline().rows.allSatisfy { !$0.endsGroup })
  }

  @Test
  func `an empty expanded collection closes its own group`() {
    let empty = CollectionsOutline(
      tree: CollectionTree(collections: [.init(id: id(1), name: "Empty", sortOrder: 0)], requests: []),
      requests: [:],
      expandedCollections: [id(1)],
    )
    #expect(empty.rows.map(\.endsGroup) == [true])
  }

  @Test
  func `search shows matching requests under their opened collections`() {
    let rows = outline(search: "order").rows

    #expect(rows.map(\.item) == [.collection(id(100)), .collection(id(101)), .request(id(2))])
    let collectionRows = rows.filter {
      if case .collection = $0.item {
        true
      } else {
        false
      }
    }
    let allOpen = collectionRows.allSatisfy(\.isExpanded)
    #expect(allOpen)
  }

  @Test
  func `a collection whose name matches shows everything inside it`() {
    let rows = outline(search: "api").rows

    #expect(rows.map(\.item) == [
      .collection(id(100)),
      .request(id(1)),
      .collection(id(101)),
      .request(id(2)),
      .request(id(3)),
    ])
  }

  @Test
  func `a request found by its address alone says which part of it was found`() {
    let rows = outline(search: "/ord").rows
    #expect(rows.map(\.item) == [.collection(id(100)), .collection(id(101)), .request(id(2))])
    #expect(rows.map(\.matchedAddress) == [nil, nil, "/orders"])

    #expect(outline(search: "health.test").rows.last?.matchedAddress == "health.test")
    #expect(outline(search: "login").rows.map(\.matchedAddress) == [nil, nil])
    #expect(outline(search: "health").rows.map(\.matchedAddress) == [nil, nil])
    #expect(outline(expanded: [id(100), id(101), id(102)]).rows.allSatisfy { $0.matchedAddress == nil })
  }

  @Test(arguments: [
    ("https://api.test/orders/refund?page=2", "REFUND", "/orders/refund"),
    ("https://api.test/orders/refund?page=2", "page", "/orders/refund?page=2"),
    ("https://api.test/orders", "api", "api.test"),
    ("https://api.test/api/orders", "api", "/api/orders"),
    ("https://api.test/orders", "test/ord", "api.test/orders"),
    ("https://api.test/orders", "https", "https://api.test/orders"),
    ("{{baseUrl}}/orders", "base", "{{baseUrl}}"),
    ("{{baseUrl}}/orders", "order", "/orders"),
    ("https://api.test?next=https://other.test/a", "other", "?next=https://other.test/a"),
    ("api.test/login?next=https://other.test", "login", "/login"),
  ])
  func `the part of an address that has the search is shown`(address: String, search: String, part: String) {
    #expect(CollectionsOutline.part(of: address, matching: search) == part)
  }

  @Test
  func `a long name leaves the address half of the row, and a short one all it doesn't use`() {
    func widths(name: CGFloat, address: CGFloat, in width: CGFloat) -> [CGFloat] {
      let widths = MatchedNameLine.widths(name: name, address: address, in: width)
      return [widths.name, widths.address]
    }
    #expect(widths(name: 40, address: 60, in: 128) == [40, 60])
    #expect(widths(name: 200, address: 300, in: 128) == [60, 60])
    #expect(widths(name: 30, address: 300, in: 128) == [30, 90])
    #expect(widths(name: 200, address: 40, in: 128) == [80, 40])
    #expect(widths(name: 200, address: 300, in: 0) == [0, 0])
  }

  @Test
  func `a request at the top level or a collection inside itself is no move`() {
    let outline = outline(expanded: [id(100)])

    #expect(outline.move(.collection(id(100)), into: id(101)) == nil)
    #expect(outline.move(.request(id(1)), into: nil) == nil)
  }

  @Test
  func `top-level collections reorder by Move Up and Down`() {
    let outline = outline()

    #expect(outline.moveUp(.collection(id(102))) == .init(collectionID: nil, index: 0))
    #expect(outline.moveUp(.collection(id(100))) == nil)
    #expect(outline.moveDown(.collection(id(100))) == .init(collectionID: nil, index: 1))
    #expect(outline.moveDown(.request(id(3))) == nil)
  }
}
