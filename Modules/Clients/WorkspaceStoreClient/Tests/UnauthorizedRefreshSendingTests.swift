import Foundation
import LensDatabase
import LensFoundation
import ProxyEngine
import SQLiteData
import Synchronization
import Testing
import WorkspaceStoreClient

struct UnauthorizedRefreshSendingTests {
  private let database: any DatabaseWriter
  private let store: WorkspaceStoreClient
  private let gate: RefreshGate = .init()
  private let server: Server = .init()
  private let backoffice: UUID = .init()
  private let users: UUID = .init()
  private let refreshID: UUID
  private let activityID: UUID

  private final class Server: Sendable {
    struct Sent: Equatable {
      var id: UUID
      var path: String
      var authorization: String?
      var body: String?
    }

    private struct State {
      var sent: [Sent] = []
      var responses: [UUID: CapturedResponse] = [:]
      var token = "new"
      var refreshFails = false
      var loginFails = false
      var rejectsAll = false
    }

    private let state: Mutex = .init(State())

    var sent: [Sent] {
      state.withLock(\.sent)
    }

    func hand(out token: String) {
      state.withLock { $0.token = token }
    }

    func failRefresh() {
      state.withLock { $0.refreshFails = true }
    }

    func failLogin() {
      state.withLock { $0.loginFails = true }
    }

    func rejectAll() {
      state.withLock { $0.rejectsAll = true }
    }

    func send(_ request: RepeatableRequest, _ id: UUID) -> String? {
      state.withLock { state in
        let path = request.url?.path ?? request.urlString
        let authorization = request.headers.first { $0.name == "Authorization" }?.value
        state.sent.append(Sent(
          id: id,
          path: path,
          authorization: authorization,
          body: request.body.map { String(decoding: $0, as: UTF8.self) },
        ))
        if path == "/auth/refresh" || path == "/auth/login" {
          state.responses[id] = (path == "/auth/login" ? state.loginFails : state.refreshFails)
            ? CapturedResponse(statusCode: 401, headers: [], body: Data(#"{"error":"expired"}"#.utf8))
            : CapturedResponse(
              statusCode: 200,
              headers: [],
              body: Data(#"{"data":{"accessToken":"\#(state.token)"}}"#.utf8),
            )
        } else {
          let accepted = !state.rejectsAll && authorization == "Bearer \(state.token)"
          state.responses[id] = CapturedResponse(statusCode: accepted ? 200 : 401, headers: [], body: nil)
        }
        return nil
      }
    }

    func response(_ id: UUID) -> CapturedResponse? {
      state.withLock { $0.responses[id] }
    }
  }

  init() throws {
    database = try LensDatabase.makeTemporary()
    store = .writing(to: database)
    try database.write { [backoffice, users] db in
      try CollectionStore.createCollection(id: backoffice, name: "Backoffice", parentID: nil, inSpace: Space.defaultID, db: db)
      try CollectionStore.createCollection(id: users, name: "Users", parentID: backoffice, inSpace: Space.defaultID, db: db)
      try CollectionHeaderStore.setHeaders(
        [OrderedRequestHeader(name: "Authorization", value: "Bearer {{token}}")],
        forCollection: users,
        db: db,
      )
      for (name, value) in [("token", "old"), ("refreshToken", "r1")] {
        try RequestVariableStore.set(
          id: UUID(),
          name: name,
          value: value,
          isSecret: true,
          inSpace: Space.defaultID,
          environment: nil,
          at: 0,
          db: db,
        )
      }
    }
    refreshID = try Self.save(
      RepeatableRequest(
        id: UUID(),
        source: .new,
        name: "Refresh",
        method: "POST",
        urlString: "https://backoffice.example.com/auth/refresh",
        headers: [],
        body: Data(#"{"refreshToken":"{{refreshToken}}"}"#.utf8),
        captures: [VariableCapture(id: UUID(), variable: "token", kind: .jsonPath, expression: "$.data.accessToken")],
      ),
      in: backoffice,
      database: database,
    )
    activityID = try Self.save(Self.activity, in: users, database: database)
  }

  private static let activity: RepeatableRequest = .init(
    id: UUID(),
    source: .new,
    name: "Activity",
    method: "GET",
    urlString: "https://backoffice.example.com/activities",
    headers: [],
  )

  private static func save(_ request: RepeatableRequest, in collection: UUID, database: any DatabaseWriter) throws -> UUID {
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

  private func setRefresh(_ request: UUID?, on collection: UUID) throws {
    _ = try database.write { db in
      try WorkspaceWrites.apply(
        .setCollectionRefresh(id: collection, requestID: request, spaceID: Space.defaultID),
        db: db,
      )
    }
  }

  private func setLogin(_ request: UUID?, on collection: UUID) throws {
    _ = try database.write { db in
      try WorkspaceWrites.apply(
        .setCollectionLogin(id: collection, requestID: request, spaceID: Space.defaultID),
        db: db,
      )
    }
  }

  private func saveLogin() throws -> UUID {
    try Self.save(
      RepeatableRequest(
        id: UUID(),
        source: .new,
        name: "Log In",
        method: "POST",
        urlString: "https://backoffice.example.com/auth/login",
        headers: [],
        captures: [VariableCapture(id: UUID(), variable: "token", kind: .jsonPath, expression: "$.data.accessToken")],
      ),
      in: backoffice,
      database: database,
    )
  }

  private func rows() throws -> [SavedRequestCollectionRefreshRecord] {
    try database.read { db in try SavedRequestCollectionRefreshRecord.fetchAll(db) }
  }

  private func token() throws -> String? {
    try database.read { db in try RequestVariableStore.values(inSpace: Space.defaultID, environment: nil, db: db)["token"] }
  }

  private func saved(_ id: UUID) throws -> RepeatableRequest {
    try database.read { db in
      let row = try #require(try SavedRequest.find(id).fetchOne(db))
      return try RepeatableRequest.saved(row, db: db)
    }
  }

  private func send(_ id: UUID, as transactionID: UUID = UUID()) async throws -> VariableSend.Outcome {
    try await store.sendWithVariables(
      saved(id),
      transactionID: transactionID,
      inSpace: Space.defaultID,
      database: database,
      gate: gate,
      at: 1,
      newID: { UUID() },
      send: { [server] in server.send($0, $1) },
      response: { [server] in server.response($0) },
    )
  }

  @Test
  func `a collection keeps one refresh request, and nil takes it away`() throws {
    try setRefresh(refreshID, on: users)
    #expect(try rows() == [SavedRequestCollectionRefreshRecord(id: users, requestId: refreshID)])
    try setRefresh(nil, on: users)
    #expect(try rows().isEmpty)
  }

  @Test
  func `a request of another Space can't be a refresh request`() throws {
    #expect(throws: WorkspaceWriteError.unknownRequest(backoffice)) {
      try setRefresh(backoffice, on: users)
    }
    #expect(throws: WorkspaceWriteError.unknownCollection(refreshID)) {
      try setRefresh(refreshID, on: refreshID)
    }
    #expect(try rows().isEmpty)
  }

  @Test
  func `deleting the refresh request takes it off its collections`() throws {
    try setRefresh(refreshID, on: users)
    _ = try database.write { [refreshID] db in
      try WorkspaceWrites.apply(.deleteSavedRequest(id: refreshID, spaceID: Space.defaultID), db: db)
    }
    #expect(try rows().isEmpty)
  }

  @Test
  func `deleting a collection takes its requests off the collections that used them`() throws {
    let auth = UUID()
    try database.write { db in
      try CollectionStore.createCollection(id: auth, name: "Auth", parentID: nil, inSpace: Space.defaultID, db: db)
    }
    let login = try Self.save(Self.activity, in: auth, database: database)
    try setRefresh(login, on: users)
    _ = try database.write { db in
      try WorkspaceWrites.apply(.deleteCollection(id: auth, spaceID: Space.defaultID), db: db)
    }
    #expect(try rows().isEmpty)
  }

  @Test
  func `deleting a collection deletes its own refresh setting`() throws {
    try setRefresh(refreshID, on: users)
    _ = try database.write { [users] db in
      try WorkspaceWrites.apply(.deleteCollection(id: users, spaceID: Space.defaultID), db: db)
    }
    #expect(try rows().isEmpty)
  }

  @Test
  func `a login request goes with a refresh request, and stays when that is another one`() throws {
    let login = try saveLogin()
    try setLogin(login, on: users)
    #expect(try rows().isEmpty)

    try setRefresh(refreshID, on: users)
    try setLogin(login, on: users)
    #expect(try rows() == [.init(id: users, requestId: refreshID, loginRequestId: login)])
    try setRefresh(activityID, on: users)
    #expect(try rows() == [.init(id: users, requestId: activityID, loginRequestId: login)])
    try setLogin(activityID, on: users)
    #expect(try rows() == [.init(id: users, requestId: activityID, loginRequestId: login)])
    try setRefresh(login, on: users)
    #expect(try rows() == [.init(id: users, requestId: login)])

    #expect(throws: WorkspaceWriteError.unknownRequest(backoffice)) {
      try setLogin(backoffice, on: users)
    }
  }

  @Test
  func `deleting the login request leaves the refresh request, and Undo brings it back`() throws {
    let login = try saveLogin()
    try setRefresh(refreshID, on: users)
    try setLogin(login, on: users)

    let removed = try database.write { db in
      try CollectionStore.remove(.request(login), inSpace: Space.defaultID, db: db)
    }
    #expect(try rows() == [.init(id: users, requestId: refreshID)])

    try database.write { db in try CollectionStore.restore(removed, db: db) }
    #expect(try rows() == [.init(id: users, requestId: refreshID, loginRequestId: login)])
  }

  @Test
  func `a request takes the refresh request of the collections above it`() async throws {
    try setRefresh(refreshID, on: backoffice)
    let plan = await WorkspaceStoreClient.refreshPlan(
      forSavedRequest: activityID,
      inCollection: nil,
      ofSpace: nil,
      environment: nil,
      auth: nil,
      database: database,
      gate: gate,
    )
    #expect(plan == RefreshPlan(
      source: .request(id: refreshID, name: "Refresh", login: nil),
      environmentID: nil,
      seen: 0,
    ))
  }

  @Test
  func `a screen reads a request's refresh request with the collection that names it`() async throws {
    try setRefresh(refreshID, on: backoffice)

    let saved = try await database.read { [activityID] db in
      try InheritedRefreshRequest(source: .savedRequest(activityID)).fetch(db)
    }
    #expect(saved == .init(
      requestID: refreshID,
      requestName: "Refresh",
      collectionID: backoffice,
      collectionName: "Backoffice",
    ))
    let followed = try await database.read { [users] db in
      try InheritedRefreshRequest(source: .collection(users, spaceID: Space.defaultID)).fetch(db)
    }
    #expect(followed == saved)
    let own = try await database.read { [refreshID] db in
      try InheritedRefreshRequest(source: .savedRequest(refreshID)).fetch(db)
    }
    #expect(own == nil)
    let withRules = try await database.read { db in
      try CollectionRefreshStore.requestsWithCaptures(inSpace: Space.defaultID, db: db)
    }
    #expect(withRules == [refreshID])
  }

  @Test
  func `an unsaved request takes the refresh request of the collection it follows`() async throws {
    try setRefresh(refreshID, on: users)
    let followed = await WorkspaceStoreClient.refreshPlan(
      forSavedRequest: nil,
      inCollection: users,
      ofSpace: Space.defaultID,
      environment: nil,
      auth: nil,
      database: database,
      gate: gate,
    )
    #expect(followed?.requestID == refreshID)
    let loose = await WorkspaceStoreClient.refreshPlan(
      forSavedRequest: nil,
      inCollection: nil,
      ofSpace: Space.defaultID,
      environment: nil,
      auth: nil,
      database: database,
      gate: gate,
    )
    #expect(loose == nil)
  }

  @Test
  func `the refresh request itself has none`() async throws {
    try setRefresh(refreshID, on: backoffice)
    let plan = await WorkspaceStoreClient.refreshPlan(
      forSavedRequest: refreshID,
      inCollection: nil,
      ofSpace: nil,
      environment: nil,
      auth: nil,
      database: database,
      gate: gate,
    )
    #expect(plan == nil)
  }

  @Test
  func `a refresh request the Space no longer has counts as none`() async throws {
    try await database.write { [users] db in
      try CollectionRefreshStore.setRequest(UUID(), forCollection: users, db: db)
    }
    let plan = await WorkspaceStoreClient.refreshPlan(
      forSavedRequest: activityID,
      inCollection: nil,
      ofSpace: nil,
      environment: nil,
      auth: nil,
      database: database,
      gate: gate,
    )
    #expect(plan == nil)
  }

  @Test
  func `a 401 sends the refresh request, keeps its token and sends the request once more`() async throws {
    try setRefresh(refreshID, on: users)
    let first = UUID()

    let outcome = try await send(activityID, as: first)

    let sent = server.sent
    #expect(sent.map(\.path) == ["/activities", "/auth/refresh", "/activities"])
    #expect(sent.map(\.authorization) == ["Bearer old", nil, "Bearer new"])
    #expect(sent[1].body == #"{"refreshToken":"r1"}"#)
    #expect(try token() == "new")
    #expect(outcome.failure == nil)
    #expect(outcome.transactionID == sent[2].id)
    #expect(outcome.refresh == RefreshReport(
      requestID: refreshID,
      requestName: "Refresh",
      firstTransactionID: first,
      refreshTransactionID: sent[1].id,
      outcome: .resent,
    ))
  }

  @Test
  func `the token of an auth setting is made again after the refresh`() async throws {
    try await database.write { [users, backoffice] db in
      try CollectionHeaderStore.setHeaders([], forCollection: users, db: db)
      try RequestAuthStore.setAuth(.bearer(token: "{{token}}"), forCollection: backoffice, db: db)
    }
    try setRefresh(refreshID, on: users)

    let outcome = try await send(activityID)

    let sent = server.sent
    #expect(sent.map(\.path) == ["/activities", "/auth/refresh", "/activities"])
    #expect(sent.map(\.authorization) == ["Bearer old", "Bearer old", "Bearer new"])
    #expect(outcome.refresh?.outcome == .resent)
  }

  @Test
  func `a response that isn't a 401 sends nothing more`() async throws {
    try setRefresh(refreshID, on: users)
    server.hand(out: "old")

    let outcome = try await send(activityID)

    #expect(server.sent.map(\.path) == ["/activities"])
    #expect(outcome.refresh == nil)
  }

  @Test
  func `without a refresh request a 401 is the result`() async throws {
    let outcome = try await send(activityID)

    #expect(server.sent.map(\.path) == ["/activities"])
    #expect(outcome.refresh == nil)
    #expect(try token() == "old")
  }

  @Test
  func `a refresh that changes nothing the request uses doesn't send it again`() async throws {
    try setRefresh(refreshID, on: users)
    server.failRefresh()

    let outcome = try await send(activityID)

    #expect(server.sent.map(\.path) == ["/activities", "/auth/refresh"])
    #expect(outcome.refresh?.outcome == .unchanged)
    #expect(try token() == "old")
  }

  @Test
  func `a refresh request whose rules find nothing doesn't send the request again`() async throws {
    let other = try Self.save(
      RepeatableRequest(
        id: UUID(),
        source: .new,
        name: "Other",
        method: "POST",
        urlString: "https://backoffice.example.com/auth/other",
        headers: [],
        captures: [VariableCapture(id: UUID(), variable: "token", kind: .header, expression: "X-Missing")],
      ),
      in: backoffice,
      database: database,
    )
    try setRefresh(other, on: users)

    let outcome = try await send(activityID)

    #expect(server.sent.map(\.path) == ["/activities", "/auth/other"])
    #expect(outcome.refresh?.outcome == .unchanged)
  }

  @Test
  func `a second 401 after the refresh is the result`() async throws {
    try setRefresh(refreshID, on: users)
    server.rejectAll()

    let outcome = try await send(activityID)

    #expect(server.sent.map(\.path) == ["/activities", "/auth/refresh", "/activities"])
    #expect(outcome.refresh?.outcome == .resent)
    #expect(outcome.failure == nil)
  }

  @Test
  func `sending the refresh request itself does nothing about its 401`() async throws {
    try setRefresh(refreshID, on: backoffice)
    server.failRefresh()

    let outcome = try await send(refreshID)

    #expect(server.sent.map(\.path) == ["/auth/refresh"])
    #expect(outcome.refresh == nil)
  }

  @Test
  func `a request sent before another send's refresh finished is only sent again`() async throws {
    try setRefresh(refreshID, on: users)
    let plan = try #require(await WorkspaceStoreClient.refreshPlan(
      forSavedRequest: activityID,
      inCollection: nil,
      ofSpace: nil,
      environment: nil,
      auth: nil,
      database: database,
      gate: gate,
    ))
    _ = try await send(activityID)
    #expect(server.sent.map(\.path) == ["/activities", "/auth/refresh", "/activities"])
    let first = UUID()
    _ = try server.send(
      saved(activityID).inheriting([]).resolvingVariables(["token": "old"]),
      first,
    )

    let run = await store.refresh(
      plan,
      after: first,
      inSpace: Space.defaultID,
      database: database,
      gate: gate,
      at: 2,
      newID: { UUID() },
      send: { [server] in server.send($0, $1) },
      response: { [server] in server.response($0) },
    )

    #expect(run == RefreshRun())
    #expect(server.sent.count(where: { $0.path == "/auth/refresh" }) == 1)
  }

  @Test
  func `a refresh request the person doesn't allow isn't sent`() async throws {
    try setRefresh(refreshID, on: users)
    let plan = try #require(await WorkspaceStoreClient.refreshPlan(
      forSavedRequest: activityID,
      inCollection: nil,
      ofSpace: nil,
      environment: nil,
      auth: nil,
      database: database,
      gate: gate,
    ))
    let first = UUID()
    _ = try server.send(saved(activityID), first)
    let asked = Mutex<RepeatableRequest?>(nil)

    let run = await store.refresh(
      plan,
      after: first,
      inSpace: Space.defaultID,
      database: database,
      gate: gate,
      at: 2,
      newID: { UUID() },
      send: { [server] in server.send($0, $1) },
      response: { [server] in server.response($0) },
      approve: { request in
        asked.withLock { $0 = request }
        return false
      },
    )

    #expect(run == RefreshRun(stop: .notAllowed))
    #expect(server.sent.map(\.path) == ["/activities"])
    #expect(asked.withLock(\.self)?.body == Data(#"{"refreshToken":"r1"}"#.utf8))
    #expect(await gate.begin(plan.gateKey, seen: gate.generation(of: plan.gateKey)) == .run)
  }

  @Test
  func `the request's own rules read the response of the second send`() async throws {
    try setRefresh(refreshID, on: users)
    let profile = try Self.save(
      RepeatableRequest(
        id: UUID(),
        source: .new,
        name: "Profile",
        method: "GET",
        urlString: "https://backoffice.example.com/profile",
        headers: [],
        captures: [VariableCapture(id: UUID(), variable: "seen", kind: .header, expression: "X-Seen")],
      ),
      in: users,
      database: database,
    )
    let read = Mutex<[UUID]>([])

    let outcome = try await store.sendWithVariables(
      saved(profile),
      transactionID: UUID(),
      inSpace: Space.defaultID,
      database: database,
      gate: gate,
      at: 1,
      newID: { UUID() },
      send: { [server] in server.send($0, $1) },
      response: { [server] id in
        read.withLock { $0.append(id) }
        return server.response(id)
      },
    )

    let sent = server.sent
    #expect(sent.map(\.path) == ["/profile", "/auth/refresh", "/profile"])
    #expect(read.withLock(\.self) == sent.map(\.id))
    #expect(outcome.results == [CaptureResult(variable: "seen", found: false)])
  }

  @Test
  func `a refresh that brings no new value is followed by the login request`() async throws {
    let login = try saveLogin()
    try setRefresh(refreshID, on: users)
    try setLogin(login, on: users)
    server.failRefresh()
    let first = UUID()

    let outcome = try await send(activityID, as: first)

    let sent = server.sent
    #expect(sent.map(\.path) == ["/activities", "/auth/refresh", "/auth/login", "/activities"])
    #expect(sent.last?.authorization == "Bearer new")
    #expect(try token() == "new")
    #expect(outcome.refresh == RefreshReport(
      requestID: refreshID,
      requestName: "Refresh",
      firstTransactionID: first,
      refreshTransactionID: sent[1].id,
      login: .init(requestID: login, requestName: "Log In", transactionID: sent[2].id),
      outcome: .resent,
    ))
  }

  @Test
  func `a refresh that works needs no login request`() async throws {
    try setRefresh(refreshID, on: users)
    try setLogin(saveLogin(), on: users)

    let outcome = try await send(activityID)

    #expect(server.sent.map(\.path) == ["/activities", "/auth/refresh", "/activities"])
    #expect(outcome.refresh?.login == nil)
  }

  @Test
  func `a login that fails too leaves the 401, after one try`() async throws {
    let login = try saveLogin()
    try setRefresh(refreshID, on: users)
    try setLogin(login, on: users)
    server.failRefresh()
    server.failLogin()

    let outcome = try await send(activityID)

    #expect(server.sent.map(\.path) == ["/activities", "/auth/refresh", "/auth/login"])
    #expect(outcome.refresh?.outcome == .unchanged)
    #expect(outcome.refresh?.login?.requestID == login)
    #expect(try token() == "old")
  }

  @Test
  func `a refresh request that can't be sent is followed by the login request`() async throws {
    try setRefresh(refreshID, on: users)
    try setLogin(saveLogin(), on: users)

    let outcome = try await store.sendWithVariables(
      saved(activityID),
      transactionID: UUID(),
      inSpace: Space.defaultID,
      database: database,
      gate: gate,
      at: 1,
      newID: { UUID() },
      send: { [server] in $0.url?.path == "/auth/refresh" ? "Connection refused" : server.send($0, $1) },
      response: { [server] in server.response($0) },
    )

    #expect(server.sent.map(\.path) == ["/activities", "/auth/login", "/activities"])
    #expect(outcome.refresh?.outcome == .resent)
  }

  @Test
  func `sending the login request itself does nothing about its 401`() async throws {
    let login = try saveLogin()
    try setRefresh(refreshID, on: backoffice)
    try setLogin(login, on: backoffice)
    server.failLogin()

    let outcome = try await send(login)

    #expect(server.sent.map(\.path) == ["/auth/login"])
    #expect(outcome.refresh == nil)
  }

  @Test
  func `a login request the Space no longer has counts as none`() async throws {
    try setRefresh(refreshID, on: users)
    try await database.write { [users] db in
      try CollectionRefreshStore.setLogin(UUID(), forCollection: users, db: db)
    }
    server.failRefresh()

    let outcome = try await send(activityID)

    #expect(server.sent.map(\.path) == ["/activities", "/auth/refresh"])
    #expect(outcome.refresh?.login == nil)
    #expect(outcome.refresh?.outcome == .unchanged)
  }

  @Test
  func `a send cancelled while it logs in leaves that to another that needs it`() async throws {
    try setRefresh(refreshID, on: users)
    try setLogin(saveLogin(), on: users)
    server.failRefresh()
    let request = try saved(activityID)
    let (logins, loggingIn) = AsyncStream.makeStream(of: Void.self)
    let cancelled = Task { [store, server, gate, database] in
      await store.sendWithVariables(
        request,
        transactionID: UUID(),
        inSpace: Space.defaultID,
        database: database,
        gate: gate,
        at: 1,
        newID: { UUID() },
        send: { request, id in
          guard request.url?.path == "/auth/login" else { return server.send(request, id) }
          loggingIn.yield()
          try? await Task.sleep(for: .seconds(600))
          return "Cancelled"
        },
        response: { server.response($0) },
      )
    }
    for await _ in logins {
      break
    }

    async let other = send(activityID)
    while server.sent.count < 3 {
      await Task.yield()
    }
    cancelled.cancel()
    #expect(await cancelled.value.refresh?.outcome != .resent)
    #expect(try await other.refresh?.outcome == .resent)
    #expect(server.sent.map(\.path)
      == ["/activities", "/auth/refresh", "/activities", "/auth/refresh", "/auth/login", "/activities"])
    #expect(try token() == "new")
  }

  @Test
  func `a send cancelled while it refreshes leaves the refresh to another that needs it`() async throws {
    try setRefresh(refreshID, on: users)
    let request = try saved(activityID)
    let (refreshes, refreshing) = AsyncStream.makeStream(of: Void.self)
    let cancelled = Task { [store, server, gate, database] in
      await store.sendWithVariables(
        request,
        transactionID: UUID(),
        inSpace: Space.defaultID,
        database: database,
        gate: gate,
        at: 1,
        newID: { UUID() },
        send: { request, id in
          guard request.url?.path == "/auth/refresh" else { return server.send(request, id) }
          refreshing.yield()
          try? await Task.sleep(for: .seconds(600))
          return "Cancelled"
        },
        response: { server.response($0) },
      )
    }
    for await _ in refreshes {
      break
    }

    async let other = send(activityID)
    while server.sent.count < 2 {
      await Task.yield()
    }
    cancelled.cancel()
    #expect(await cancelled.value.refresh?.outcome != .resent)
    #expect(try await other.refresh?.outcome == .resent)
    #expect(server.sent.map(\.path) == ["/activities", "/activities", "/auth/refresh", "/activities"])
    #expect(try token() == "new")
  }

  @Test
  func `a token that was handed out is kept when the send is cancelled just then`() async throws {
    try setRefresh(refreshID, on: users)
    let request = try saved(activityID)
    let sending = Task { [store, server, gate, database] in
      await store.sendWithVariables(
        request,
        transactionID: UUID(),
        inSpace: Space.defaultID,
        database: database,
        gate: gate,
        at: 1,
        newID: { UUID() },
        send: { Task.isCancelled ? "Cancelled" : server.send($0, $1) },
        response: { id in
          let response = server.response(id)
          if response?.statusCode == 200 {
            withUnsafeCurrentTask { $0?.cancel() }
          }
          return response
        },
      )
    }
    _ = await sending.value

    #expect(server.sent.map(\.path) == ["/activities", "/auth/refresh"])
    #expect(try token() == "new")
    #expect(await gate.generation(of: RefreshGate.Key(requestID: refreshID, environmentID: nil)) == 1)
  }

  private func makeEnvironment(_ name: String, token: String, refreshToken: String) throws -> UUID {
    let id = UUID()
    try database.write { db in
      try RequestEnvironmentStore.save(id: id, name: name, inSpace: Space.defaultID, db: db)
      for (name, value) in [("token", token), ("refreshToken", refreshToken)] {
        try RequestVariableStore.set(
          id: UUID(),
          name: name,
          value: value,
          isSecret: true,
          inSpace: Space.defaultID,
          environment: id,
          at: 0,
          db: db,
        )
      }
    }
    return id
  }

  private func select(_ environment: UUID?) throws {
    _ = try database.write { db in
      try WorkspaceWrites.apply(.selectEnvironment(id: environment, spaceID: Space.defaultID), db: db)
    }
  }

  private func token(in environment: UUID?) throws -> String? {
    try database.read { db in
      try RequestVariableStore.variables(inSpace: Space.defaultID, environment: environment, db: db)
        .first { $0.name == "token" }?
        .value
    }
  }

  @Test
  func `a send uses the picked environment's values, and its refresh keeps the token there`() async throws {
    try setRefresh(refreshID, on: users)
    let dev = try makeEnvironment("Dev", token: "dev-old", refreshToken: "dev-r1")
    try select(dev)

    let outcome = try await send(activityID)

    let sent = server.sent
    #expect(sent.map(\.path) == ["/activities", "/auth/refresh", "/activities"])
    #expect(sent.map(\.authorization) == ["Bearer dev-old", nil, "Bearer new"])
    #expect(sent[1].body == #"{"refreshToken":"dev-r1"}"#)
    #expect(outcome.refresh?.outcome == .resent)
    #expect(try token(in: dev) == "new")
    #expect(try token(in: nil) == "old")
  }

  @Test
  func `a send keeps the environment it started with when another is picked meanwhile`() async throws {
    try setRefresh(refreshID, on: users)
    let dev = try makeEnvironment("Dev", token: "dev-old", refreshToken: "dev-r1")
    let prod = try makeEnvironment("Prod", token: "prod-old", refreshToken: "prod-r1")
    try select(dev)
    let database = database

    _ = try await store.sendWithVariables(
      saved(activityID),
      transactionID: UUID(),
      inSpace: Space.defaultID,
      database: database,
      gate: gate,
      at: 1,
      newID: { UUID() },
      send: { [server] request, id in
        _ = try? await database.write { db in
          try WorkspaceWrites.apply(.selectEnvironment(id: prod, spaceID: Space.defaultID), db: db)
        }
        return server.send(request, id)
      },
      response: { [server] in server.response($0) },
    )

    #expect(server.sent.map(\.authorization) == ["Bearer dev-old", nil, "Bearer new"])
    #expect(server.sent[1].body == #"{"refreshToken":"dev-r1"}"#)
    #expect(try token(in: dev) == "new")
    #expect(try token(in: prod) == "prod-old")
  }

  @Test
  func `a refresh that finished in one environment doesn't stand for another's`() async throws {
    try setRefresh(refreshID, on: users)
    let dev = try makeEnvironment("Dev", token: "dev-old", refreshToken: "dev-r1")
    let prod = try makeEnvironment("Prod", token: "prod-old", refreshToken: "prod-r1")
    let plan = try #require(await WorkspaceStoreClient.refreshPlan(
      forSavedRequest: activityID,
      inCollection: nil,
      ofSpace: nil,
      environment: prod,
      auth: nil,
      database: database,
      gate: gate,
    ))
    try select(dev)
    _ = try await send(activityID)
    #expect(server.sent.count(where: { $0.path == "/auth/refresh" }) == 1)
    let first = UUID()
    _ = try server.send(saved(activityID).inheriting([]).resolvingVariables(["token": "prod-old"]), first)

    let run = await store.refresh(
      plan,
      after: first,
      inSpace: Space.defaultID,
      database: database,
      gate: gate,
      at: 2,
      newID: { UUID() },
      send: { [server] in server.send($0, $1) },
      response: { [server] in server.response($0) },
    )

    #expect(run?.transactionID != nil)
    #expect(run?.stop == nil)
    #expect(server.sent.last?.body == #"{"refreshToken":"prod-r1"}"#)
    #expect(try token(in: prod) == "new")
  }
}
