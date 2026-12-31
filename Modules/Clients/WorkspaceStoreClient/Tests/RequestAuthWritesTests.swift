import CustomDump
import Foundation
import LensDatabase
import LensFoundation
import ProxyEngine
import SQLiteData
import Synchronization
import Testing
import WorkspaceStoreClient

struct RequestAuthWritesTests {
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

  private func set(_ auth: RequestAuth?, on collection: UUID, inSpace space: UUID = Space.defaultID) throws {
    _ = try database.write { db in
      try WorkspaceWrites.apply(.setCollectionAuth(id: collection, auth: auth, spaceID: space), db: db)
    }
  }

  private func auth(of collection: UUID) throws -> RequestAuth? {
    try database.read { db in try RequestAuthStore.auth(forCollection: collection, db: db) }
  }

  private func collectionRows() throws -> [SavedRequestCollectionAuthRecord] {
    try database.read { db in try SavedRequestCollectionAuthRecord.fetchAll(db) }
  }

  private func requestRows() throws -> [SavedRequestAuthRecord] {
    try database.read { db in try SavedRequestAuthRecord.fetchAll(db) }
  }

  private func request(auth: RequestAuth? = nil, headers: [OrderedRequestHeader] = []) -> RepeatableRequest {
    RepeatableRequest(
      id: UUID(),
      source: .new,
      name: "Activity",
      method: "GET",
      urlString: "https://backoffice.example.com/activities",
      headers: headers,
      auth: auth,
    )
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

  private func saved(_ id: UUID) throws -> RepeatableRequest {
    try #require(try database.read { db in
      try SavedRequest.find(id).fetchOne(db).map { try RepeatableRequest.saved($0, db: db) }
    })
  }

  private func setToken(_ value: String) async throws {
    try await database.write { db in
      try RequestVariableStore.set(
        id: UUID(),
        name: "token",
        value: value,
        isSecret: true,
        inSpace: Space.defaultID,
        environment: nil,
        at: 0,
        db: db,
      )
    }
  }

  private func sent(_ id: UUID) async throws -> RepeatableRequest {
    let request = try saved(id)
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
    let outgoing = sent.withLock { $0 }
    return try #require(outgoing)
  }

  @Test
  func `a collection keeps one setting, and Inherit takes it away`() throws {
    try set(.bearer(token: "{{token}}"), on: users)
    #expect(try auth(of: users) == .bearer(token: "{{token}}"))

    try set(.basic(username: "admin", password: "{{password}}"), on: users)
    #expect(try auth(of: users) == .basic(username: "admin", password: "{{password}}"))
    #expect(try collectionRows().count == 1)

    try set(nil, on: users)
    #expect(try auth(of: users) == nil)
    #expect(try collectionRows().isEmpty)
  }

  @Test
  func `No Auth is a setting of its own, kept as a row`() throws {
    try set(RequestAuth.none, on: users)

    #expect(try auth(of: users) == RequestAuth.none)
    #expect(try collectionRows().count == 1)
  }

  @Test
  func `an unchanged setting isn't written again`() throws {
    try set(.apiKey(name: "X-API-Key", value: "{{key}}", placement: .header), on: users)
    let written = try collectionRows()

    try set(.apiKey(name: "X-API-Key", value: "{{key}}", placement: .header), on: users)

    #expect(try collectionRows() == written)
  }

  @Test
  func `a collection of another Space is refused`() throws {
    #expect(throws: WorkspaceWriteError.self) {
      try set(.bearer(token: "{{token}}"), on: users, inSpace: UUID())
    }
    #expect(try collectionRows().isEmpty)
  }

  @Test
  func `an API key can't take a header name Lens sets itself`() throws {
    #expect(throws: CollectionHeaderError.self) {
      try set(.apiKey(name: "Host", value: "x", placement: .header), on: users)
    }
    try set(.apiKey(name: "Host", value: "x", placement: .query), on: users)
    #expect(try auth(of: users) == .apiKey(name: "Host", value: "x", placement: .query))
  }

  @Test
  func `deleting a collection deletes its setting and its requests' settings`() throws {
    try set(.bearer(token: "{{token}}"), on: users)
    _ = try save(request(auth: RequestAuth.none), in: users)
    #expect(try requestRows().count == 1)

    _ = try database.write { [backoffice] db in
      try WorkspaceWrites.apply(.deleteCollection(id: backoffice, spaceID: Space.defaultID), db: db)
    }

    #expect(try collectionRows().isEmpty)
    #expect(try requestRows().isEmpty)
  }

  @Test
  func `a setting a later build wrote reads as Inherit and stays where it is`() throws {
    try database.write { [users] db in
      try SavedRequestCollectionAuthRecord
        .upsert { SavedRequestCollectionAuthRecord(id: users, authData: Data(#"{"type":"digest"}"#.utf8)) }
        .execute(db)
    }
    let written = try collectionRows()
    #expect(try auth(of: users) == nil)

    try set(nil, on: users)
    #expect(try collectionRows() == written)

    try set(.bearer(token: "{{token}}"), on: users)
    #expect(try auth(of: users) == .bearer(token: "{{token}}"))
  }

  @Test
  func `a saved request keeps its own setting, and saving it as Inherit takes it away`() throws {
    let id = try save(request(auth: .bearer(token: "{{token}}")), in: users)
    #expect(try saved(id).auth == .bearer(token: "{{token}}"))

    var edited = try saved(id)
    edited.auth = nil
    _ = try database.write { db in
      try WorkspaceWrites.apply(.updateSavedRequest(id: id, request: edited, spaceID: Space.defaultID), db: db)
    }

    #expect(try saved(id).auth == nil)
    #expect(try requestRows().isEmpty)
  }

  @Test
  func `a request with no setting has no row`() throws {
    _ = try save(request(), in: users)

    #expect(try requestRows().isEmpty)
  }

  @Test
  func `deleting a saved request deletes its setting`() throws {
    let id = try save(request(auth: .bearer(token: "{{token}}")), in: users)

    _ = try database.write { db in
      try WorkspaceWrites.apply(.deleteSavedRequest(id: id, spaceID: Space.defaultID), db: db)
    }

    #expect(try requestRows().isEmpty)
  }

  @Test
  func `an agent's save writes the setting it names, and Inherit removes it`() throws {
    let id = UUID()
    func put(_ auth: RequestAuth?) throws {
      _ = try database.write { [users] db in
        try WorkspaceWrites.apply(
          .putSavedRequest(SavedRequestPut(
            id: id,
            collectionID: users,
            name: "Activity",
            method: "GET",
            url: "https://backoffice.example.com/activities",
            headersData: JSONEncoder().encode([OrderedRequestHeader]()),
            body: nil,
            spaceID: Space.defaultID,
            auth: auth,
          )),
          db: db,
        )
      }
    }

    try put(.basic(username: "admin", password: "{{password}}"))
    #expect(try saved(id).auth == .basic(username: "admin", password: "{{password}}"))

    try put(nil)
    #expect(try saved(id).auth == nil)
  }

  @Test
  func `a request goes with the nearest collection's setting`() throws {
    try set(.bearer(token: "outer"), on: backoffice)
    let id = try save(request(), in: users)

    var inherited = try database.read { db in try RequestAuthStore.inheritance(bySavedRequest: id, db: db) }
    #expect(inherited.auth == InheritedAuth(auth: .bearer(token: "outer"), collectionID: backoffice))

    try set(.bearer(token: "{{token}}"), on: users)
    inherited = try database.read { db in try RequestAuthStore.inheritance(bySavedRequest: id, db: db) }
    #expect(inherited.auth == InheritedAuth(auth: .bearer(token: "{{token}}"), collectionID: users))
  }

  @Test
  func `a nearer collection's No Auth stops the one above`() throws {
    try set(.bearer(token: "outer"), on: backoffice)
    try set(RequestAuth.none, on: users)
    let id = try save(request(), in: users)

    let inherited = try database.read { db in try RequestAuthStore.inheritance(bySavedRequest: id, db: db) }

    #expect(inherited.auth?.auth == RequestAuth.none)
    #expect(inherited.auth?.collectionID == users)
  }

  @Test
  func `a saved request is sent with its collection's Bearer token, the variable filled`() async throws {
    try set(.bearer(token: "{{token}}"), on: backoffice)
    try await setToken("abc123")
    let id = try save(request(headers: [OrderedRequestHeader(name: "Accept", value: "application/json")]), in: users)

    let outgoing = try await sent(id)

    #expect(outgoing.headers == [
      OrderedRequestHeader(name: "Authorization", value: "Bearer abc123"),
      OrderedRequestHeader(name: "Accept", value: "application/json"),
    ])
    #expect(try saved(id).headers == [OrderedRequestHeader(name: "Accept", value: "application/json")])
  }

  @Test
  func `a request's own setting goes out instead of its collection's`() async throws {
    try set(.bearer(token: "{{token}}"), on: users)
    try await setToken("abc123")
    let id = try save(request(auth: .basic(username: "admin", password: "pw")), in: users)

    let outgoing = try await sent(id)

    #expect(outgoing.headers == [
      OrderedRequestHeader(name: "Authorization", value: "Basic " + Data("admin:pw".utf8).base64EncodedString())
    ])
  }

  @Test
  func `a request set to No Auth goes out without its collection's setting`() async throws {
    try set(.bearer(token: "{{token}}"), on: users)
    try await setToken("abc123")
    let id = try save(request(auth: RequestAuth.none), in: users)

    let outgoing = try await sent(id)

    #expect(outgoing.headers.isEmpty)
  }

  @Test
  func `a header the request writes itself goes out instead of the one the setting makes`() async throws {
    try set(.bearer(token: "{{token}}"), on: users)
    try await setToken("abc123")
    let id = try save(request(headers: [OrderedRequestHeader(name: "authorization", value: "Bearer mine")]), in: users)

    let outgoing = try await sent(id)

    #expect(outgoing.headers == [OrderedRequestHeader(name: "authorization", value: "Bearer mine")])
  }

  @Test
  func `a variable with no value goes out as written, as in a header`() async throws {
    try set(.bearer(token: "{{token}}"), on: users)
    let id = try save(request(), in: users)

    let outgoing = try await sent(id)

    #expect(outgoing.headers == [OrderedRequestHeader(name: "Authorization", value: "Bearer {{token}}")])
  }

  @Test
  func `a setting with a blank field adds nothing, and the one above isn't used instead`() async throws {
    try set(.bearer(token: "outer"), on: backoffice)
    try set(.bearer(token: "  "), on: users)
    let id = try save(request(), in: users)

    let outgoing = try await sent(id)

    #expect(outgoing.headers.isEmpty)
  }

  @Test
  func `an API key set to the query goes out in the URL`() async throws {
    try set(.apiKey(name: "api_key", value: "{{token}}", placement: .query), on: users)
    try await setToken("a b&c")
    let id = try save(request(), in: users)

    let outgoing = try await sent(id)

    #expect(outgoing.urlString == "https://backoffice.example.com/activities?api_key=a%20b%26c")
    #expect(outgoing.headers.isEmpty)
    #expect(try saved(id).urlString == "https://backoffice.example.com/activities")
  }

  private func shareHeaders(_ headers: [OrderedRequestHeader], in collection: UUID) async throws {
    try await database.write { db in
      try CollectionHeaderStore.setHeaders(headers, forCollection: collection, db: db)
    }
  }

  @Test
  func `a copy of a saved request is what Send hands over`() async throws {
    try set(.bearer(token: "{{token}}"), on: backoffice)
    try await shareHeaders(
      [OrderedRequestHeader(name: "X-Tenant", value: "acme"), OrderedRequestHeader(name: "X-Trace", value: "{{trace}}")],
      in: users,
    )
    try await setToken("abc123")
    let id = try save(request(headers: [OrderedRequestHeader(name: "Accept", value: "application/json")]), in: users)

    let copy = try await WorkspaceStoreClient.filled(saved(id), ofSpace: Space.defaultID, database: database)

    expectNoDifference(copy.request.headers, [
      OrderedRequestHeader(name: "Authorization", value: "Bearer abc123"),
      OrderedRequestHeader(name: "X-Tenant", value: "acme"),
      OrderedRequestHeader(name: "X-Trace", value: "{{trace}}"),
      OrderedRequestHeader(name: "Accept", value: "application/json"),
    ])
    #expect(copy.notSet == ["trace"])
    let outgoing = try await sent(id)
    expectNoDifference(copy.request, outgoing)
  }

  @Test
  func `a copy names the variable that a Basic password has no value for`() async throws {
    try set(.basic(username: "admin", password: "{{password}}"), on: users)
    let copy = await WorkspaceStoreClient.filled(
      request(),
      inCollection: users,
      ofSpace: Space.defaultID,
      database: database,
    )
    #expect(copy.notSet == ["password"])
    #expect(copy.request.headers.map(\.name) == ["Authorization"])
    #expect(!copy.request.headers.contains { $0.value.contains("password") })
  }

  @Test
  func `a copy of an unsaved request follows the collection it is given, in the environment picked`() async throws {
    try set(.bearer(token: "{{token}}"), on: users)
    try await setToken("shared")
    try await database.write { db in
      let staging = UUID()
      try RequestEnvironmentStore.save(id: staging, name: "Staging", inSpace: Space.defaultID, db: db)
      try RequestVariableStore.set(
        id: UUID(),
        name: "token",
        value: "staging",
        isSecret: true,
        inSpace: Space.defaultID,
        environment: staging,
        at: 0,
        db: db,
      )
      try RequestEnvironmentStore.select(staging, inSpace: Space.defaultID, db: db)
    }

    let followed = await WorkspaceStoreClient.filled(
      request(),
      inCollection: users,
      ofSpace: Space.defaultID,
      database: database,
    )
    expectNoDifference(followed.request.headers, [OrderedRequestHeader(name: "Authorization", value: "Bearer staging")])

    let alone = await WorkspaceStoreClient.filled(request(), ofSpace: Space.defaultID, database: database)
    expectNoDifference(alone.request.headers, [])
  }
}
