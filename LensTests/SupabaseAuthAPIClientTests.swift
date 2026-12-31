import CustomDump
import Foundation
import Testing
@testable import Lens

struct SupabaseAuthAPIClientTests {
  private let now: Date = .init(timeIntervalSince1970: 2_000_000_000)
  private let userID = authAPIUUID(1)
  private let sessionID = authAPIUUID(2)

  @Test
  func `email OTP request normalizes address and uses public auth endpoint`() async throws {
    let recorder = AuthRequestRecorder(responses: [AuthHTTPResponse(data: Data("{}".utf8), statusCode: 200)])
    let api = try makeAPI(recorder: recorder)

    try await api.requestEmailOTP("  Developer+Lens@Example.COM \n")

    let requests = await recorder.requests
    let request = try #require(requests.first)
    #expect(request.url?.absoluteString == "https://project.supabase.co/auth/v1/otp")
    #expect(request.httpMethod == "POST")
    #expect(request.value(forHTTPHeaderField: "apikey") == "sb_publishable_test_value")
    #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
    let body = try requestBody(request)
    #expect(body["email"] as? String == "developer+lens@example.com")
    #expect(body["create_user"] as? Bool == true)
  }

  @Test
  func `reauthentication OTP request does not create an account`() async throws {
    let recorder = AuthRequestRecorder(responses: [AuthHTTPResponse(data: Data("{}".utf8), statusCode: 200)])
    let api = try makeAPI(recorder: recorder)

    try await api.requestExistingUserEmailOTP("developer@example.com")

    let requests = await recorder.requests
    let request = try #require(requests.first)
    let body = try requestBody(request)
    #expect(body["create_user"] as? Bool == false)
  }

  @Test
  func `email OTP verification validates Lens session claims`() async throws {
    let expiresAt = now.addingTimeInterval(3600)
    let accessToken = try makeAccessToken(expiresAt: expiresAt)
    let response = try sessionResponse(
      accessToken: accessToken,
      refreshToken: "refresh-token",
    )
    let recorder = AuthRequestRecorder(responses: [AuthHTTPResponse(data: response, statusCode: 200)])
    let api = try makeAPI(recorder: recorder)

    let session = try await api.verifyEmailOTP("developer@example.com", "123456")

    expectNoDifference(
      session,
      AuthSession(
        accessToken: accessToken,
        refreshToken: "refresh-token",
        identity: AuthIdentity(userID: userID, sessionID: sessionID),
        expiresAt: expiresAt,
      ),
    )
    let requests = await recorder.requests
    let request = try #require(requests.first)
    #expect(request.url?.absoluteString == "https://project.supabase.co/auth/v1/verify")
    let body = try requestBody(request)
    #expect(body["token"] as? String == "123456")
    #expect(body["type"] as? String == "email")
  }

  @Test
  func `Google authorization URL binds callback state and PKCE challenge`() throws {
    let api = try makeAPI(recorder: AuthRequestRecorder(responses: []))
    let challenge = String(repeating: "c", count: 43)

    let url = try api.googleOAuthAuthorizationURL(challenge, "csrf-state")

    let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
    let query = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value) })
    #expect(components.scheme == "https")
    #expect(components.host == "project.supabase.co")
    #expect(components.path == "/auth/v1/authorize")
    #expect(query["provider"] == "google")
    #expect(query["code_challenge"] == challenge)
    #expect(query["code_challenge_method"] == "s256")
    #expect(query["redirect_to"] == "lens://auth/callback?state=csrf-state")
  }

  @Test
  func `Google authorization code exchange uses PKCE without a client secret`() async throws {
    let expiresAt = now.addingTimeInterval(3600)
    let accessToken = try makeAccessToken(expiresAt: expiresAt)
    let response = try sessionResponse(
      accessToken: accessToken,
      refreshToken: "google-refresh-token",
    )
    let recorder = AuthRequestRecorder(responses: [AuthHTTPResponse(data: response, statusCode: 200)])
    let api = try makeAPI(recorder: recorder)
    let verifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"

    let session = try await api.exchangeGoogleAuthorizationCode("one-time-code", verifier)

    expectNoDifference(session.identity, AuthIdentity(userID: userID, sessionID: sessionID))
    let requests = await recorder.requests
    let request = try #require(requests.first)
    #expect(request.url?.absoluteString == "https://project.supabase.co/auth/v1/token?grant_type=pkce")
    #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
    let body = try requestBody(request)
    #expect(body["auth_code"] as? String == "one-time-code")
    #expect(body["code_verifier"] as? String == verifier)
    #expect(body["client_secret"] == nil)
  }

  @Test
  func `fresh session lifetime is anchored to receipt time when the system clock is ahead`() async throws {
    let serverIssuedAt = now.addingTimeInterval(-7200)
    let serverExpiresAt = serverIssuedAt.addingTimeInterval(3600)
    let accessToken = try makeAccessToken(
      issuedAt: serverIssuedAt,
      expiresAt: serverExpiresAt,
    )
    let response = try sessionResponse(
      accessToken: accessToken,
      refreshToken: "rotated-refresh",
    )
    let recorder = AuthRequestRecorder(responses: [AuthHTTPResponse(data: response, statusCode: 200)])
    let api = try makeAPI(recorder: recorder)

    let session = try await api.refreshSession("previous-refresh")

    expectNoDifference(session.refreshToken, "rotated-refresh")
    expectNoDifference(session.expiresAt, now.addingTimeInterval(3600))
  }

  @Test
  func `refresh clock skew carries the rotated session when the system clock is behind`() async throws {
    let serverIssuedAt = now.addingTimeInterval(7200)
    let serverExpiresAt = serverIssuedAt.addingTimeInterval(3600)
    let accessToken = try makeAccessToken(
      issuedAt: serverIssuedAt,
      expiresAt: serverExpiresAt,
    )
    let response = try sessionResponse(
      accessToken: accessToken,
      refreshToken: "rotated-refresh",
    )
    let recorder = AuthRequestRecorder(responses: [AuthHTTPResponse(data: response, statusCode: 200)])
    let api = try makeAPI(recorder: recorder)

    do {
      _ = try await api.refreshSession("previous-refresh")
      Issue.record("Expected refresh clock skew")
    } catch let error as AuthRefreshClockSkewError {
      expectNoDifference(
        error.session,
        AuthSession(
          accessToken: accessToken,
          refreshToken: "rotated-refresh",
          identity: AuthIdentity(userID: userID, sessionID: sessionID),
          expiresAt: serverExpiresAt,
        ),
      )
    } catch {
      Issue.record("Unexpected error: \(error)")
    }
  }

  @Test
  func `session with a nonpositive claimed lifetime is expired`() async throws {
    let accessToken = try makeAccessToken(
      issuedAt: now,
      expiresAt: now.addingTimeInterval(-1),
    )
    let response = try sessionResponse(
      accessToken: accessToken,
      refreshToken: "refresh-token",
    )
    let recorder = AuthRequestRecorder(responses: [AuthHTTPResponse(data: response, statusCode: 200)])
    let api = try makeAPI(recorder: recorder)

    await #expect(throws: AuthAPIError.expired) {
      try await api.refreshSession("previous-refresh")
    }
  }

  @Test
  func `refresh does not preserve a clock-skewed session with a nonpositive lifetime`() async throws {
    let accessToken = try makeAccessToken(
      issuedAt: now.addingTimeInterval(7200),
      expiresAt: now.addingTimeInterval(3600),
    )
    let response = try sessionResponse(
      accessToken: accessToken,
      refreshToken: "rotated-refresh",
    )
    let recorder = AuthRequestRecorder(responses: [AuthHTTPResponse(data: response, statusCode: 200)])
    let api = try makeAPI(recorder: recorder)

    await #expect(throws: AuthAPIError.expired) {
      try await api.refreshSession("previous-refresh")
    }
  }

  @Test
  func `refresh and logout preserve explicit local and global scopes`() async throws {
    let accessToken = try makeAccessToken(expiresAt: now.addingTimeInterval(3600))
    let recorder = try AuthRequestRecorder(responses: [
      AuthHTTPResponse(
        data: sessionResponse(accessToken: accessToken, refreshToken: "rotated-refresh"),
        statusCode: 200,
      ),
      AuthHTTPResponse(data: Data("{}".utf8), statusCode: 204),
      AuthHTTPResponse(data: Data("{}".utf8), statusCode: 204),
    ])
    let api = try makeAPI(recorder: recorder)

    _ = try await api.refreshSession("previous-refresh")
    try await api.signOutCurrentSession(accessToken)
    try await api.signOutAllSessions(accessToken)

    let requests = await recorder.requests
    #expect(requests.count == 3)
    #expect(
      requests[0].url?.absoluteString
        == "https://project.supabase.co/auth/v1/token?grant_type=refresh_token"
    )
    #expect(try requestBody(requests[0])["refresh_token"] as? String == "previous-refresh")
    #expect(requests[1].url?.absoluteString == "https://project.supabase.co/auth/v1/logout?scope=local")
    #expect(requests[1].value(forHTTPHeaderField: "Authorization") == "Bearer \(accessToken)")
    #expect(requests[2].url?.absoluteString == "https://project.supabase.co/auth/v1/logout?scope=global")
    #expect(requests[2].value(forHTTPHeaderField: "Authorization") == "Bearer \(accessToken)")
  }

  @Test
  func `refresh treats service outage as retryable network failure`() async throws {
    let recorder = AuthRequestRecorder(responses: [
      AuthHTTPResponse(data: Data(#"{"code":"service_unavailable"}"#.utf8), statusCode: 503)
    ])
    let api = try makeAPI(recorder: recorder)

    await #expect(throws: AuthAPIError.network) {
      try await api.refreshSession("persisted-refresh")
    }
  }

  @Test
  func `cancelled auth transport preserves task cancellation`() async throws {
    let baseURL = try #require(URL(string: "https://project.supabase.co"))
    let cancellationProbe = AuthCancellationProbe()
    let api = SupabaseAuthAPI(
      configuration: {
        SupabaseAuthConfiguration(
          baseURL: baseURL,
          publishableKey: "sb_publishable_test_value",
        )
      },
      httpClient: AuthHTTPClient(data: { _ in
        try await cancellationProbe.response()
      }),
      now: { now },
    ).client

    let request = Task {
      try await api.requestEmailOTP("developer@example.com")
    }
    await cancellationProbe.waitUntilStarted()
    request.cancel()

    await #expect(throws: CancellationError.self) {
      try await request.value
    }
  }

  @Test
  func `session response from another issuer is rejected`() async throws {
    let accessToken = try makeAccessToken(
      issuer: "https://attacker.example/auth/v1",
      expiresAt: now.addingTimeInterval(3600),
    )
    let recorder = try AuthRequestRecorder(responses: [
      AuthHTTPResponse(
        data: sessionResponse(accessToken: accessToken, refreshToken: "refresh-token"),
        statusCode: 200,
      )
    ])
    let api = try makeAPI(recorder: recorder)

    await #expect(throws: AuthAPIError.invalidSession) {
      try await api.verifyEmailOTP("developer@example.com", "123456")
    }
  }

  @Test
  func `configuration rejects insecure remote origins and secret keys`() throws {
    #expect(throws: AuthAPIError.configuration) {
      try SupabaseAuthConfiguration.resolve(environment: [
        "LENS_SUPABASE_URL": "http://project.supabase.co",
        "LENS_SUPABASE_PUBLISHABLE_KEY": "sb_publishable_test_value",
      ], infoDictionary: [:], allowsEnvironmentOverride: true)
    }
    #expect(throws: AuthAPIError.configuration) {
      try SupabaseAuthConfiguration.resolve(environment: [
        "LENS_SUPABASE_URL": "https://project.supabase.co",
        "LENS_SUPABASE_PUBLISHABLE_KEY": "sb_secret_service_role_value",
      ], infoDictionary: [:], allowsEnvironmentOverride: true)
    }
    let legacyServiceRoleKey = try makeLegacyAPIKey(role: "service_role")
    #expect(throws: AuthAPIError.configuration) {
      try SupabaseAuthConfiguration.resolve(environment: [
        "LENS_SUPABASE_URL": "https://project.supabase.co",
        "LENS_SUPABASE_PUBLISHABLE_KEY": legacyServiceRoleKey,
      ], infoDictionary: [:], allowsEnvironmentOverride: true)
    }
  }

  @Test
  func `configuration rejects credentials query and fragment URL components`() {
    let invalidURLs = [
      "https://user@project.supabase.co",
      "https://project.supabase.co?environment=prod",
      "https://project.supabase.co#environment-prod",
      "https://project.supabase.co:0",
      "https://project.supabase.co:65536",
    ]

    for rawURL in invalidURLs {
      #expect(throws: AuthAPIError.configuration) {
        try SupabaseAuthConfiguration.resolve(environment: [
          "LENS_SUPABASE_URL": rawURL,
          "LENS_SUPABASE_PUBLISHABLE_KEY": "sb_publishable_test_value",
        ], infoDictionary: [:], allowsEnvironmentOverride: true)
      }
    }
  }

  @Test
  func `debug override accepts legacy anon key and canonicalizes origin`() throws {
    let legacyAnonKey = try makeLegacyAPIKey(role: "anon")

    let configuration = try SupabaseAuthConfiguration.resolve(
      environment: [
        "LENS_SUPABASE_URL": "HTTPS://PROJECT.SUPABASE.CO:443/",
        "LENS_SUPABASE_PUBLISHABLE_KEY": legacyAnonKey,
      ],
      infoDictionary: [:],
      allowsEnvironmentOverride: true,
    )

    expectNoDifference(configuration.baseURL.absoluteString, "https://project.supabase.co")
    expectNoDifference(configuration.publishableKey, legacyAnonKey)
  }

  @Test
  func `debug override accepts bracketed IPv6 loopback origin`() throws {
    let configuration = try SupabaseAuthConfiguration.resolve(
      environment: [
        "LENS_SUPABASE_URL": "http://[::1]:54321",
        "LENS_SUPABASE_PUBLISHABLE_KEY": "sb_publishable_test_value",
      ],
      infoDictionary: [:],
      allowsEnvironmentOverride: true,
    )

    expectNoDifference(configuration.baseURL.absoluteString, "http://[::1]:54321")
  }

  @Test
  func `production configuration ignores environment overrides`() throws {
    let configuration = try SupabaseAuthConfiguration.resolve(
      environment: [
        "LENS_SUPABASE_URL": "https://attacker.example",
        "LENS_SUPABASE_PUBLISHABLE_KEY": "sb_publishable_attacker_value",
      ],
      infoDictionary: [
        "LensSupabaseURL": "https://project.supabase.co",
        "LensSupabasePublishableKey": "sb_publishable_packaged_value",
      ],
      allowsEnvironmentOverride: false,
    )

    expectNoDifference(configuration.baseURL.absoluteString, "https://project.supabase.co")
    expectNoDifference(configuration.publishableKey, "sb_publishable_packaged_value")
  }

  @Test
  func `packaged configuration rejects legacy anon key`() throws {
    let legacyAnonKey = try makeLegacyAPIKey(role: "anon")

    #expect(throws: AuthAPIError.configuration) {
      try SupabaseAuthConfiguration.resolve(
        environment: [:],
        infoDictionary: [
          "LensSupabaseURL": "https://project.supabase.co",
          "LensSupabasePublishableKey": legacyAnonKey,
        ],
        allowsEnvironmentOverride: false,
      )
    }
  }

  private func makeAPI(recorder: AuthRequestRecorder) throws -> AuthAPIClient {
    let baseURL = try #require(URL(string: "https://project.supabase.co"))
    let configuration = SupabaseAuthConfiguration(
      baseURL: baseURL,
      publishableKey: "sb_publishable_test_value",
    )
    return SupabaseAuthAPI(
      configuration: { configuration },
      httpClient: AuthHTTPClient(data: { request in
        await recorder.response(for: request)
      }),
      now: { now },
    ).client
  }

  private func makeAccessToken(
    issuer: String = "https://project.supabase.co/auth/v1",
    issuedAt: Date? = nil,
    expiresAt: Date,
  ) throws -> String {
    let header = try base64URL(["alg": "ES256", "typ": "JWT"])
    let payload = try base64URL([
      "aud": "authenticated",
      "role": "authenticated",
      "sub": userID.uuidString.lowercased(),
      "session_id": sessionID.uuidString.lowercased(),
      "iss": issuer,
      "iat": Int((issuedAt ?? now).timeIntervalSince1970),
      "exp": Int(expiresAt.timeIntervalSince1970),
    ])
    return "\(header).\(payload).synthetic-signature"
  }

  private func makeLegacyAPIKey(role: String) throws -> String {
    let header = try base64URL(["alg": "HS256", "typ": "JWT"])
    let payload = try base64URL(["role": role])
    return "\(header).\(payload).synthetic-signature"
  }

  private func sessionResponse(
    accessToken: String,
    refreshToken: String,
  ) throws -> Data {
    try JSONSerialization.data(withJSONObject: [
      "access_token": accessToken,
      "refresh_token": refreshToken,
      "user": ["id": userID.uuidString.lowercased()],
    ])
  }

  private func base64URL(_ object: [String: Any]) throws -> String {
    try JSONSerialization.data(withJSONObject: object)
      .base64EncodedString()
      .replacingOccurrences(of: "+", with: "-")
      .replacingOccurrences(of: "/", with: "_")
      .replacingOccurrences(of: "=", with: "")
  }

  private func requestBody(_ request: URLRequest) throws -> [String: Any] {
    let data = try #require(request.httpBody)
    return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
  }
}

private actor AuthRequestRecorder {
  private(set) var requests: [URLRequest] = []
  private var responses: [AuthHTTPResponse]

  init(responses: [AuthHTTPResponse]) {
    self.responses = responses
  }

  func response(for request: URLRequest) -> AuthHTTPResponse {
    requests.append(request)
    return responses.removeFirst()
  }
}

private actor AuthCancellationProbe {
  private var didStart = false
  private var startedContinuation: CheckedContinuation<Void, Never>?

  func response() async throws -> AuthHTTPResponse {
    didStart = true
    startedContinuation?.resume()
    startedContinuation = nil
    do {
      try await Task.sleep(for: .seconds(60))
      return AuthHTTPResponse(data: Data(), statusCode: 200)
    } catch {
      throw URLError(.cancelled)
    }
  }

  func waitUntilStarted() async {
    guard !didStart else { return }
    await withCheckedContinuation { continuation in
      startedContinuation = continuation
    }
  }
}

private func authAPIUUID(_ value: UInt8) -> UUID {
  UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, value))
}
