import Foundation
import LensDatabase
import LensFoundation
import SQLiteData
import Testing
import WorkspaceStoreClient

struct RequestVariableWritesTests {
  private let database: any DatabaseWriter
  private let collectionID: UUID = .init()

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

  private func apply(_ change: WorkspaceWrite) throws -> WorkspaceWriteResult {
    try database.write { db in try WorkspaceWrites.apply(change, db: db) }
  }

  private func login(captures: [VariableCapture]) -> RepeatableRequest {
    RepeatableRequest(
      id: UUID(),
      source: .new,
      name: "Login",
      method: "POST",
      urlString: "https://api.example.com/login",
      captures: captures,
    )
  }

  private func save(_ request: RepeatableRequest, as id: UUID) throws {
    _ = try apply(.saveRequest(SaveRequestWrite(
      request: request,
      name: request.name,
      destination: .existing(collectionID),
      spaceID: Space.defaultID,
      requestID: id,
      newCollectionID: UUID(),
      createdAt: 0,
      wasWritten: false,
    )))
  }

  private func savedRequest(_ id: UUID) throws -> RepeatableRequest? {
    try database.read { db in
      try SavedRequest.find(id).fetchOne(db).map { try RepeatableRequest.saved($0, db: db) }
    }
  }

  private func variables() throws -> [RequestVariableRecord] {
    try database.read { db in try RequestVariableStore.variables(inSpace: Space.defaultID, environment: nil, db: db) }
  }

  @Test
  func `a saved request keeps its Save from Response rules`() throws {
    let rules = [
      VariableCapture(id: UUID(), variable: "token", kind: .jsonPath, expression: "$.access_token"),
      VariableCapture(id: UUID(), variable: "session", kind: .cookie, expression: "sid"),
    ]
    let id = UUID()
    try save(login(captures: rules), as: id)

    #expect(try savedRequest(id)?.captures == rules)
  }

  @Test
  func `saving changes replaces the rules, and removing every rule removes the row`() throws {
    let id = UUID()
    try save(login(captures: [VariableCapture(id: UUID(), variable: "token", expression: "$.token")]), as: id)
    let edited = [VariableCapture(id: UUID(), variable: "token", kind: .header, expression: "X-Token")]
    var request = try #require(try savedRequest(id))
    request.captures = edited

    _ = try apply(.updateSavedRequest(id: id, request: request, spaceID: Space.defaultID))
    #expect(try savedRequest(id)?.captures == edited)

    request.captures = []
    _ = try apply(.updateSavedRequest(id: id, request: request, spaceID: Space.defaultID))
    #expect(try database.read { db in try SavedRequestCaptureRecord.find(id).fetchOne(db) } == nil)
  }

  @Test
  func `half-written rules aren't kept`() throws {
    let complete = VariableCapture(id: UUID(), variable: "token", expression: "$.token")
    let id = UUID()
    try save(login(captures: [
      complete,
      VariableCapture(id: UUID(), variable: "", expression: "$.other"),
      VariableCapture(id: UUID(), variable: "refresh", expression: " "),
    ]), as: id)

    #expect(try savedRequest(id)?.captures == [complete])
  }

  @Test
  func `variables list as Finder sorts names`() throws {
    for name in ["Zeta", "alpha", "beta10", "beta9"] {
      _ = try apply(.setRequestVariable(RequestVariableWrite(
        id: UUID(),
        spaceID: Space.defaultID,
        name: name,
        value: "",
        isSecret: false,
        updatedAt: 0,
      )))
    }
    #expect(try variables().map(\.name) == ["alpha", "beta9", "beta10", "Zeta"])
  }

  @Test
  func `deleting a saved request deletes its rules`() throws {
    let id = UUID()
    try save(login(captures: [VariableCapture(id: UUID(), variable: "token", expression: "$.token")]), as: id)

    _ = try apply(.deleteSavedRequest(id: id, spaceID: Space.defaultID))

    #expect(try database.read { db in try SavedRequestCaptureRecord.fetchAll(db) }.isEmpty)
  }

  @Test
  func `a captured value makes a Secret variable, and the next one updates it`() throws {
    let tokenID = UUID()
    _ = try apply(.storeCapturedVariables(CapturedVariablesWrite(
      values: ["token": "first"],
      requestName: "Login",
      spaceID: Space.defaultID,
      environmentID: nil,
      capturedAt: 10,
      newIDs: ["token": tokenID],
    )))
    #expect(try variables() == [RequestVariableRecord(
      id: tokenID,
      spaceId: Space.defaultID,
      name: "token",
      value: "first",
      isSecret: true,
      sourceRequestName: "Login",
      updatedAtTimeInterval: 10,
    )])

    _ = try apply(.setRequestVariable(RequestVariableWrite(
      id: tokenID,
      spaceID: Space.defaultID,
      name: "token",
      value: "first",
      isSecret: false,
      updatedAt: 20,
    )))
    _ = try apply(.storeCapturedVariables(CapturedVariablesWrite(
      values: ["token": "second"],
      requestName: "Refresh",
      spaceID: Space.defaultID,
      environmentID: nil,
      capturedAt: 30,
      newIDs: ["token": UUID()],
    )))

    let token = try #require(try variables().first)
    #expect(token.id == tokenID)
    #expect(token.value == "second")
    #expect(token.isSecret == false)
    #expect(token.sourceRequestName == "Refresh")
    #expect(token.updatedAtTimeInterval == 30)
    #expect(try database.read { db in try RequestVariableStore.values(inSpace: Space.defaultID, environment: nil, db: db) }
      == ["token": "second"])
  }

  @Test
  func `typing a new value forgets which response set it`() throws {
    let id = UUID()
    _ = try apply(.storeCapturedVariables(CapturedVariablesWrite(
      values: ["token": "from-login"],
      requestName: "Login",
      spaceID: Space.defaultID,
      environmentID: nil,
      capturedAt: 10,
      newIDs: ["token": id],
    )))

    _ = try apply(.setRequestVariable(RequestVariableWrite(
      id: id,
      spaceID: Space.defaultID,
      name: "token",
      value: "typed",
      isSecret: true,
      updatedAt: 20,
    )))

    let token = try #require(try variables().first)
    #expect(token.value == "typed")
    #expect(token.sourceRequestName == nil)
    #expect(token.updatedAtTimeInterval == 20)
  }

  @Test
  func `a Space can't have two variables with one name`() throws {
    _ = try apply(.setRequestVariable(RequestVariableWrite(
      id: UUID(),
      spaceID: Space.defaultID,
      name: "baseUrl",
      value: "https://a.example.com",
      isSecret: false,
      updatedAt: 0,
    )))

    #expect(throws: RequestVariableError.nameInUse("baseUrl")) {
      try apply(.setRequestVariable(RequestVariableWrite(
        id: UUID(),
        spaceID: Space.defaultID,
        name: "baseUrl",
        value: "https://b.example.com",
        isSecret: false,
        updatedAt: 0,
      )))
    }
    #expect(throws: RequestVariableError.invalidName("base url")) {
      try apply(.setRequestVariable(RequestVariableWrite(
        id: UUID(),
        spaceID: Space.defaultID,
        name: "base url",
        value: "",
        isSecret: false,
        updatedAt: 0,
      )))
    }
  }

  @Test
  func `a deleted variable is gone`() throws {
    let id = UUID()
    _ = try apply(.setRequestVariable(RequestVariableWrite(
      id: id,
      spaceID: Space.defaultID,
      name: "baseUrl",
      value: "https://a.example.com",
      isSecret: false,
      updatedAt: 0,
    )))

    _ = try apply(.deleteRequestVariable(id: id))

    #expect(try variables().isEmpty)
  }
}
