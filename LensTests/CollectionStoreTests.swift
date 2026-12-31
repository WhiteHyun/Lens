import CustomDump
import Foundation
import LensDatabase
import LensFoundation
import LensPersistence
import SQLiteData
import StructuredQueries
import Testing
@testable import Lens

@MainActor
struct CollectionStoreTests {
  private let space: UUID = Space.defaultID

  private nonisolated func id(_ n: Int) -> UUID {
    UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))!
  }

  private func makeDatabase() throws -> any DatabaseWriter {
    let database = try LensDatabase.makeTemporary()
    PersistenceManager(database: database).ensureDefaultSpace()
    try database.write { db in
      try CollectionStore.createCollection(id: id(100), name: "API", parentID: nil, inSpace: space, db: db)
      try CollectionStore.createCollection(id: id(101), name: "Health", parentID: nil, inSpace: space, db: db)
      try insertRequest(id(1), in: id(100), db: db)
      try insertRequest(id(2), in: id(100), db: db)
      try insertRequest(id(3), in: id(101), db: db)
    }
    return database
  }

  private nonisolated func insertRequest(_ id: UUID, in collectionID: UUID, db: Database) throws {
    let sortOrder = try CollectionStore.tree(forSpace: Space.defaultID, db: db).nextSortOrder(in: collectionID)
    try SavedRequest.insert {
      SavedRequest(
        id: id,
        collectionId: collectionID,
        name: "r",
        method: "GET",
        urlString: "https://example.com",
        headersData: Data("[]".utf8),
        bodyData: nil,
        sortOrder: sortOrder,
        createdAtTimeInterval: 0,
      )
    }
    .execute(db)
  }

  private struct Stored: Equatable {
    var collections: [SavedRequestCollection]
    var requests: [SavedRequest]
    var captures: [SavedRequestCaptureRecord]
    var requestAuths: [SavedRequestAuthRecord]
    var unchecked: [SavedRequestUncheckedRecord]
    var headers: [SavedRequestCollectionHeaderRecord]
    var collectionAuths: [SavedRequestCollectionAuthRecord]
    var refreshes: [SavedRequestCollectionRefreshRecord]
  }

  private func stored(_ database: any DatabaseWriter) throws -> Stored {
    try database.read { db in
      try Stored(
        collections: SavedRequestCollection.order(by: \.id).fetchAll(db),
        requests: SavedRequest.order(by: \.id).fetchAll(db),
        captures: SavedRequestCaptureRecord.order(by: \.id).fetchAll(db),
        requestAuths: SavedRequestAuthRecord.order(by: \.id).fetchAll(db),
        unchecked: SavedRequestUncheckedRecord.order(by: \.id).fetchAll(db),
        headers: SavedRequestCollectionHeaderRecord.order(by: \.id).fetchAll(db),
        collectionAuths: SavedRequestCollectionAuthRecord.order(by: \.id).fetchAll(db),
        refreshes: SavedRequestCollectionRefreshRecord.order(by: \.id).fetchAll(db),
      )
    }
  }

  private nonisolated func fillSettings(_ db: Database) throws {
    try SavedRequestCollectionHeaderRecord.insert {
      SavedRequestCollectionHeaderRecord(id: id(100), headersData: Data("h".utf8))
    }.execute(db)
    try SavedRequestCollectionAuthRecord.insert {
      SavedRequestCollectionAuthRecord(id: id(100), authData: Data("a".utf8))
    }.execute(db)
    try SavedRequestCaptureRecord.insert {
      SavedRequestCaptureRecord(id: id(2), capturesData: Data("c".utf8))
    }.execute(db)
    try SavedRequestAuthRecord.insert { SavedRequestAuthRecord(id: id(2), authData: Data("b".utf8)) }.execute(db)
    try SavedRequestUncheckedRecord.insert {
      SavedRequestUncheckedRecord(id: id(2), rowsData: Data("u".utf8))
    }.execute(db)
    try SavedRequestCollectionRefreshRecord.insert {
      SavedRequestCollectionRefreshRecord(id: id(101), requestId: id(2))
    }.execute(db)
  }

  private func tree(_ database: any DatabaseWriter) throws -> CollectionTree {
    try database.read { db in try CollectionStore.tree(forSpace: Space.defaultID, db: db) }
  }

  @Test
  func `a collection nests at the end of its parent and requests move into it`() throws {
    let database = try makeDatabase()

    try database.write { db in
      try CollectionStore.createCollection(id: id(102), name: "Orders", parentID: id(100), inSpace: space, db: db)
      try CollectionStore.move(.request(id(3)), toCollection: id(102), at: 0, inSpace: space, db: db)
      try CollectionStore.move(.request(id(2)), toCollection: id(100), at: 0, inSpace: space, db: db)
    }

    let tree = try tree(database)
    #expect(tree.items(in: nil) == [.collection(id(100)), .collection(id(101))])
    #expect(tree.items(in: id(100)) == [.request(id(2)), .request(id(1)), .collection(id(102))])
    #expect(tree.items(in: id(102)) == [.request(id(3))])
    #expect(tree.items(in: id(101)) == [])
  }

  @Test
  func `a collection moves between parents and both parents close up`() throws {
    let database = try makeDatabase()

    try database.write { db in
      try CollectionStore.move(.collection(id(101)), toCollection: id(100), at: 1, inSpace: space, db: db)
    }

    let tree = try tree(database)
    #expect(tree.items(in: nil) == [.collection(id(100))])
    #expect(tree.items(in: id(100)) == [.request(id(1)), .collection(id(101)), .request(id(2))])
    #expect(tree.collection(id(100))?.sortOrder == 0)
    #expect(tree.request(id(2))?.sortOrder == 2)
  }

  @Test
  func `a collection can't move into itself or a collection inside it`() throws {
    let database = try makeDatabase()
    try database.write { db in
      try CollectionStore.createCollection(id: id(102), name: "Inner", parentID: id(100), inSpace: space, db: db)
    }

    #expect(throws: CollectionsError.collectionCannotContainItself) {
      try database.write { db in
        try CollectionStore.move(.collection(id(100)), toCollection: id(102), at: 0, inSpace: space, db: db)
      }
    }
    #expect(try tree(database).items(in: nil) == [.collection(id(100)), .collection(id(101))])
  }

  @Test
  func `a request can't sit at the top level`() throws {
    let database = try makeDatabase()

    #expect(throws: CollectionsError.requestNeedsCollection) {
      try database.write { db in
        try CollectionStore.move(.request(id(1)), toCollection: nil, at: 0, inSpace: space, db: db)
      }
    }
  }

  @Test
  func `deleting a collection deletes what it holds, counts it, and closes the gap`() throws {
    let database = try makeDatabase()
    try database.write { db in
      try CollectionStore.createCollection(id: id(102), name: "Inner", parentID: id(100), inSpace: space, db: db)
      try CollectionStore.move(.request(id(3)), toCollection: id(102), at: 0, inSpace: space, db: db)
      try CollectionStore.move(.collection(id(101)), toCollection: nil, at: 0, inSpace: space, db: db)
    }

    let removed = try database.write { db in
      try CollectionStore.deleteCollection(id: id(100), inSpace: space, db: db)
    }

    #expect(removed == CollectionStore.Removed(requests: 3, collections: 1))
    let tree = try tree(database)
    #expect(tree.items(in: nil) == [.collection(id(101))])
    #expect(tree.collection(id(101))?.sortOrder == 0)
    let requestCount = try database.read { db in try SavedRequest.fetchCount(db) }
    #expect(requestCount == 0)
  }

  @Test
  func `a deleted collection comes back whole, where it was`() throws {
    let database = try makeDatabase()
    try database.write { db in
      try CollectionStore.createCollection(id: id(102), name: "Inner", parentID: id(100), inSpace: space, db: db)
      try CollectionStore.move(.request(id(3)), toCollection: id(102), at: 0, inSpace: space, db: db)
      try CollectionStore.move(.request(id(1)), toCollection: id(101), at: 0, inSpace: space, db: db)
      try fillSettings(db)
    }
    let before = try stored(database)

    let removed = try database.write { db in try CollectionStore.remove(.collection(id(100)), inSpace: space, db: db) }
    let after = try stored(database)
    #expect(after.collections.map(\.id) == [id(101)])
    #expect(after.refreshes.isEmpty)
    #expect(after.unchecked.isEmpty)

    try database.write { db in try CollectionStore.restore(removed, db: db) }
    try expectNoDifference(stored(database), before)
    try database.write { db in
      try SavedRequestCollection.find(id(100)).update { $0.name = "Renamed" }.execute(db)
      try CollectionStore.restore(removed, db: db)
    }
    #expect(try tree(database).collection(id(100))?.name == "Renamed")
  }

  @Test
  func `a deleted request comes back between its neighbors, and not without its collection`() throws {
    let database = try makeDatabase()
    let siblings = try tree(database).items(in: id(100))
    let request = CollectionTree.Item.request(id(2))
    try database.write { db in try fillSettings(db) }
    let before = try stored(database)

    let removed = try database.write { db in try CollectionStore.remove(request, inSpace: space, db: db) }
    #expect(try tree(database).items(in: id(100)) == siblings.filter { $0 != request })
    try database.write { db in try CollectionStore.restore(removed, db: db) }
    #expect(try tree(database).items(in: id(100)) == siblings)
    let restored = try stored(database)
    #expect(restored.captures == before.captures)
    #expect(restored.requestAuths == before.requestAuths)
    expectNoDifference(restored.unchecked, before.unchecked)
    #expect(restored.refreshes == before.refreshes)

    try database.write { db in
      _ = try CollectionStore.remove(request, inSpace: space, db: db)
      try SavedRequestCollectionRefreshRecord.insert {
        SavedRequestCollectionRefreshRecord(id: id(101), requestId: id(1))
      }.execute(db)
      try CollectionStore.restore(removed, db: db)
    }
    #expect(try stored(database).refreshes.map(\.requestId) == [id(1)])

    try database.write { db in
      _ = try CollectionStore.remove(request, inSpace: space, db: db)
      _ = try CollectionStore.remove(.collection(id(100)), inSpace: space, db: db)
    }
    #expect(throws: CollectionsError.collectionUnavailable) {
      try database.write { db in try CollectionStore.restore(removed, db: db) }
    }
  }

  @Test
  func `normalizing renumbers each parent from zero, collections and requests together`() throws {
    let database = try makeDatabase()
    try database.write { db in
      try CollectionStore.createCollection(id: id(102), name: "Inner", parentID: id(100), inSpace: space, db: db)
      try SavedRequestCollection.find(id(102)).update { $0.sortOrder = 7 }.execute(db)
      try SavedRequest.find(id(1)).update { $0.sortOrder = 5 }.execute(db)
      try SavedRequestCollection.find(id(101)).update { $0.sortOrder = 4 }.execute(db)
    }

    try database.write { db in try CollectionStore.normalizeSortOrders(inSpace: space, db: db) }

    let tree = try tree(database)
    #expect(tree.items(in: id(100)) == [.request(id(2)), .request(id(1)), .collection(id(102))])
    #expect(tree.request(id(1))?.sortOrder == 1)
    #expect(tree.collection(id(102))?.sortOrder == 2)
    #expect(tree.collection(id(101))?.sortOrder == 1)
  }

  @Test
  func `collections saved before nesting stay at the top level in their order`() async throws {
    let path = FileManager.default.temporaryDirectory
      .appendingPathComponent("Lens-Collections-\(UUID().uuidString).sqlite").path
    let database = try SQLiteData.defaultDatabase(path: path)
    let migrator = LensDatabase.makeMigrator(eraseDatabaseOnSchemaChange: false)
    try migrator.migrate(database, upTo: "Add Rule folders")
    try await database.write { db in
      for (n, order) in [(100, 1), (101, 0)] {
        try #sql(
          """
          INSERT INTO "savedRequestCollections" ("id", "spaceId", "name", "sortOrder", "createdAtTimeInterval")
          VALUES (\(id(n)), \(space), 'c', \(order), 0)
          """
        )
        .execute(db)
      }
    }

    try migrator.migrate(database)

    let tree = try tree(database)
    #expect(tree.items(in: nil) == [.collection(id(101)), .collection(id(100))])
    #expect(tree.collection(id(100))?.parentID == nil)
  }
}
