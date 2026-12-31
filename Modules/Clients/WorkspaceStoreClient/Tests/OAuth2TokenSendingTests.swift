import Foundation
import LensDatabase
import LensFoundation
import ProxyEngine
import SQLiteData
import Synchronization
import Testing
import WorkspaceStoreClient

struct OAuth2TokenSendingTests {
  private let database: any DatabaseWriter
  private let store: WorkspaceStoreClient
  private let gate: RefreshGate = .init()
  private let server: Server = .init()
  private let orders: UUID = .init()
  private let listID: UUID
  private let setting: RequestAuth.OAuth2 = .init(
    tokenURL: "https://auth.acme.test/token",
    clientID: "lens",
    clientSecret: "{{secret}}",
    clientAuthentication: .body,
  )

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
      var refreshToken: String?
      var refuses = false
    }

    private let state: Mutex = .init(State())

    var sent: [Sent] {
      state.withLock(\.sent)
    }

    func hand(out token: String) {
      state.withLock { $0.token = token }
    }

    func hand(outRefresh token: String?) {
      state.withLock { $0.refreshToken = token }
    }

    func refuse() {
      state.withLock { $0.refuses = true }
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
        state.responses[id] =
          if path == "/token" {
            state.refuses
              ? CapturedResponse(
                statusCode: 401,
                headers: [],
                body: Data(#"{"error":"invalid_client","error_description":"Unknown client"}"#.utf8),
              )
              : Self.token(state, for: request)
          } else {
            CapturedResponse(statusCode: authorization == "Bearer \(state.token)" ? 200 : 401, headers: [], body: nil)
          }
        return nil
      }
    }

    private static func token(_ state: State, for request: RepeatableRequest) -> CapturedResponse {
      let form = request.body.map { String(decoding: $0, as: UTF8.self) } ?? ""
      if form.contains("grant_type=refresh_token"), !form.contains("refresh_token=\(state.refreshToken ?? "none")&") {
        return CapturedResponse(statusCode: 400, headers: [], body: Data(#"{"error":"invalid_grant"}"#.utf8))
      }
      let refresh = state.refreshToken.map { #","refresh_token":"\#($0)""# } ?? ""
      return CapturedResponse(
        statusCode: 200,
        headers: [],
        body: Data(#"{"access_token":"\#(state.token)"\#(refresh)}"#.utf8),
      )
    }

    func response(_ id: UUID) -> CapturedResponse? {
      state.withLock { $0.responses[id] }
    }
  }

  init() throws {
    database = try LensDatabase.makeTemporary()
    store = .writing(to: database)
    let listID = UUID()
    self.listID = listID
    try database.write { [orders, setting] db in
      try CollectionStore.createCollection(id: orders, name: "Orders", parentID: nil, inSpace: Space.defaultID, db: db)
      try RequestAuthStore.setAuth(.oauth2(setting), forCollection: orders, db: db)
      try SavedRequest.insert {
        SavedRequest(
          id: listID,
          collectionId: orders,
          name: "List Orders",
          method: "GET",
          urlString: "https://api.acme.test/orders",
          headersData: Data("[]".utf8),
          bodyData: nil,
          sortOrder: 0,
          createdAtTimeInterval: 0,
        )
      }
      .execute(db)
      try RequestVariableStore.set(
        id: UUID(),
        name: "secret",
        value: "s3cret",
        isSecret: true,
        inSpace: Space.defaultID,
        environment: nil,
        at: 0,
        db: db,
      )
    }
  }

  private func variable(_ name: String, in environment: UUID? = nil) throws -> RequestVariableRecord? {
    try database.read { db in
      try RequestVariableStore.variables(inSpace: Space.defaultID, environment: environment, db: db).first { $0.name == name }
    }
  }

  private func setAuth(_ auth: RequestAuth?) throws {
    try database.write { [orders] db in try RequestAuthStore.setAuth(auth, forCollection: orders, db: db) }
  }

  private func send(as transactionID: UUID = UUID()) async throws -> VariableSend.Outcome {
    let request = try await database.read { [listID] db in
      try RepeatableRequest.saved(#require(try SavedRequest.find(listID).fetchOne(db)), db: db)
    }
    return await store.sendWithVariables(
      request,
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
  func `the first send gets a token and goes out again with it`() async throws {
    let first = UUID()

    let outcome = try await send(as: first)

    let sent = server.sent
    #expect(sent.map(\.path) == ["/orders", "/token", "/orders"])
    #expect(sent.map(\.authorization) == ["Bearer {{access_token}}", nil, "Bearer new"])
    #expect(sent[1].body == "grant_type=client_credentials&client_id=lens&client_secret=s3cret")
    #expect(outcome.refresh == RefreshReport(
      requestID: nil,
      requestName: "OAuth 2.0",
      firstTransactionID: first,
      refreshTransactionID: sent[1].id,
      outcome: .resent,
    ))
    let kept = try #require(try variable("access_token"))
    #expect(kept.value == "new")
    #expect(kept.isSecret)
  }

  @Test
  func `a token that still works isn't asked for again`() async throws {
    _ = try await send()
    let outcome = try await send()
    #expect(server.sent.map(\.path) == ["/orders", "/token", "/orders", "/orders"])
    #expect(outcome.refresh == nil)

    server.hand(out: "newer")
    _ = try await send()
    #expect(server.sent.suffix(3).map(\.path) == ["/orders", "/token", "/orders"])
    #expect(try variable("access_token")?.value == "newer")
  }

  @Test
  func `a refused token request says why, and the request isn't sent again`() async throws {
    server.refuse()
    let outcome = try await send()
    #expect(server.sent.map(\.path) == ["/orders", "/token"])
    #expect(outcome.refresh?.outcome == .failed("Unknown client"))
    #expect(try variable("access_token") == nil)
  }

  @Test
  func `a refresh request the collection names goes first`() async throws {
    let refresh = UUID()
    try await database.write { [orders] db in
      try SavedRequest.insert {
        SavedRequest(
          id: refresh,
          collectionId: orders,
          name: "Refresh",
          method: "POST",
          urlString: "https://auth.acme.test/refresh",
          headersData: Data("[]".utf8),
          bodyData: nil,
          sortOrder: 1,
          createdAtTimeInterval: 0,
        )
      }
      .execute(db)
      try CollectionRefreshStore.setRequest(refresh, forCollection: orders, db: db)
    }
    let outcome = try await send()
    #expect(server.sent.map(\.path) == ["/orders", "/refresh"])
    #expect(outcome.refresh?.requestID == refresh)
  }

  @Test
  func `a request that goes with another setting, or an unfinished one, gets no token`() async throws {
    try setAuth(.bearer(token: "{{access_token}}"))
    #expect(try await send().refresh == nil)
    try setAuth(.oauth2(.init(tokenURL: "https://auth.acme.test/token")))
    #expect(try await send().refresh == nil)
    #expect(server.sent.map(\.path) == ["/orders", "/orders"])
  }

  @Test
  func `a request that writes its own Authorization gets no token, also with a setting of its own`() async throws {
    let own = try JSONEncoder().encode([OrderedRequestHeader(name: "Authorization", value: "Bearer mine")])
    try await database.write { [orders, listID, setting] db in
      try RequestAuthStore.setAuth(nil, forCollection: orders, db: db)
      try RequestAuthStore.setAuth(.oauth2(setting), forRequest: listID, db: db)
      try SavedRequest.find(listID)
        .update { $0.headersData = own }
        .execute(db)
    }
    #expect(try await send().refresh == nil)
    #expect(server.sent.map(\.authorization) == ["Bearer mine"])
  }

  @Test
  func `requests that get a 401 together ask for one token`() async throws {
    async let one = send()
    async let two = send()
    async let three = send()
    let outcomes = try await [one, two, three]
    #expect(server.sent.count(where: { $0.path == "/token" }) == 1)
    #expect(outcomes.allSatisfy { $0.refresh == nil || $0.refresh?.outcome == .resent })
    #expect(server.sent.last { $0.path == "/orders" }?.authorization == "Bearer new")
  }

  @Test
  func `the token goes in the environment the request was sent with`() async throws {
    let dev = UUID()
    try await database.write { db in
      try RequestEnvironmentStore.save(id: dev, name: "Dev", inSpace: Space.defaultID, db: db)
      _ = try WorkspaceWrites.apply(.selectEnvironment(id: dev, spaceID: Space.defaultID), db: db)
    }
    _ = try await send()
    #expect(try variable("access_token", in: dev)?.value == "new")
    #expect(try variable("access_token") == nil)
  }

  private func getToken(
    _ setting: RequestAuth.OAuth2,
    failure: String? = nil,
    logIn: (OAuth2Authorization) async throws -> String = { _ in throw CancellationError() },
  ) async throws {
    try await store.getToken(
      setting,
      transactionID: UUID(),
      inSpace: Space.defaultID,
      database: database,
      at: { 1 },
      newID: { UUID() },
      random: { Data(repeating: 0, count: $0) },
      logIn: logIn,
      send: { [server] in failure ?? server.send($0, $1) },
      response: { [server] in server.response($0) },
    )
  }

  @Test
  func `Get Token keeps the token in the setting's variable`() async throws {
    var setting = setting
    setting.tokenVariable = "orders_token"
    try await getToken(setting)
    #expect(try variable("orders_token")?.value == "new")
    #expect(try variable("orders_token")?.isSecret == true)

    server.hand(out: "newer")
    try await getToken(setting)
    #expect(try variable("orders_token")?.value == "newer")
  }

  @Test
  func `Get Token says why there is no token, and leaves the one there is`() async throws {
    try await getToken(setting)
    let unsent = await #expect(throws: (any Error).self) { try await getToken(setting, failure: "The proxy isn’t running.") }
    #expect(unsent?.localizedDescription == "The proxy isn’t running.")

    server.refuse()
    await #expect(throws: OAuth2TokenError.refused("Unknown client")) { try await getToken(setting) }
    #expect(try variable("access_token")?.value == "new")
  }

  private var login: RequestAuth.OAuth2 {
    RequestAuth.OAuth2(
      grant: .authorizationCode,
      authURL: "https://auth.acme.test/authorize",
      tokenURL: "https://auth.acme.test/token",
      redirectURL: "http://127.0.0.1:8080/callback",
      clientID: "lens",
    )
  }

  private func comeBack(_ login: OAuth2Authorization) -> String {
    let state = URLComponents(url: login.url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "state" }?.value
    return "code=c0de&state=\(state ?? "")"
  }

  @Test
  func `a login's code brings the token and what renews it`() async throws {
    server.hand(outRefresh: "r1")
    try await getToken(login, logIn: comeBack)

    #expect(server.sent.map(\.path) == ["/token"])
    #expect(server.sent.first?.body?.hasPrefix("grant_type=authorization_code&code=c0de&") == true)
    #expect(try variable("access_token")?.value == "new")
    let refresh = try #require(try variable("access_token_refresh"))
    #expect(refresh.value == "r1")
    #expect(refresh.isSecret)
  }

  @Test
  func `a login that ends without a code sends nothing`() async throws {
    await #expect(throws: OAuth2TokenError.timedOut) {
      try await getToken(login) { _ in throw OAuth2TokenError.timedOut }
    }
    await #expect(throws: OAuth2TokenError.refused("access_denied")) {
      try await getToken(login) { login in comeBack(login).replacing("code=c0de", with: "error=access_denied") }
    }
    #expect(server.sent.isEmpty)
    #expect(try variable("access_token") == nil)
  }

  @Test
  func `a 401 renews the token of a login with its refresh token, and keeps the one the server changes it to`() async throws {
    try setAuth(.oauth2(login))
    server.hand(outRefresh: "r1")
    try await getToken(login, logIn: comeBack)

    server.hand(out: "newer")
    let outcome = try await send()
    #expect(outcome.refresh?.outcome == .resent)
    #expect(server.sent.map(\.path) == ["/token", "/orders", "/token", "/orders"])
    #expect(server.sent[2].body == "grant_type=refresh_token&refresh_token=r1&client_id=lens")
    #expect(try variable("access_token")?.value == "newer")
    #expect(try variable("access_token_refresh")?.value == "r1")

    server.hand(outRefresh: "r2")
    server.hand(out: "newest")
    let ended = try await send()
    #expect(ended.refresh?.outcome == .failed(OAuth2TokenError.loginNeeded.localizedDescription))
    #expect(try variable("access_token")?.value == "newer")
  }

  @Test
  func `without a refresh token a 401 asks for a login, and sends nothing for it`() async throws {
    try setAuth(.oauth2(login))
    let outcome = try await send()
    #expect(outcome.refresh?.outcome == .failed(OAuth2TokenError.loginNeeded.localizedDescription))
    #expect(outcome.refresh?.refreshTransactionID == nil)
    #expect(server.sent.map(\.path) == ["/orders"])
  }

  @Test
  func `a login whose token can't be renewed leaves no refresh token of the one before it`() async throws {
    try setAuth(.oauth2(login))
    server.hand(outRefresh: "r1")
    try await getToken(login, logIn: comeBack)

    server.hand(outRefresh: nil)
    server.hand(out: "another person's")
    try await getToken(login, logIn: comeBack)
    #expect(try variable("access_token")?.value == "another person's")
    #expect(try variable("access_token_refresh")?.value.isEmpty != false)

    server.hand(out: "newer")
    #expect(try await send().refresh?.outcome == .failed(OAuth2TokenError.loginNeeded.localizedDescription))
  }
}
