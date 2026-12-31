import ComposableArchitecture
import Foundation
import LensDatabase
import LensFoundation
import ProxyEngine
import RequestSenderClient
import SQLiteData
import Testing
import WorkspaceStoreClient
@testable import OAuthTokenFeature

@MainActor
struct OAuthTokenTests {
  private typealias Asked = OAuthToken.State.Asked

  private let database: any DatabaseWriter
  private let asked: Asked = .init(
    setting: .init(tokenURL: "https://auth.acme.test/token", clientID: "lens"),
    spaceID: Space.defaultID,
  )

  init() throws {
    database = try LensDatabase.makeTemporary()
  }

  private func makeStore(
    _ sender: RequestSenderClient,
    clock: TestClock<Duration> = .init(),
    logIn: @escaping @Sendable (URL, OAuth2Redirect, @escaping @Sendable (String) -> Bool) async throws -> String
      = { _, _, _ in throw CancellationError() },
  ) -> TestStoreOf<OAuthToken> {
    TestStore(initialState: OAuthToken.State()) {
      OAuthToken()
    } withDependencies: {
      $0.continuousClock = clock
      $0.date.now = Date(timeIntervalSinceReferenceDate: 100)
      $0.defaultDatabase = database
      $0.oauthBrowser.logIn = logIn
      $0.requestSender = sender
      $0.uuid = .incrementing
      $0.withRandomNumberGenerator = .init(SystemRandomNumberGenerator())
      $0[WorkspaceStoreClient.self] = .writing(to: database)
    }
  }

  private func answering(_ body: String, status: Int = 200) -> RequestSenderClient {
    RequestSenderClient(
      send: { _, _, _ in nil },
      response: { _ in CapturedResponse(statusCode: status, headers: [], body: Data(body.utf8)) },
      cancel: { _ in },
    )
  }

  private var silent: RequestSenderClient {
    RequestSenderClient(
      send: { _, _, _ in
        try? await Task.sleep(for: .seconds(60))
        return nil
      },
      response: { _ in CapturedResponse(statusCode: 200, headers: [], body: Data(#"{"access_token":"late"}"#.utf8)) },
      cancel: { _ in },
    )
  }

  private func token() throws -> String? {
    try database.read { db in
      try RequestVariableStore.values(inSpace: Space.defaultID, environment: nil, db: db)["access_token"]
    }
  }

  @Test
  func `Get Token asks once and keeps the token`() async throws {
    let store = makeStore(answering(#"{"access_token":"abc"}"#))

    await store.send(.getTokenButtonTapped(asked)) {
      $0.asked = asked
      $0.transactionID = UUID(0)
    }
    #expect(store.state.phase(of: asked) == .asking)
    await store.send(.getTokenButtonTapped(asked))
    await store.receive(\.finished) { $0.transactionID = nil }

    #expect(store.state.phase(of: asked) == .idle)
    #expect(try token() == "abc")
  }

  @Test
  func `a refusal stays under the setting it was for until it is asked again`() async throws {
    let store = makeStore(answering(#"{"error_description":"Unknown client"}"#, status: 401))

    await store.send(.getTokenButtonTapped(asked)) {
      $0.asked = asked
      $0.transactionID = UUID(0)
    }
    await store.receive(\.finished) {
      $0.transactionID = nil
      $0.failure = "Unknown client"
    }
    #expect(store.state.phase(of: asked) == .failed("Unknown client"))
    #expect(try token() == nil)

    var other = asked
    other.setting.clientID = "lens-2"
    #expect(store.state.phase(of: other) == .idle)

    await store.send(.getTokenButtonTapped(asked)) {
      $0.transactionID = UUID(2)
      $0.failure = nil
    }
    await store.receive(\.finished) {
      $0.transactionID = nil
      $0.failure = "Unknown client"
    }
  }

  @Test
  func `Cancel stops the request, and nothing comes of it`() async throws {
    let store = makeStore(silent)

    await store.send(.getTokenButtonTapped(asked)) {
      $0.asked = asked
      $0.transactionID = UUID(0)
    }
    await store.send(.cancelButtonTapped) { $0.transactionID = nil }
    #expect(store.state.phase(of: asked) == .idle)
    await store.finish()
    #expect(try token() == nil)
  }

  @Test
  func `a setting asked for while another is under way takes its place`() async throws {
    let store = makeStore(silent)
    store.exhaustivity = .off
    var other = asked
    other.setting.clientID = "lens-2"

    await store.send(.getTokenButtonTapped(asked))
    await store.send(.getTokenButtonTapped(other))
    #expect(store.state.phase(of: asked) == .idle)
    #expect(store.state.phase(of: other) == .asking)
    await store.send(.cancelButtonTapped)
    await store.finish()
    #expect(try token() == nil)
  }

  private var login: Asked {
    Asked(
      setting: .init(
        grant: .authorizationCode,
        authURL: "https://auth.acme.test/authorize",
        tokenURL: "https://auth.acme.test/token",
        clientID: "lens",
      ),
      spaceID: Space.defaultID,
    )
  }

  private nonisolated static func state(of page: URL) -> String {
    URLComponents(url: page, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "state" }?.value ?? ""
  }

  @Test
  func `the browser logs in first, then the token is asked for`() async throws {
    let login = login
    let store = makeStore(answering(#"{"access_token":"abc","refresh_token":"r"}"#)) { page, redirect, accepts in
      #expect(page.host == "auth.acme.test")
      #expect(redirect == OAuth2Redirect(RequestAuth.OAuth2.defaultRedirectURL))
      #expect(!accepts("code=c0de&state=other"))
      let answer = "code=c0de&state=\(Self.state(of: page))"
      #expect(accepts(answer))
      return answer
    }

    await store.send(.getTokenButtonTapped(login)) {
      $0.asked = login
      $0.transactionID = UUID(0)
      $0.isLoggingIn = true
    }
    #expect(store.state.phase(of: login) == .loggingIn)
    await store.receive(\.browserCameBack) { $0.isLoggingIn = false }
    #expect(store.state.phase(of: login) == .asking)
    await store.receive(\.finished) { $0.transactionID = nil }
    #expect(try token() == "abc")
  }

  @Test(.timeLimit(.minutes(1)))
  func `a login nobody finishes ends after five minutes`() async throws {
    let clock = TestClock()
    let login = login
    let store = makeStore(silent, clock: clock) { _, _, _ in
      try await Task.never()
      return ""
    }
    await store.send(.getTokenButtonTapped(login)) {
      $0.asked = login
      $0.transactionID = UUID(0)
      $0.isLoggingIn = true
    }
    while await (try? clock.checkSuspension()) != nil {
      try await Task.sleep(for: .milliseconds(5))
    }
    await clock.advance(by: .seconds(299))
    #expect(store.state.phase(of: login) == .loggingIn)
    await clock.advance(by: .seconds(1))
    await store.receive(\.finished) {
      $0.transactionID = nil
      $0.isLoggingIn = false
      $0.failure = OAuth2TokenError.timedOut.localizedDescription
    }
    #expect(try token() == nil)
  }

  @Test
  func `Cancel gives the login up, and it can be started again`() async throws {
    let login = login
    let given = LockIsolated(0)
    let store = makeStore(silent) { _, _, _ in
      defer { given.withValue { $0 += 1 } }
      try await Task.never()
      return ""
    }
    await store.send(.getTokenButtonTapped(login)) {
      $0.asked = login
      $0.transactionID = UUID(0)
      $0.isLoggingIn = true
    }
    await store.send(.cancelButtonTapped) {
      $0.transactionID = nil
      $0.isLoggingIn = false
    }
    #expect(store.state.phase(of: login) == .idle)
    await store.finish()
    await store.send(.getTokenButtonTapped(login)) {
      $0.transactionID = UUID(1)
      $0.isLoggingIn = true
    }
    await store.send(.cancelButtonTapped) {
      $0.transactionID = nil
      $0.isLoggingIn = false
    }
    await store.finish()
    #expect(try token() == nil)
  }
}
