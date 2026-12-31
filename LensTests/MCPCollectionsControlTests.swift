import CustomDump
import Foundation
import LensCoreKit
import LensDatabase
import LensFoundation
import LensMCPProtocol
import LensMCPServer
import LensPersistence
import SpaceAccessClient
import SQLiteData
import Testing
@testable import Lens

@MainActor
struct MCPCollectionsControlTests {
  private let client: ClientIdentity = .init(name: "claude-code", version: "2.1.0")

  private struct Harness {
    let appState: AppState
    let database: any DatabaseWriter
    let control: MCPRuleControl
    let activity: MCPActivityLog
  }

  private func makeHarness(spaceAccess: SpaceAccessClient = .personal) throws -> Harness {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    let appState = AppState(persistence: persistence, spaceAccess: spaceAccess)
    let defaults = try #require(UserDefaults(suiteName: "lens.mcp.collections.\(UUID().uuidString)"))
    let activity = MCPActivityLog()
    let control = MCPRuleControl(
      appState: appState,
      activity: activity,
      networkApproval: MCPNetworkApproval(defaults: defaults) { _ in nil },
      isControlEnabled: { true },
      database: database,
    )
    return Harness(appState: appState, database: database, control: control, activity: activity)
  }

  @Test
  func `a saved request is stored in the active Space's collection and listed back`() async throws {
    let harness = try makeHarness()
    let collection = try await harness.control.saveCollection(id: nil, name: "Agent checks", parentID: nil, client: client)
    let request = SavedRequestRecord(
      id: UUID(),
      collectionID: collection.id,
      name: "Create order",
      method: "POST",
      url: "https://api.example.com/v1/orders",
      headers: [OrderedHeader(name: "Authorization", value: "Bearer s3cret")],
      body: Data(#"{"qty":1}"#.utf8),
    )

    _ = try await harness.control.saveRequest(request, client: client)
    let library = try await harness.control.requestLibrary()

    #expect(library.canEdit)
    #expect(library.collections.map(\.name) == ["Agent checks"])
    #expect(library.request(id: request.id) == request)
    let stored = try await harness.database.read { db in try SavedRequest.find(request.id).fetchOne(db) }
    #expect(stored?.collectionId == collection.id)
    let collectionSpace = try await harness.database.read { db in
      try SavedRequestCollection.find(collection.id).fetchOne(db)?.spaceId
    }
    #expect(collectionSpace == harness.appState.activeSpaceId)
    #expect(harness.activity.entries.map(\.action) == ["Save request “Create order”", "Create collection “Agent checks”"])
  }

  @Test
  func `a saved request's Save from Response rules are listed back, and a rule Lens can't use is refused`() async throws {
    let harness = try makeHarness()
    let collection = try await harness.control.saveCollection(id: nil, name: "Auth", parentID: nil, client: client)
    var request = SavedRequestRecord(
      id: UUID(),
      collectionID: collection.id,
      name: "Log in",
      method: "POST",
      url: "https://api.example.com/login",
      saveFromResponse: [
        SaveFromResponseRule(id: UUID(), variable: "token", source: .json, expression: "$.data.token")
      ],
    )

    _ = try await harness.control.saveRequest(request, client: client)

    let listed = try await harness.control.requestLibrary().request(id: request.id)
    expectNoDifference(listed, request)

    request.saveFromResponse.append(
      SaveFromResponseRule(id: UUID(), variable: "my token", source: .header, expression: "X-Token")
    )
    let failure = await #expect(throws: ControlFailure.self) {
      try await harness.control.saveRequest(request, client: client)
    }
    #expect(failure?.message.contains("save_from_response[1]") == true)
    let kept = try await harness.control.requestLibrary().request(id: request.id)
    expectNoDifference(kept?.saveFromResponse.map(\.variable), ["token"])
  }

  @Test
  func `saving again replaces the request, and deleting the collection removes its requests`() async throws {
    let harness = try makeHarness()
    let collection = try await harness.control.saveCollection(id: nil, name: "Smoke", parentID: nil, client: client)
    var request = SavedRequestRecord(
      id: UUID(),
      collectionID: collection.id,
      name: "Health",
      method: "GET",
      url: "https://api.example.com/health",
    )
    _ = try await harness.control.saveRequest(request, client: client)
    request.url = "https://staging.example.com/health"
    _ = try await harness.control.saveRequest(request, client: client)

    #expect(try await harness.control.requestLibrary().collections.first?.requests == [request])

    let deleted = try await harness.control.deleteCollection(id: collection.id, client: client)

    #expect(deleted.collection.requests == [request])
    #expect(deleted.requestCount == 1)
    #expect(try await harness.control.requestLibrary().collections.isEmpty)
    let remaining = try await harness.database.read { db in try SavedRequest.all.fetchCount(db) }
    #expect(remaining == 0)
    #expect(harness.activity.entries.first?.action == "Delete collection “Smoke”")
  }

  @Test
  func `collections nest, list in tree order, move, and delete with what they hold`() async throws {
    let harness = try makeHarness()
    let outer = try await harness.control.saveCollection(id: nil, name: "API", parentID: nil, client: client)
    let other = try await harness.control.saveCollection(id: nil, name: "Health", parentID: nil, client: client)
    let inner = try await harness.control.saveCollection(id: nil, name: "Orders", parentID: outer.id, client: client)
    let request = SavedRequestRecord(id: UUID(), collectionID: other.id, name: "Ping", method: "GET", url: "https://a.test")
    _ = try await harness.control.saveRequest(request, client: client)

    try await harness.control.moveCollectionItem(.request(request.id), toCollection: inner.id, index: 0, client: client)
    try await harness.control.moveCollectionItem(.collection(other.id), toCollection: nil, index: 0, client: client)

    let library = try await harness.control.requestLibrary()
    #expect(inner.parentID == outer.id)
    #expect(library.collections.map(\.id) == [other.id, outer.id, inner.id])
    #expect(library.collections.map(\.parentID) == [nil, nil, outer.id])
    #expect(library.request(id: request.id)?.collectionID == inner.id)

    await #expect(throws: ControlFailure.self) {
      try await harness.control.moveCollectionItem(.collection(outer.id), toCollection: inner.id, index: nil, client: client)
    }

    let deleted = try await harness.control.deleteCollection(id: outer.id, client: client)
    #expect(deleted.requestCount == 1)
    #expect(deleted.collectionCount == 1)
    #expect(try await harness.control.requestLibrary().collections.map(\.id) == [other.id])
  }

  @Test
  func `an unknown collection is refused and logged`() async throws {
    let harness = try makeHarness()
    let request = SavedRequestRecord(id: UUID(), collectionID: UUID(), name: "x", method: "GET", url: "https://a.example")

    await #expect(throws: ControlFailure.self) {
      try await harness.control.saveRequest(request, client: client)
    }
    #expect(harness.activity.entries.first?.failure?.contains("list_requests") == true)
  }

  @Test
  func `viewers of a shared Space can read Collections but not change them`() async throws {
    let harness = try makeHarness(spaceAccess: SpaceAccessClient(access: { _ in .viewer }, requestRefresh: { _ in }))

    await #expect(throws: ControlFailure.self) {
      try await harness.control.saveCollection(id: nil, name: "Nope", parentID: nil, client: client)
    }
    let library = try await harness.control.requestLibrary()
    #expect(!library.canEdit)
    #expect(library.collections.isEmpty)
  }

  @Test
  func `an unreadable saved request fails the read instead of hiding the library`() async throws {
    let harness = try makeHarness()
    let collection = try await harness.control.saveCollection(id: nil, name: "Broken", parentID: nil, client: client)
    try await harness.database.write { db in
      try SavedRequest.insert {
        SavedRequest(
          id: UUID(),
          collectionId: collection.id,
          name: "Bad headers",
          method: "GET",
          urlString: "https://api.example.com",
          headersData: Data("not json".utf8),
          bodyData: nil,
          sortOrder: 0,
          createdAtTimeInterval: 0,
        )
      }
      .execute(db)
    }

    await #expect(throws: ControlFailure.self) {
      try await harness.control.requestLibrary()
    }
  }
}
