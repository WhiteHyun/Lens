import CustomDump
import Foundation
import LensFoundation
import Testing
@testable import Lens

struct CollectionTreeTests {
  private func id(_ n: Int) -> UUID {
    UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))!
  }

  @Test
  func `nested collections and requests share one order under each parent`() {
    let tree = CollectionTree(
      collections: [
        .init(id: id(100), name: "API", sortOrder: 1),
        .init(id: id(101), parentID: id(100), name: "Orders", sortOrder: 1),
        .init(id: id(102), name: "Health", sortOrder: 0),
      ],
      requests: [
        .init(id: id(1), collectionID: id(100), sortOrder: 0),
        .init(id: id(2), collectionID: id(100), sortOrder: 2),
        .init(id: id(3), collectionID: id(101), sortOrder: 0),
      ],
    )

    #expect(tree.items(in: nil) == [.collection(id(102)), .collection(id(100))])
    #expect(tree.items(in: id(100)) == [.request(id(1)), .collection(id(101)), .request(id(2))])
    #expect(tree.requestIDs(in: id(100)) == [id(1), id(3), id(2)])
    #expect(tree.collectionIDs(in: id(100)) == [id(101)])
  }

  @Test
  func `a collection whose parent is missing or in a cycle reads at the top level`() {
    let tree = CollectionTree(
      collections: [
        .init(id: id(100), parentID: id(999), name: "Orphan", sortOrder: 0),
        .init(id: id(201), parentID: id(200), name: "B", sortOrder: 1),
        .init(id: id(200), parentID: id(201), name: "A", sortOrder: 2),
      ],
      requests: [],
    )

    #expect(tree.items(in: nil) == [.collection(id(100)), .collection(id(200))])
    #expect(tree.items(in: id(200)) == [.collection(id(201))])
    #expect(tree.collection(id(201), isInside: id(200)))
    #expect(!tree.collection(id(200), isInside: id(201)))
  }

  @Test
  func `a collection's path has its names from the top level down, and follows a rename and a move`() {
    var collections: [CollectionTree.Collection] = [
      .init(id: id(100), name: "Backoffice", sortOrder: 0),
      .init(id: id(101), parentID: id(100), name: "Users", sortOrder: 0),
      .init(id: id(102), parentID: id(101), name: "Admins", sortOrder: 0),
    ]
    let deep = CollectionTree(collections: collections, requests: []).namedPath(to: id(102))
    expectNoDifference(deep, CollectionPath(collectionID: id(102), names: ["Backoffice", "Users", "Admins"]))
    #expect(deep?.title == "Backoffice › Users › Admins")

    collections[1].name = "People"
    collections[1].parentID = nil
    let moved = CollectionTree(collections: collections, requests: [])
    #expect(moved.namedPath(to: id(102))?.title == "People › Admins")
    #expect(moved.namedPath(to: id(100))?.title == "Backoffice")
    #expect(moved.namedPath(to: id(999)) == nil)
  }
}
