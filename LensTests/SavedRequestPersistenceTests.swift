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
struct SavedRequestPersistenceTests {
  @Test
  func `Collections migration creates strict cascading nonunique schema`() async throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()

    let schema = try await database.read { db in
      let tables = try #sql(
        """
        SELECT name, strict
        FROM pragma_table_list
        WHERE name IN ('savedRequestCollections', 'savedRequests')
        """,
        as: (String, Int).self,
      )
      .fetchAll(db)
      let collectionParents = try #sql(
        "SELECT \"table\", on_delete FROM pragma_foreign_key_list('savedRequestCollections')",
        as: (String, String).self,
      )
      .fetchAll(db)
      let requestParents = try #sql(
        "SELECT \"table\", on_delete FROM pragma_foreign_key_list('savedRequests')",
        as: (String, String).self,
      )
      .fetchAll(db)
      let collectionIndexes = try #sql(
        "SELECT name, \"unique\" FROM pragma_index_list('savedRequestCollections')",
        as: (String, Int).self,
      )
      .fetchAll(db)
      let requestIndexes = try #sql(
        "SELECT name, \"unique\" FROM pragma_index_list('savedRequests')",
        as: (String, Int).self,
      )
      .fetchAll(db)
      return (tables, collectionParents, requestParents, collectionIndexes, requestIndexes)
    }

    expectNoDifference(Set(schema.0.map(\.0)), ["savedRequestCollections", "savedRequests"])
    #expect(schema.0.allSatisfy { $0.1 == 1 })
    expectNoDifference(schema.1.map { "\($0.0):\($0.1)" }, ["spaceRecords:CASCADE"])
    expectNoDifference(schema.2.map { "\($0.0):\($0.1)" }, ["savedRequestCollections:CASCADE"])
    #expect(schema.3.contains { $0 == ("index_savedRequestCollections_on_spaceId_sortOrder", 0) })
    #expect(schema.4.contains { $0 == ("index_savedRequests_on_collectionId_sortOrder", 0) })

    let orphan = SavedRequest(
      id: UUID(),
      collectionId: UUID(),
      name: "Orphan",
      method: "GET",
      urlString: "https://example.com",
      headersData: Data(),
      bodyData: nil,
      sortOrder: 0,
      createdAtTimeInterval: 0,
    )
    await #expect(throws: (any Error).self) {
      try await database.write { db in
        try SavedRequest.insert { orphan }.execute(db)
      }
    }
  }

  @Test
  func `deleting a Space removes saved requests before their collections`() async throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    let space = Space(name: "Disposable", sortOrder: 1)
    persistence.saveSpace(space)
    let collection = SavedRequestCollection(
      id: UUID(),
      spaceId: space.id,
      name: "Disposable collection",
      sortOrder: 0,
      createdAtTimeInterval: 0,
    )
    let request = SavedRequest(
      id: UUID(),
      collectionId: collection.id,
      name: "Disposable request",
      method: "DELETE",
      urlString: "https://example.com/resource",
      headersData: Data(),
      bodyData: Data([0x00, 0xFF]),
      sortOrder: 0,
      createdAtTimeInterval: 0,
    )
    try await database.write { db in
      try SavedRequestCollection.insert { collection }.execute(db)
      try SavedRequest.insert { request }.execute(db)
    }

    persistence.deleteSpace(space.id)

    let rows = try await database.read { db in
      try (
        SpaceRecord.find(space.id).fetchOne(db),
        SavedRequestCollection.find(collection.id).fetchOne(db),
        SavedRequest.find(request.id).fetchOne(db),
      )
    }
    #expect(rows.0 == nil)
    #expect(rows.1 == nil)
    #expect(rows.2 == nil)
  }

  @Test
  func `sync normalization is scoped and stable for Collections`() async throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    let secondSpace = Space(name: "Second", sortOrder: 1)
    persistence.saveSpace(secondSpace)
    let firstCollectionID = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000001"))
    let secondCollectionID = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000002"))
    let collections = [
      SavedRequestCollection(
        id: secondCollectionID,
        spaceId: Space.defaultID,
        name: "Second",
        sortOrder: 8,
        createdAtTimeInterval: 0,
      ),
      SavedRequestCollection(
        id: firstCollectionID,
        spaceId: Space.defaultID,
        name: "First",
        sortOrder: 8,
        createdAtTimeInterval: 0,
      ),
      SavedRequestCollection(
        id: UUID(),
        spaceId: secondSpace.id,
        name: "Other Space",
        sortOrder: 12,
        createdAtTimeInterval: 0,
      ),
    ]
    let firstRequestID = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000011"))
    let secondRequestID = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000012"))
    let invalidHeadersData = Data([0xFF, 0xFE, 0x00])
    let largeBodyData = Data(repeating: 0xA5, count: 2 * 1024 * 1024)
    let requests = [
      SavedRequest(
        id: secondRequestID,
        collectionId: firstCollectionID,
        name: "Second request",
        method: "POST",
        urlString: "https://example.com/2",
        headersData: invalidHeadersData,
        bodyData: largeBodyData,
        sortOrder: 5,
        createdAtTimeInterval: 0,
      ),
      SavedRequest(
        id: firstRequestID,
        collectionId: firstCollectionID,
        name: "First request",
        method: "GET",
        urlString: "https://example.com/1",
        headersData: Data(),
        bodyData: nil,
        sortOrder: 5,
        createdAtTimeInterval: 0,
      ),
    ]
    try await database.write { db in
      try SavedRequestCollection.insert { collections }.execute(db)
      try SavedRequest.insert { requests }.execute(db)
      try #sql("""
        CREATE TRIGGER "reject_saved_request_payload_rewrite"
        BEFORE UPDATE OF "headersData", "bodyData" ON "savedRequests"
        BEGIN
          SELECT RAISE(ABORT, 'Normalization must not rewrite request payloads');
        END
        """)
      .execute(db)
    }

    persistence.normalizeWorkspaceSortOrders()

    let normalized = try await database.read { db in
      try (
        SavedRequestCollection.order { ($0.spaceId, $0.sortOrder, $0.id) }.fetchAll(db),
        SavedRequest.order { ($0.collectionId, $0.sortOrder, $0.id) }.fetchAll(db),
      )
    }
    let defaultCollections = normalized.0.filter { $0.spaceId == Space.defaultID }
    expectNoDifference(defaultCollections.map(\.id), [firstCollectionID, secondCollectionID])
    expectNoDifference(defaultCollections.map(\.sortOrder), [0, 1])
    expectNoDifference(
      normalized.0.filter { $0.spaceId == secondSpace.id }.map(\.sortOrder),
      [0],
    )
    expectNoDifference(normalized.1.map(\.id), [firstRequestID, secondRequestID])
    expectNoDifference(normalized.1.map(\.sortOrder), [0, 1])
    #expect(normalized.1[0].headersData == Data())
    #expect(normalized.1[0].bodyData == nil)
    #expect(normalized.1[1].headersData == invalidHeadersData)
    #expect(normalized.1[1].bodyData == largeBodyData)
  }
}
