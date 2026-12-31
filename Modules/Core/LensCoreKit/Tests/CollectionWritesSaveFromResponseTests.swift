import CustomDump
import Foundation
import LensCoreKit
import LensDatabase
import LensFoundation
import LensMCPServer
import SQLiteData
import Testing
import WorkspaceStoreClient

@MainActor
struct CollectionWritesSaveFromResponseTests {
  private let database: any DatabaseWriter
  private let collectionID: UUID = .init()
  private let requestID: UUID = .init()

  init() throws {
    database = try LensDatabase.makeTemporary()
    try database.write { [collectionID] db in
      try CollectionStore.createCollection(
        id: collectionID,
        name: "Auth",
        parentID: nil,
        inSpace: Space.defaultID,
        db: db,
      )
    }
  }

  private var writes: CollectionWrites {
    CollectionWrites(spaceID: Space.defaultID, store: .writing(to: database), database: database)
  }

  private func login(rules: [SaveFromResponseRule] = []) -> SavedRequestRecord {
    SavedRequestRecord(
      id: requestID,
      collectionID: collectionID,
      name: "Log in",
      method: "POST",
      url: "https://api.example.com/login",
      saveFromResponse: rules,
    )
  }

  private func stored() async throws -> [VariableCapture] {
    try await database.read { [requestID] db in
      try RequestVariableStore.captures(forRequest: requestID, db: db)
    }
  }

  private func listed() async throws -> SavedRequestRecord? {
    try await database.read { db in
      try RequestLibraryReads.collections(inSpace: Space.defaultID, db: db)
    }
    .first?.requests.first
  }

  @Test
  func `an agent's rules are the request's, in order, and are read back`() async throws {
    let token = SaveFromResponseRule(id: UUID(), variable: "token", source: .json, expression: "$.data.token")
    let session = SaveFromResponseRule(id: UUID(), variable: "session", source: .cookie, expression: "sid")
    let etag = SaveFromResponseRule(id: UUID(), variable: "etag", source: .header, expression: "ETag")

    _ = try await writes.saveRequest(login(rules: [token, session, etag]))

    let stored = try await stored()
    expectNoDifference(
      stored,
      [
        VariableCapture(id: token.id, variable: "token", kind: .jsonPath, expression: "$.data.token"),
        VariableCapture(id: session.id, variable: "session", kind: .cookie, expression: "sid"),
        VariableCapture(id: etag.id, variable: "etag", kind: .header, expression: "ETag"),
      ],
    )
    let listed = try await listed()
    expectNoDifference(listed?.saveFromResponse, [token, session, etag])
  }

  @Test
  func `saving with no rules takes the request's away`() async throws {
    let token = SaveFromResponseRule(id: UUID(), variable: "token", source: .json, expression: "$.token")
    _ = try await writes.saveRequest(login(rules: [token]))

    _ = try await writes.saveRequest(login())

    let stored = try await stored()
    expectNoDifference(stored, [])
  }

  @Test(arguments: [
    ("my token", SaveFromResponseRule.Source.json, "$.token", "can't be a variable's name"),
    ("token", .json, "$.items[*].token", "as a JSON path"),
    ("token", .json, "$..token", "as a JSON path"),
  ])
  func `a new rule Lens couldn't use is refused, and nothing is saved`(
    variable: String,
    source: SaveFromResponseRule.Source,
    expression: String,
    hint: String,
  ) async throws {
    let rule = SaveFromResponseRule(id: UUID(), variable: variable, source: source, expression: expression)

    let failure = await #expect(throws: ControlFailure.self) {
      try await writes.saveRequest(login(rules: [rule]))
    }

    #expect(failure?.message.contains("save_from_response[0]") == true)
    #expect(failure?.message.contains(hint) == true)
    let listed = try await listed()
    expectNoDifference(listed, nil)
  }

  @Test
  func `a rule the request already has passes as it is`() async throws {
    _ = try await writes.saveRequest(login())
    let kept = VariableCapture(id: UUID(), variable: "ids", kind: .jsonPath, expression: "$.items[*].id")
    let record = try SavedRequestCaptureRecord(id: requestID, capturesData: JSONEncoder().encode([kept]))
    try await database.write { db in
      try SavedRequestCaptureRecord.upsert { record }.execute(db)
    }

    var request = try #require(try await listed())
    request.name = "Sign in"
    _ = try await writes.saveRequest(request)

    let stored = try await stored()
    expectNoDifference(stored, [kept])
    let listed = try await listed()
    expectNoDifference(listed?.name, "Sign in")
  }

  @Test
  func `rules Lens can't decode are left out of the read and are not written over`() async throws {
    _ = try await writes.saveRequest(login())
    let unreadable = SavedRequestCaptureRecord(id: requestID, capturesData: Data(#"[{"kind":"xpath"}]"#.utf8))
    try await database.write { db in
      try SavedRequestCaptureRecord.upsert { unreadable }.execute(db)
    }

    var request = try #require(try await listed())
    expectNoDifference(request.saveFromResponse, [])
    request.name = "Sign in"
    await #expect(throws: (any Error).self) {
      try await writes.saveRequest(request)
    }

    let row = try await database.read { [requestID] db in
      try SavedRequestCaptureRecord.find(requestID).fetchOne(db)
    }
    expectNoDifference(row, unreadable)
    let listed = try await listed()
    expectNoDifference(listed?.name, "Log in")
  }

  @Test
  func `a write that names no rules leaves the request's`() async throws {
    let token = SaveFromResponseRule(id: UUID(), variable: "token", source: .json, expression: "$.token")
    _ = try await writes.saveRequest(login(rules: [token]))

    _ = try await WorkspaceStoreClient.writing(to: database).write(.putSavedRequest(SavedRequestPut(
      id: requestID,
      collectionID: collectionID,
      name: "Log in",
      method: "POST",
      url: "https://api.example.com/v2/login",
      headersData: Data("[]".utf8),
      body: nil,
      spaceID: Space.defaultID,
    )))

    let listed = try await listed()
    expectNoDifference(listed?.url, "https://api.example.com/v2/login")
    expectNoDifference(listed?.saveFromResponse, [token])
  }
}
