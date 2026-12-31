import Foundation
import LensDatabase
import LensFoundation
import SQLiteData
import Synchronization
import Testing
import WorkspaceStoreClient

struct CollectionHeaderWritesTests {
  private let database: any DatabaseWriter
  private let backoffice: UUID = .init()
  private let users: UUID = .init()

  init() throws {
    database = try LensDatabase.makeTemporary()
    try database.write { [backoffice, users] db in
      try CollectionStore.createCollection(id: backoffice, name: "Backoffice", parentID: nil, inSpace: Space.defaultID, db: db)
      try CollectionStore.createCollection(id: users, name: "Users", parentID: backoffice, inSpace: Space.defaultID, db: db)
    }
  }

  private func header(_ name: String, _ value: String) -> OrderedRequestHeader {
    OrderedRequestHeader(name: name, value: value)
  }

  private func set(_ headers: [OrderedRequestHeader], on collection: UUID) throws {
    _ = try database.write { db in
      try WorkspaceWrites.apply(
        .setCollectionHeaders(id: collection, headers: headers, spaceID: Space.defaultID),
        db: db,
      )
    }
  }

  private func headers(of collection: UUID) throws -> [OrderedRequestHeader] {
    try database.read { db in try CollectionHeaderStore.headers(forCollection: collection, db: db) }
  }

  private func rows() throws -> [SavedRequestCollectionHeaderRecord] {
    try database.read { db in try SavedRequestCollectionHeaderRecord.fetchAll(db) }
  }

  private func save(_ request: RepeatableRequest, in collection: UUID) throws -> UUID {
    let id = UUID()
    _ = try database.write { db in
      try WorkspaceWrites.apply(
        .saveRequest(SaveRequestWrite(
          request: request,
          name: request.name,
          destination: .existing(collection),
          spaceID: Space.defaultID,
          requestID: id,
          newCollectionID: UUID(),
          createdAt: 0,
          wasWritten: false,
        )),
        db: db,
      )
    }
    return id
  }

  @Test
  func `a collection keeps its headers in order, names trimmed and nameless rows dropped`() throws {
    try set([header(" Authorization ", "Bearer {{token}}"), header("", "orphan"), header("X-Tenant", "a")], on: users)

    #expect(try headers(of: users) == [header("Authorization", "Bearer {{token}}"), header("X-Tenant", "a")])
  }

  @Test
  func `an empty list removes the row, and an unchanged list isn't written again`() throws {
    try set([header("X-Tenant", "a")], on: users)
    let written = try rows()
    try set([header("X-Tenant", "a")], on: users)
    #expect(try rows() == written)

    try set([], on: users)
    #expect(try rows().isEmpty)
  }

  @Test
  func `a collection can't share a header that frames each request`() throws {
    #expect(throws: CollectionHeaderError.reservedName("content-length")) {
      try set([header("X-Tenant", "a"), header("content-length", "42")], on: users)
    }
    #expect(try rows().isEmpty)
  }

  @Test
  func `a collection of another Space is refused`() throws {
    #expect(throws: WorkspaceWriteError.unknownCollection(users)) {
      _ = try database.write { [users] db in
        try WorkspaceWrites.apply(.setCollectionHeaders(id: users, headers: [], spaceID: UUID()), db: db)
      }
    }
  }

  @Test
  func `deleting a collection deletes its headers`() throws {
    try set([header("X-Tenant", "a")], on: users)
    _ = try database.write { [backoffice] db in
      try WorkspaceWrites.apply(.deleteCollection(id: backoffice, spaceID: Space.defaultID), db: db)
    }
    #expect(try rows().isEmpty)
  }

  @Test
  func `a request inherits from every collection above it, the nearest winning a name`() throws {
    try set([header("Authorization", "Bearer outer"), header("X-Tenant", "a")], on: backoffice)
    try set([header("authorization", "Bearer {{token}}")], on: users)

    let inherited = try database.read { [users] db in
      try CollectionHeaderStore.inherited(inCollection: users, ofSpace: Space.defaultID, db: db)
    }
    #expect(inherited == [
      InheritedHeader(name: "X-Tenant", value: "a", collectionID: backoffice),
      InheritedHeader(name: "authorization", value: "Bearer {{token}}", collectionID: users),
    ])
    let outer = try database.read { [backoffice] db in
      try CollectionHeaderStore.inherited(inCollection: backoffice, ofSpace: Space.defaultID, db: db)
    }
    #expect(outer.map(\.value) == ["Bearer outer", "a"])
  }

  @Test
  func `saving a request writes only its own headers, and moving it changes what it inherits`() throws {
    try set([header("Authorization", "Bearer {{token}}")], on: users)
    let request = RepeatableRequest(
      id: UUID(),
      source: .new,
      name: "Activity",
      method: "GET",
      urlString: "https://backoffice.example.com/activities",
      headers: [header("Accept", "application/json")],
    )
    let id = try save(request, in: users)

    let stored = try database.read { db in
      try SavedRequest.find(id).fetchOne(db).map { try RepeatableRequest.saved($0, db: db) }
    }
    #expect(stored?.headers == [header("Accept", "application/json")])
    #expect(try database.read { db in try CollectionHeaderStore.inherited(bySavedRequest: id, db: db) }.count == 1)

    _ = try database.write { [backoffice] db in
      try WorkspaceWrites.apply(
        .moveCollectionItem(.request(id), toCollection: backoffice, index: nil, spaceID: Space.defaultID),
        db: db,
      )
    }
    #expect(try database.read { db in try CollectionHeaderStore.inherited(bySavedRequest: id, db: db) }.isEmpty)
  }

  @Test
  func `a saved request is sent with its collections' headers, variables filled after`() async throws {
    try set([header("Authorization", "Bearer {{token}}")], on: users)
    try await database.write { db in
      try RequestVariableStore.set(
        id: UUID(),
        name: "token",
        value: "abc123",
        isSecret: true,
        inSpace: Space.defaultID,
        environment: nil,
        at: 0,
        db: db,
      )
    }
    var request = RepeatableRequest(
      id: UUID(),
      source: .new,
      name: "Activity",
      method: "GET",
      urlString: "https://backoffice.example.com/activities",
      headers: [header("Accept", "application/json")],
    )
    let id = try save(request, in: users)
    request.source = .saved(id)
    let sent = Mutex<RepeatableRequest?>(nil)

    let outcome = await WorkspaceStoreClient.writing(to: database).sendWithVariables(
      request,
      transactionID: UUID(),
      inSpace: Space.defaultID,
      database: database,
      at: 0,
      newID: { UUID() },
      send: { request, _ in
        sent.withLock { $0 = request }
        return nil
      },
      response: { _ in nil },
    )

    #expect(outcome.failure == nil)
    #expect(sent.withLock(\.self)?.headers == [header("Authorization", "Bearer abc123"), header("Accept", "application/json")])
  }
}
