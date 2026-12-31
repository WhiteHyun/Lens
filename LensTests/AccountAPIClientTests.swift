import Foundation
import Testing
@testable import Lens

struct AccountAPIClientTests {
  @Test
  func `server errors preserve response message`() async throws {
    let recorder = AccountAPIRecorder(responses: [
      response("""
        {
          "message": "Account is being deleted"
        }
        """, statusCode: 409)
    ])
    let client = try makeClient(recorder: recorder)

    await #expect(throws: AccountAPIError.httpStatus(409, message: "Account is being deleted")) {
      try await client.bootstrapAccount()
    }
  }

  @Test
  func `protected request refreshes once after unauthorized`() async throws {
    let recorder = AccountAPIRecorder(responses: [
      response("{\"code\":\"token_expired\"}", statusCode: 401),
      response("{\"account\":{\"id\":\"account-id\",\"state\":\"active\"}}"),
    ])
    let client = try makeClient(recorder: recorder)

    try await client.bootstrapAccount()

    let first = try await #require(recorder.request(at: 0))
    let second = try await #require(recorder.request(at: 1))
    #expect(first.value(forHTTPHeaderField: "Authorization") == "Bearer access-token")
    #expect(second.value(forHTTPHeaderField: "Authorization") == "Bearer refreshed-token")
  }

  @Test
  func `recent reauthentication response does not refresh the session`() async throws {
    let recorder = AccountAPIRecorder(responses: [
      response("""
        {
          "code": "reauthentication_required",
          "message": "Sign in again before performing this action."
        }
        """, statusCode: 401)
    ])
    var client = try makeClient(recorder: recorder)
    client.authorization = LensAuthorizationClient(
      accessToken: { "access-token" },
      refreshAfterUnauthorized: { _ in
        throw AccountAPIError.invalidResponse
      },
    )

    await #expect(throws: AccountAPIError.reauthenticationRequired) {
      try await client.deleteAccount()
    }

    #expect(await recorder.request(at: 0) != nil)
    #expect(await recorder.request(at: 1) == nil)
  }

  @Test
  func `bootstrap normalizes long instance names`() async throws {
    let recorder = AccountAPIRecorder(responses: [response("{}")])
    var client = try makeClient(recorder: recorder)
    client.instanceName = { String(repeating: "a", count: 253) }

    try await client.bootstrapAccount()

    let request = try await #require(recorder.request(at: 0))
    let bootstrap = try JSONDecoder().decode(AccountBootstrapPayload.self, from: #require(request.httpBody))
    #expect(bootstrap.instanceName.count == 128)
  }

  @Test
  func `account bootstrap sends installation metadata with bearer token`() async throws {
    let recorder = AccountAPIRecorder(responses: [
      response("{\"account\":{\"id\":\"account-id\",\"state\":\"active\"}}")
    ])
    let client = try makeClient(recorder: recorder)

    try await client.bootstrapAccount()

    let request = try await #require(recorder.request(at: 0))
    #expect(request.url?.path == "/v1/account/bootstrap")
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer access-token")
    let body = try #require(request.httpBody)
    let payload = try JSONDecoder().decode(AccountBootstrapPayload.self, from: body)
    #expect(payload == AccountBootstrapPayload(instanceName: "White-MacBook-Pro", appVersion: "1.0.0"))
  }

  @Test
  func `unavailable installation credential prevents a server request`() async throws {
    let recorder = AccountAPIRecorder(responses: [response("{}")])
    var client = try makeClient(recorder: recorder)
    client.installationSecret = { throw AccountAPIError.installationCredentialUnavailable }

    await #expect(throws: AccountAPIError.installationCredentialUnavailable) {
      try await client.bootstrapAccount()
    }

    #expect(await recorder.request(at: 0) == nil)
  }

  @Test
  func `installation secret fails closed when persistence and reread fail`() {
    #expect(throws: AccountAPIError.installationCredentialUnavailable) {
      try AccountInstallation.currentSecret(
        makeSecret: { "generated-secret" },
        loadSecret: { nil },
        saveSecret: { _ in false },
      )
    }
  }

  @Test
  func `account deletion requires confirmation and bearer token`() async throws {
    let recorder = AccountAPIRecorder(responses: [response("", statusCode: 204)])
    let client = try makeClient(recorder: recorder)

    try await client.deleteAccount()

    let request = try await #require(recorder.request(at: 0))
    #expect(request.httpMethod == "POST")
    #expect(request.url?.path == "/v1/account/delete")
    #expect(request.timeoutInterval == 90)
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer access-token")
    let body = try #require(request.httpBody)
    let payload = try JSONDecoder().decode(DeleteAccountPayload.self, from: body)
    #expect(payload.confirmation == "DELETE")
  }

  @Test
  func `installation id creation is stable under concurrent first access`() async throws {
    let suiteName = "AccountInstallationTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defaults.removePersistentDomain(forName: suiteName)
    let defaultsBox = UserDefaultsBox(defaults)
    let factory = AccountInstallationIDFactory()

    let ids = await withTaskGroup(of: String.self) { group in
      for _ in 0 ..< 20 {
        group.addTask {
          AccountInstallation.currentID(defaults: defaultsBox.defaults) {
            factory.makeID()
          }
        }
      }

      var ids = [String]()
      for await id in group {
        ids.append(id)
      }
      return ids
    }

    #expect(Set(ids) == ["install-1"])
    #expect(factory.createdIDCount == 1)

    defaults.removePersistentDomain(forName: suiteName)
  }

  @Test
  func `packaged base URL ignores environment override when overrides are disabled`() throws {
    let overrideURL = try #require(URL(string: "https://malicious.example"))
    let productionURL = try #require(URL(string: "https://api.lens.whitehyun.com"))

    let baseURL = AccountAPIEnvironment.baseURL(
      environment: ["LENS_LICENSE_API_BASE_URL": overrideURL.absoluteString],
      infoDictionary: ["LensAPIBaseURL": productionURL.absoluteString],
      allowsOverride: false,
    )

    #expect(baseURL == productionURL)
  }

  @Test
  func `debug base URL can use environment override when explicitly enabled`() throws {
    let overrideURL = try #require(URL(string: "https://license.local"))

    let baseURL = AccountAPIEnvironment.baseURL(
      environment: ["LENS_LICENSE_API_BASE_URL": overrideURL.absoluteString],
      infoDictionary: ["LensAPIBaseURL": "https://api-dev.lens.whitehyun.com"],
      allowsOverride: true,
    )

    #expect(baseURL == overrideURL)
  }

  @Test(arguments: ["https://api-dev.lens.whitehyun.com", "https://api.lens.whitehyun.com"])
  func `API environment comes from the built app`(origin: String) {
    let baseURL = AccountAPIEnvironment.baseURL(
      environment: [:],
      infoDictionary: ["LensAPIBaseURL": origin],
      allowsOverride: true,
    )

    #expect(baseURL?.absoluteString == origin)
  }

  @Test(arguments: [
    "",
    "$(LENS_LICENSE_API_BASE_URL)",
    "http://api.example.com",
    "https://user:password@api.example.com",
    "https://api.example.com?token=value",
    "https://api.example.com#fragment",
    "https://project.supabase.co/functions/v1",
    "https://api.example.com:70000",
  ])
  func `invalid API configuration never falls back to production`(origin: String) {
    #expect(AccountAPIEnvironment.baseURL(
      environment: [:],
      infoDictionary: ["LensAPIBaseURL": origin],
      allowsOverride: false,
    ) == nil)
  }

  @Test
  func `missing API configuration fails before sending a request`() async throws {
    let recorder = AccountAPIRecorder(responses: [response("{}")])
    var client = try makeClient(recorder: recorder)
    client.baseURL = AccountAPIEnvironment.baseURL(
      environment: [:],
      infoDictionary: [:],
      allowsOverride: true,
    )

    await #expect(throws: AccountAPIError.invalidBaseURL) {
      try await client.bootstrapAccount()
    }
    #expect(await recorder.request(at: 0) == nil)
  }

  @Test
  func `local development gateway is allowed`() {
    #expect(AccountAPIEnvironment.baseURL(
      environment: [:],
      infoDictionary: ["LensAPIBaseURL": "http://127.0.0.1:8787/"],
      allowsOverride: false,
    )?.absoluteString == "http://127.0.0.1:8787")
  }
}

private actor AccountAPIRecorder {
  private var requests: [URLRequest] = []
  private var responses: [AccountHTTPResponse]

  init(responses: [AccountHTTPResponse]) {
    self.responses = responses
  }

  func data(for request: URLRequest) throws -> AccountHTTPResponse {
    requests.append(request)
    return responses.removeFirst()
  }

  func request(at index: Int) -> URLRequest? {
    guard requests.indices.contains(index) else { return nil }
    return requests[index]
  }
}

private nonisolated struct AccountBootstrapPayload: nonisolated Decodable, nonisolated Equatable {
  var instanceName: String
  var appVersion: String
}

private nonisolated struct DeleteAccountPayload: nonisolated Decodable {
  var confirmation: String
}

private func makeClient(recorder: AccountAPIRecorder) throws -> AccountAPIClient {
  AccountAPIClient(
    baseURL: URL(string: "https://license.example"),
    httpClient: AccountHTTPClient { request in
      try await recorder.data(for: request)
    },
    installationID: { "install-123" },
    installationSecret: { "secret-123" },
    instanceName: { "White-MacBook-Pro" },
    appVersion: { "1.0.0" },
    authorization: LensAuthorizationClient(
      accessToken: { "access-token" },
      refreshAfterUnauthorized: { token in
        #expect(token == "access-token")
        return "refreshed-token"
      },
    ),
  )
}

private func response(_ json: String, statusCode: Int = 200) -> AccountHTTPResponse {
  AccountHTTPResponse(data: Data(json.utf8), statusCode: statusCode)
}

// swiftlint:disable:next no_unchecked_sendable
private final class AccountInstallationIDFactory: @unchecked Sendable {
  private let lock: NSLock = .init()
  private var count = 0

  var createdIDCount: Int {
    lock.withLock {
      count
    }
  }

  func makeID() -> String {
    lock.withLock {
      count += 1
      return "install-\(count)"
    }
  }
}

// swiftlint:disable:next no_unchecked_sendable
private final class UserDefaultsBox: @unchecked Sendable {
  let defaults: UserDefaults

  init(_ defaults: UserDefaults) {
    self.defaults = defaults
  }
}
