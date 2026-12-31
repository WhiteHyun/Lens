import Foundation
import LensCoreKit
import LensDatabase
import LensFoundation
import LensMCPServer
import ProxyEngine
import SQLiteData
import Testing
import WorkspaceStoreClient

@MainActor
struct SavedRequestRefreshTests {
  private let database: any DatabaseWriter
  private let gate: RefreshGate = .init()
  private let server: Server = .init()
  private let users: UUID = .init()
  private let activityID: UUID = .init()
  private let refreshID: UUID = .init()

  @MainActor
  private final class Server {
    var paths: [String] = []
    var responses: [UUID: CapturedResponse] = [:]
    var asked: [String] = []
    var allows = true
    var refreshFails = false

    func record(path: String, authorization: String?, id: UUID) {
      paths.append(path)
      responses[id] =
        switch path {
        case "/refresh" where !refreshFails, "/login":
          CapturedResponse(statusCode: 200, headers: [], body: Data(#"{"token":"fresh"}"#.utf8))
        case "/oauth/token":
          CapturedResponse(statusCode: 200, headers: [], body: Data(#"{"access_token":"fresh"}"#.utf8))
        default:
          CapturedResponse(statusCode: authorization == "Bearer fresh" ? 200 : 401, headers: [], body: nil)
        }
    }
  }

  init() throws {
    database = try LensDatabase.makeTemporary()
    try database.write { [users, activityID, refreshID] db in
      try CollectionStore.createCollection(id: users, name: "Users", parentID: nil, inSpace: Space.defaultID, db: db)
      for (id, name, method, url) in [
        (activityID, "Activity", "GET", "https://api.example.com/activities"),
        (refreshID, "Refresh", "POST", "https://auth.example.com/refresh?client=lens"),
      ] {
        try SavedRequest.insert {
          SavedRequest(
            id: id,
            collectionId: users,
            name: name,
            method: method,
            urlString: url,
            headersData: Data("[]".utf8),
            bodyData: nil,
            sortOrder: 0,
            createdAtTimeInterval: 0,
          )
        }
        .execute(db)
      }
      try RequestVariableStore.setCaptures(
        [VariableCapture(id: UUID(), variable: "token", kind: .jsonPath, expression: "$.token")],
        forRequest: refreshID,
        db: db,
      )
      try CollectionRefreshStore.setRequest(refreshID, forCollection: users, db: db)
      try RequestVariableStore.set(
        id: UUID(),
        name: "token",
        value: "old",
        isSecret: true,
        inSpace: Space.defaultID,
        environment: nil,
        at: 0,
        db: db,
      )
    }
  }

  private func request() async throws -> ReplayRequest {
    let token = try await database.read { db in
      try RequestVariableStore.values(inSpace: Space.defaultID, environment: nil, db: db)["token"] ?? ""
    }
    var request = try ReplayRequest(
      source: .savedRequest(activityID),
      method: "GET",
      url: #require(URL(string: "https://api.example.com/activities")),
      headers: [("Authorization", "Bearer \(token)")],
      body: nil,
      appliesRules: true,
      timeout: .seconds(5),
    )
    request.rebuilt = { [self] in try? await self.request() }
    return request
  }

  private func send(
    _ request: ReplayRequest,
    store: WorkspaceStoreClient? = nil,
  ) async throws -> (failure: String?, result: SavedRequestRefresh.Result) {
    let plan = try #require(await SavedRequestRefresh.plan(for: request, database: database))
    let result = SavedRequestRefresh.Result()
    let sender = SavedRequestRefresh.sender(
      plan: plan,
      inSpace: Space.defaultID,
      database: database,
      store: store ?? .writing(to: database),
      gate: gate,
      result: result,
      base: { [server] request in
        server.record(
          path: request.url.path,
          authorization: request.headers.first { $0.0 == "Authorization" }?.1,
          id: request.transactionID,
        )
        return nil
      },
      sendRefresh: { [server] refresh, _, id in
        server.record(path: refresh.url?.path ?? "", authorization: nil, id: id)
        return nil
      },
      response: { [server] in server.responses[$0] },
      approve: { [server] host, line in
        server.asked.append("\(host) | \(line)")
        return server.allows
      },
    )
    return await (sender(request), result)
  }

  @Test
  func `a 401 refreshes, asks for the refresh request's other host, and sends the request built again`() async throws {
    let first = try await request()

    let (failure, result) = try await send(first)

    #expect(failure == nil)
    #expect(server.paths == ["/activities", "/refresh", "/activities"])
    #expect(server.asked == ["auth.example.com | POST https://auth.example.com/refresh"])
    let resent = try #require(result.resent)
    #expect(resent.headers.first?.1 == "Bearer fresh")
    #expect(resent.transactionID != first.transactionID)
    #expect(result.refresh?.requestID == refreshID)
    #expect(result.refresh?.resentTransactionID == resent.transactionID)
    #expect(result.refresh?.transactionID != nil)
    #expect(result.refresh?.note == nil)
  }

  @Test
  func `a refresh request on a host the person doesn't allow isn't sent`() async throws {
    server.allows = false

    let (failure, result) = try await send(request())

    #expect(failure == nil)
    #expect(server.paths == ["/activities"])
    #expect(result.resent == nil)
    #expect(result.refresh?.resentTransactionID == nil)
    #expect(result.refresh?.note?.contains("wasn't approved") == true)
  }

  private func addLogin() throws -> UUID {
    let login = UUID()
    try database.write { [users] db in
      try SavedRequest.insert {
        SavedRequest(
          id: login,
          collectionId: users,
          name: "Log In",
          method: "POST",
          urlString: "https://login.example.com/login",
          headersData: Data("[]".utf8),
          bodyData: nil,
          sortOrder: 0,
          createdAtTimeInterval: 0,
        )
      }
      .execute(db)
      try RequestVariableStore.setCaptures(
        [VariableCapture(id: UUID(), variable: "token", kind: .jsonPath, expression: "$.token")],
        forRequest: login,
        db: db,
      )
      try CollectionRefreshStore.setLogin(login, forCollection: users, db: db)
    }
    return login
  }

  @Test
  func `a refresh that brings nothing is followed by the login request, on an answer of its own`() async throws {
    let login = try addLogin()
    server.refreshFails = true

    let (failure, result) = try await send(request())

    #expect(failure == nil)
    #expect(server.paths == ["/activities", "/refresh", "/login", "/activities"])
    #expect(server.asked == [
      "auth.example.com | POST https://auth.example.com/refresh",
      "login.example.com | POST https://login.example.com/login",
    ])
    #expect(result.refresh?.login?.requestID == login)
    #expect(result.refresh?.login?.transactionID != nil)
    #expect(result.refresh?.resentTransactionID == result.resent?.transactionID)
    #expect(result.refresh?.note == nil)
  }

  @Test
  func `a login request that is gone is named in the note`() async throws {
    let login = try addLogin()
    server.refreshFails = true
    let first = try await request()
    let plan = try #require(await SavedRequestRefresh.plan(for: first, database: database))
    #expect(plan.source == .request(
      id: refreshID,
      name: "Refresh",
      login: .init(requestID: login, requestName: "Log In"),
    ))
    try await database.write { db in try SavedRequest.find(login).delete().execute(db) }
    let result = SavedRequestRefresh.Result()
    let sender = SavedRequestRefresh.sender(
      plan: plan,
      inSpace: Space.defaultID,
      database: database,
      store: .writing(to: database),
      gate: gate,
      result: result,
      base: { [server] request in
        server.record(path: request.url.path, authorization: nil, id: request.transactionID)
        return nil
      },
      sendRefresh: { [server] refresh, _, id in
        server.record(path: refresh.url?.path ?? "", authorization: nil, id: id)
        return nil
      },
      response: { [server] in server.responses[$0] },
      approve: { _, _ in true },
    )

    _ = await sender(first)

    #expect(server.paths == ["/activities", "/refresh"])
    #expect(result.refresh?.login == .init(requestID: login, transactionID: nil))
    #expect(result.refresh?.note == "The login request is no longer in this Space.")
  }

  @Test
  func `a token that couldn't be kept is reported in English`() async throws {
    var refusing = WorkspaceStoreClient.writing(to: database)
    refusing.write = { _ in throw LocaleEcho() }

    let (_, result) = try await send(request(), store: refusing)

    #expect(server.paths == ["/activities", "/refresh"])
    #expect(result.refresh?.note == "The refresh request couldn't be used: en")
  }

  @Test
  func `a request the agent gave its own credential isn't sent again`() async throws {
    var edited = try await request()
    edited.headers = [("Authorization", "Bearer mine")]
    let fixed = edited
    edited.rebuilt = {
      var again = fixed
      again.transactionID = UUID()
      return again
    }

    let (_, result) = try await send(edited)

    #expect(server.paths == ["/activities", "/refresh"])
    #expect(result.resent == nil)
    #expect(result.refresh?.note?.contains("changed nothing") == true)
  }

  @Test
  func `a request the refresh moved to another host asks before it is sent again`() async throws {
    var first = try await request()
    let moved = try #require(URL(string: "https://other.example.com/activities"))
    first.rebuilt = {
      ReplayRequest(
        source: .savedRequest(UUID()),
        method: "GET",
        url: moved,
        headers: [("Authorization", "Bearer fresh")],
        body: nil,
        appliesRules: true,
        timeout: .seconds(5),
      )
    }
    var answers = [true, false]
    let plan = try #require(await SavedRequestRefresh.plan(for: first, database: database))
    let result = SavedRequestRefresh.Result()
    let sender = SavedRequestRefresh.sender(
      plan: plan,
      inSpace: Space.defaultID,
      database: database,
      store: .writing(to: database),
      gate: gate,
      result: result,
      base: { [server] request in
        server.record(path: request.url.path, authorization: nil, id: request.transactionID)
        return nil
      },
      sendRefresh: { [server] refresh, _, id in
        server.record(path: refresh.url?.path ?? "", authorization: nil, id: id)
        return nil
      },
      response: { [server] in server.responses[$0] },
      approve: { [server] host, _ in
        server.asked.append(host)
        return answers.removeFirst()
      },
    )

    _ = await sender(first)

    #expect(server.asked == ["auth.example.com", "other.example.com"])
    #expect(server.paths == ["/activities", "/refresh"])
    #expect(result.resent == nil)
    #expect(result.refresh?.note?.contains("another host") == true)
  }

  private func setOAuth2() throws {
    try database.write { [users] db in
      try CollectionRefreshStore.setRequest(nil, forCollection: users, db: db)
      try RequestAuthStore.setAuth(
        .oauth2(RequestAuth.OAuth2(
          tokenURL: "https://auth.example.com/oauth/token",
          clientID: "lens",
          clientSecret: "secret",
          tokenVariable: "token",
        )),
        forCollection: users,
        db: db,
      )
    }
  }

  @Test
  func `a 401 with OAuth 2.0 asks for the token's host, gets a token and sends the request built again`() async throws {
    try setOAuth2()

    let (failure, result) = try await send(request())

    #expect(failure == nil)
    #expect(server.paths == ["/activities", "/oauth/token", "/activities"])
    #expect(server.asked == ["auth.example.com | POST https://auth.example.com/oauth/token"])
    #expect(result.resent?.headers.first?.1 == "Bearer fresh")
    #expect(result.refresh?.requestID == nil)
    #expect(result.refresh?.transactionID != nil)
    #expect(result.refresh?.resentTransactionID == result.resent?.transactionID)
    #expect(result.refresh?.note == nil)
  }

  @Test
  func `a token request to a host the person doesn't allow isn't sent`() async throws {
    try setOAuth2()
    server.allows = false

    let (failure, result) = try await send(request())

    #expect(failure == nil)
    #expect(server.paths == ["/activities"])
    #expect(result.resent == nil)
    #expect(result.refresh?.note == "The OAuth 2.0 token request's host wasn't approved, so Lens didn't refresh.")
  }

  @Test
  func `a request the agent gave its own Authorization asks for no token`() async throws {
    try setOAuth2()
    var own = try await request()
    own.headers = [("Authorization", "Bearer mine")]

    #expect(await SavedRequestRefresh.plan(for: own, database: database) == nil)
  }

  @Test
  func `a replayed transaction has no refresh request`() async throws {
    let replay = try ReplayRequest(
      source: .transaction(UUID()),
      method: "GET",
      url: #require(URL(string: "https://api.example.com/activities")),
      headers: [],
      body: nil,
      appliesRules: true,
      timeout: .seconds(5),
    )

    #expect(await SavedRequestRefresh.plan(for: replay, database: database) == nil)
  }

  private func request(in environment: UUID) async throws -> ReplayRequest {
    let saved = SavedRequestRecord(
      id: activityID,
      collectionID: users,
      name: "Activity",
      method: "GET",
      url: "https://api.example.com/activities",
      headers: [OrderedHeader(name: "Authorization", value: "Bearer {{token}}")],
    )
    let filled = await SavedRequestVariables.fill(
      saved,
      inSpace: Space.defaultID,
      environment: environment,
      database: database,
    )
    var request = try ReplayRequest(
      source: .savedRequest(activityID),
      method: filled.method,
      url: #require(URL(string: filled.url)),
      headers: filled.headers.map { ($0.name, $0.value) },
      body: nil,
      appliesRules: true,
      timeout: .seconds(5),
    )
    request.environmentID = environment
    request.rebuilt = { [self] in try? await self.request(in: environment) }
    return request
  }

  @Test
  func `a send with an environment fills from it and refreshes into it`() async throws {
    let dev = UUID()
    try await database.write { db in
      try RequestEnvironmentStore.save(id: dev, name: "Dev", inSpace: Space.defaultID, db: db)
      try RequestVariableStore.set(
        id: UUID(),
        name: "token",
        value: "dev-old",
        isSecret: true,
        inSpace: Space.defaultID,
        environment: dev,
        at: 0,
        db: db,
      )
    }
    let first = try await request(in: dev)
    #expect(first.headers.first?.1 == "Bearer dev-old")

    let (failure, result) = try await send(first)

    #expect(failure == nil)
    #expect(server.paths == ["/activities", "/refresh", "/activities"])
    #expect(result.resent?.headers.first?.1 == "Bearer fresh")
    #expect(result.resent?.environmentID == dev)
    let tokens = try await database.read { db in
      try (
        RequestVariableStore.values(inSpace: Space.defaultID, environment: dev, db: db)["token"],
        RequestVariableStore.values(inSpace: Space.defaultID, environment: nil, db: db)["token"],
      )
    }
    #expect(tokens.0 == "fresh")
    #expect(tokens.1 == "old")
  }
}

private nonisolated struct LocaleEcho: CatalogError {
  func description(in locale: Locale) -> String {
    locale.identifier
  }
}
