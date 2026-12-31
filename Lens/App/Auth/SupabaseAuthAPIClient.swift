import Foundation

nonisolated struct AuthHTTPResponse: Sendable {
  let data: Data
  let statusCode: Int
}

nonisolated struct AuthHTTPClient: Sendable {
  var data: @Sendable (URLRequest) async throws -> AuthHTTPResponse

  static let live: Self = .init { request in
    let configuration = URLSessionConfiguration.ephemeral
    configuration.connectionProxyDictionary = [:]
    let session = URLSession(configuration: configuration)
    defer { session.finishTasksAndInvalidate() }

    do {
      try Task.checkCancellation()
      let (data, response) = try await session.data(for: request)
      try Task.checkCancellation()
      guard let response = response as? HTTPURLResponse else {
        throw AuthAPIError.network
      }
      return AuthHTTPResponse(data: data, statusCode: response.statusCode)
    } catch {
      if error is CancellationError || Task.isCancelled {
        throw CancellationError()
      }
      throw AuthAPIError.network
    }
  }
}

nonisolated struct SupabaseAuthConfiguration: Equatable, Sendable {
  let baseURL: URL
  let publishableKey: String

  static func resolve(
    environment: [String: String] = ProcessInfo.processInfo.environment,
    infoDictionary: [String: Any] = Bundle.main.infoDictionary ?? [:],
    allowsEnvironmentOverride: Bool = Self.allowsEnvironmentOverride,
  ) throws -> Self {
    let environmentURL = allowsEnvironmentOverride ? environment["LENS_SUPABASE_URL"] : nil
    let environmentKey = allowsEnvironmentOverride ? environment["LENS_SUPABASE_PUBLISHABLE_KEY"] : nil
    let rawURL = environmentURL
      ?? infoDictionary["LensSupabaseURL"] as? String
    let rawKey = environmentKey
      ?? infoDictionary["LensSupabasePublishableKey"] as? String

    guard
      let rawURL = rawURL?.trimmingCharacters(in: .whitespacesAndNewlines),
      let rawKey = rawKey?.trimmingCharacters(in: .whitespacesAndNewlines),
      !rawURL.isEmpty,
      rawKey.count >= 16,
      Self.isPublishableKey(rawKey, allowsLegacyAnon: environmentKey != nil)
    else { throw AuthAPIError.configuration }

    guard
      var components = URLComponents(string: rawURL),
      let scheme = components.scheme?.lowercased(),
      let host = components.host?.lowercased(),
      !host.isEmpty,
      components.user == nil,
      components.password == nil,
      components.query == nil,
      components.fragment == nil,
      components.path.isEmpty || components.path == "/",
      components.port.map({ 1 ... 65535 ~= $0 }) ?? true,
      scheme == "https" || (scheme == "http" && Self.localHosts.contains(Self.unbracketed(host)))
    else { throw AuthAPIError.configuration }

    components.scheme = scheme
    components.host = host
    if (scheme == "https" && components.port == 443) || (scheme == "http" && components.port == 80) {
      components.port = nil
    }
    components.path = ""
    guard let baseURL = components.url else { throw AuthAPIError.configuration }
    return Self(baseURL: baseURL, publishableKey: rawKey)
  }

  private static let localHosts = ["127.0.0.1", "localhost", "::1"]

  private static func unbracketed(_ host: String) -> String {
    guard host.hasPrefix("["), host.hasSuffix("]") else { return host }
    return String(host.dropFirst().dropLast())
  }

  private static func isPublishableKey(_ key: String, allowsLegacyAnon: Bool) -> Bool {
    if key.hasPrefix("sb_publishable_") {
      return true
    }
    guard
      allowsLegacyAnon,
      !key.hasPrefix("sb_secret_"),
      let role = legacyKeyRole(key)
    else { return false }
    return role == "anon"
  }

  private static func legacyKeyRole(_ key: String) -> String? {
    let segments = key.split(separator: ".", omittingEmptySubsequences: false)
    guard segments.count == 3 else { return nil }

    var encodedPayload = String(segments[1])
      .replacingOccurrences(of: "-", with: "+")
      .replacingOccurrences(of: "_", with: "/")
    let remainder = encodedPayload.count % 4
    if remainder != 0 {
      encodedPayload.append(String(repeating: "=", count: 4 - remainder))
    }
    guard
      let data = Data(base64Encoded: encodedPayload),
      let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else { return nil }
    return object["role"] as? String
  }

  private static var allowsEnvironmentOverride: Bool {
    #if DEBUG
    true
    #else
    false
    #endif
  }
}

nonisolated extension AuthAPIClient {
  static var supabase: Self {
    let api = SupabaseAuthAPI(
      configuration: { try SupabaseAuthConfiguration.resolve() },
      httpClient: .live,
      now: Date.init,
    )
    return api.client
  }
}

nonisolated struct SupabaseAuthAPI: Sendable {
  var configuration: @Sendable () throws -> SupabaseAuthConfiguration
  var httpClient: AuthHTTPClient
  var now: @Sendable () -> Date

  var client: AuthAPIClient {
    AuthAPIClient(
      requestEmailOTP: requestEmailOTP,
      requestExistingUserEmailOTP: requestExistingUserEmailOTP,
      verifyEmailOTP: verifyEmailOTP,
      googleOAuthAuthorizationURL: googleOAuthAuthorizationURL,
      exchangeGoogleAuthorizationCode: exchangeGoogleAuthorizationCode,
      refreshSession: refreshSession,
      signOutCurrentSession: signOutCurrentSession,
      signOutAllSessions: signOutAllSessions,
    )
  }

  func requestEmailOTP(_ email: String) async throws {
    try await requestEmailOTP(email, createUser: true)
  }

  func requestExistingUserEmailOTP(_ email: String) async throws {
    try await requestEmailOTP(email, createUser: false)
  }

  private func requestEmailOTP(_ email: String, createUser: Bool) async throws {
    let normalizedEmail = try normalize(email: email)
    let request = try makeRequest(
      path: ["auth", "v1", "otp"],
      body: EmailOTPRequest(email: normalizedEmail, createUser: createUser),
    )
    let response = try await send(request)
    guard 200 ..< 300 ~= response.statusCode else {
      throw mapError(response, operation: .requestOTP)
    }
  }

  func verifyEmailOTP(_ email: String, _ code: String) async throws -> AuthSession {
    let normalizedEmail = try normalize(email: email)
    guard
      code.utf8.count == 6,
      code.utf8.allSatisfy({ 48 ... 57 ~= $0 })
    else { throw AuthAPIError.invalidOTP }

    let request = try makeRequest(
      path: ["auth", "v1", "verify"],
      body: VerifyEmailOTPRequest(email: normalizedEmail, token: code, type: "email"),
    )
    return try await session(from: send(request), operation: .verifyOTP)
  }

  func googleOAuthAuthorizationURL(
    _ codeChallenge: String,
    _ state: String,
  ) throws -> URL {
    guard
      codeChallenge.utf8.count == 43,
      !state.isEmpty,
      state.utf8.count <= 256
    else { throw AuthAPIError.invalidSession }

    let configuration = try configuration()
    var callbackComponents = URLComponents()
    callbackComponents.scheme = "lens"
    callbackComponents.host = "auth"
    callbackComponents.path = "/callback"
    callbackComponents.queryItems = [URLQueryItem(name: "state", value: state)]
    guard let callbackURL = callbackComponents.url else {
      throw AuthAPIError.configuration
    }

    var components = URLComponents(
      url: configuration.baseURL.appending(path: "auth/v1/authorize"),
      resolvingAgainstBaseURL: false,
    )
    components?.queryItems = [
      URLQueryItem(name: "provider", value: "google"),
      URLQueryItem(name: "redirect_to", value: callbackURL.absoluteString),
      URLQueryItem(name: "code_challenge", value: codeChallenge),
      URLQueryItem(name: "code_challenge_method", value: "s256"),
    ]
    guard let authorizationURL = components?.url else {
      throw AuthAPIError.configuration
    }
    return authorizationURL
  }

  func exchangeGoogleAuthorizationCode(
    _ authorizationCode: String,
    _ codeVerifier: String,
  ) async throws -> AuthSession {
    guard
      !authorizationCode.isEmpty,
      authorizationCode.utf8.count <= 4096,
      43 ... 128 ~= codeVerifier.utf8.count
    else { throw AuthAPIError.invalidSession }

    let request = try makeRequest(
      path: ["auth", "v1", "token"],
      queryItems: [URLQueryItem(name: "grant_type", value: "pkce")],
      body: GoogleAuthorizationCodeRequest(
        authorizationCode: authorizationCode,
        codeVerifier: codeVerifier,
      ),
    )
    return try await session(from: send(request), operation: .providerSignIn)
  }

  func refreshSession(_ refreshToken: String) async throws -> AuthSession {
    guard !refreshToken.isEmpty, refreshToken.utf8.count <= 8192 else {
      throw AuthAPIError.invalidSession
    }
    let request = try makeRequest(
      path: ["auth", "v1", "token"],
      queryItems: [URLQueryItem(name: "grant_type", value: "refresh_token")],
      body: RefreshSessionRequest(refreshToken: refreshToken),
    )
    return try await session(from: send(request), operation: .refresh)
  }

  func signOutCurrentSession(_ accessToken: String) async throws {
    try await signOut(accessToken, scope: "local")
  }

  func signOutAllSessions(_ accessToken: String) async throws {
    try await signOut(accessToken, scope: "global")
  }

  private func signOut(_ accessToken: String, scope: String) async throws {
    guard !accessToken.isEmpty, accessToken.utf8.count <= 32768 else {
      throw AuthAPIError.invalidSession
    }
    let request = try makeRequest(
      path: ["auth", "v1", "logout"],
      queryItems: [URLQueryItem(name: "scope", value: scope)],
      authorization: accessToken,
      body: EmptyRequest(),
    )
    let response = try await send(request)
    guard 200 ..< 300 ~= response.statusCode else {
      throw mapError(response, operation: .logout)
    }
  }

  private func session(
    from response: AuthHTTPResponse,
    operation: Operation,
  ) throws -> AuthSession {
    guard 200 ..< 300 ~= response.statusCode else {
      throw mapError(response, operation: operation)
    }

    let payload: SessionResponse
    do {
      payload = try JSONDecoder().decode(SessionResponse.self, from: response.data)
    } catch {
      throw AuthAPIError.invalidSession
    }

    guard
      !payload.accessToken.isEmpty,
      payload.accessToken.utf8.count <= 32768,
      !payload.refreshToken.isEmpty,
      payload.refreshToken.utf8.count <= 8192,
      let responseUserID = UUID(uuidString: payload.user.id)
    else { throw AuthAPIError.invalidSession }

    let claims = try decodeClaims(from: payload.accessToken)
    let currentDate = now()
    let maximumClockSkew: TimeInterval = 5 * 60
    let issuedAt = claims.issuedAt.map { Date(timeIntervalSince1970: TimeInterval($0)) }
    let claimedExpiresAt = Date(timeIntervalSince1970: TimeInterval(claims.expiresAt))
    guard
      claims.audience.contains("authenticated"),
      claims.role == "authenticated",
      let subject = UUID(uuidString: claims.subject),
      subject == responseUserID,
      let sessionID = UUID(uuidString: claims.sessionID),
      claims.issuer == expectedIssuer
    else { throw AuthAPIError.invalidSession }

    let responseSession = AuthSession(
      accessToken: payload.accessToken,
      refreshToken: payload.refreshToken,
      identity: AuthIdentity(userID: subject, sessionID: sessionID),
      expiresAt: claimedExpiresAt,
    )
    if let issuedAt, issuedAt >= claimedExpiresAt {
      throw AuthAPIError.expired
    }
    if
      issuedAt.map({ $0 > currentDate + maximumClockSkew }) == true
      || claims.notBefore.map({ Date(timeIntervalSince1970: TimeInterval($0)) > currentDate + maximumClockSkew })
      == true {
      if operation == .refresh {
        throw AuthRefreshClockSkewError(session: responseSession)
      }
      throw AuthAPIError.clockSkew
    }

    let effectiveExpiresAt: Date
    if claimedExpiresAt > currentDate {
      effectiveExpiresAt = claimedExpiresAt
    } else if let issuedAt, issuedAt < claimedExpiresAt {
      effectiveExpiresAt = currentDate.addingTimeInterval(claimedExpiresAt.timeIntervalSince(issuedAt))
    } else {
      throw AuthAPIError.expired
    }

    return AuthSession(
      accessToken: payload.accessToken,
      refreshToken: payload.refreshToken,
      identity: AuthIdentity(userID: subject, sessionID: sessionID),
      expiresAt: effectiveExpiresAt,
    )
  }

  private func makeRequest(
    method: String = "POST",
    path: [String],
    queryItems: [URLQueryItem] = [],
    authorization: String? = nil,
    body: some Encodable,
  ) throws -> URLRequest {
    let configuration = try configuration()
    let pathURL = path.reduce(configuration.baseURL) { url, component in
      url.appendingPathComponent(component)
    }
    guard var components = URLComponents(url: pathURL, resolvingAgainstBaseURL: false) else {
      throw AuthAPIError.configuration
    }
    components.queryItems = queryItems.isEmpty ? nil : queryItems
    guard let url = components.url else { throw AuthAPIError.configuration }

    var request = URLRequest(url: url)
    request.httpMethod = method
    request.timeoutInterval = 15
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue(configuration.publishableKey, forHTTPHeaderField: "apikey")
    request.setValue("lens-macos-auth-v1", forHTTPHeaderField: "x-client-info")
    if let authorization {
      request.setValue("Bearer \(authorization)", forHTTPHeaderField: "Authorization")
    }
    do {
      request.httpBody = try JSONEncoder().encode(body)
    } catch {
      throw AuthAPIError.invalidSession
    }
    return request
  }

  private func send(_ request: URLRequest) async throws -> AuthHTTPResponse {
    do {
      try Task.checkCancellation()
      let response = try await httpClient.data(request)
      try Task.checkCancellation()
      return response
    } catch {
      if error is CancellationError || Task.isCancelled {
        throw CancellationError()
      }
      if let error = error as? AuthAPIError {
        throw error
      }
      throw AuthAPIError.network
    }
  }

  private func normalize(email: String) throws -> String {
    let normalized = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard
      normalized.utf8.count <= 254,
      let at = normalized.lastIndex(of: "@"),
      at != normalized.startIndex,
      normalized.index(after: at) != normalized.endIndex
    else { throw AuthAPIError.invalidEmail }
    return normalized
  }

  private func decodeClaims(from token: String) throws -> AccessTokenClaims {
    let segments = token.split(separator: ".", omittingEmptySubsequences: false)
    guard segments.count == 3 else { throw AuthAPIError.invalidSession }

    var encodedPayload = String(segments[1])
      .replacingOccurrences(of: "-", with: "+")
      .replacingOccurrences(of: "_", with: "/")
    let remainder = encodedPayload.count % 4
    if remainder != 0 {
      encodedPayload.append(String(repeating: "=", count: 4 - remainder))
    }
    guard let data = Data(base64Encoded: encodedPayload) else {
      throw AuthAPIError.invalidSession
    }
    do {
      return try JSONDecoder().decode(AccessTokenClaims.self, from: data)
    } catch {
      throw AuthAPIError.invalidSession
    }
  }

  private var expectedIssuer: String {
    guard let configuration = try? configuration() else { return "" }
    return configuration.baseURL
      .appendingPathComponent("auth")
      .appendingPathComponent("v1")
      .absoluteString
      .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
  }

  private func mapError(_ response: AuthHTTPResponse, operation: Operation) -> AuthAPIError {
    if response.statusCode == 429 {
      return .rateLimited
    }
    if response.statusCode == 408 || 500 ..< 600 ~= response.statusCode {
      return .network
    }

    let code = (try? JSONDecoder().decode(ErrorResponse.self, from: response.data))?.resolvedCode
    switch code {
    case "email_exists", "identity_already_exists", "user_already_exists":
      return .accountConflict
    case "refresh_token_expired", "session_expired":
      return .expired
    case "refresh_token_already_used", "refresh_token_not_found", "session_not_found", "user_not_found":
      return .revoked
    case "otp_expired":
      return .expired
    default:
      break
    }

    switch operation {
    case .requestOTP:
      return response.statusCode == 400 ? .invalidEmail : .rejected

    case .verifyOTP:
      return response.statusCode == 400 || response.statusCode == 401 ? .invalidOTP : .rejected

    case .providerSignIn:
      return .rejected

    case .refresh, .logout:
      return response.statusCode == 400 || response.statusCode == 401 || response.statusCode == 403
        ? .revoked
        : .rejected
    }
  }

  private enum Operation {
    case requestOTP
    case verifyOTP
    case providerSignIn
    case refresh
    case logout
  }
}

private nonisolated struct EmailOTPRequest: Encodable {
  let email: String
  let createUser: Bool

  enum CodingKeys: String, CodingKey {
    case email
    case createUser = "create_user"
  }
}

private nonisolated struct VerifyEmailOTPRequest: Encodable {
  let email: String
  let token: String
  let type: String
}

private nonisolated struct GoogleAuthorizationCodeRequest: Encodable {
  let authorizationCode: String
  let codeVerifier: String

  enum CodingKeys: String, CodingKey {
    case authorizationCode = "auth_code"
    case codeVerifier = "code_verifier"
  }
}

private nonisolated struct RefreshSessionRequest: Encodable {
  let refreshToken: String

  enum CodingKeys: String, CodingKey {
    case refreshToken = "refresh_token"
  }
}

private nonisolated struct EmptyRequest: Encodable {
}

private nonisolated struct SessionResponse: Decodable {
  let accessToken: String
  let refreshToken: String
  let user: User

  struct User: Decodable {
    let id: String
  }

  enum CodingKeys: String, CodingKey {
    case accessToken = "access_token"
    case refreshToken = "refresh_token"
    case user
  }
}

private nonisolated struct AccessTokenClaims: Decodable {
  let audience: Audience
  let role: String
  let subject: String
  let sessionID: String
  let expiresAt: Int64
  let issuedAt: Int64?
  let notBefore: Int64?
  let issuer: String

  enum CodingKeys: String, CodingKey {
    case audience = "aud"
    case role
    case subject = "sub"
    case sessionID = "session_id"
    case expiresAt = "exp"
    case issuedAt = "iat"
    case notBefore = "nbf"
    case issuer = "iss"
  }
}

private nonisolated enum Audience: Decodable {
  case one(String)
  case many([String])

  init(from decoder: any Decoder) throws {
    let container = try decoder.singleValueContainer()
    if let value = try? container.decode(String.self) {
      self = .one(value)
    } else {
      self = try .many(container.decode([String].self))
    }
  }

  func contains(_ value: String) -> Bool {
    switch self {
    case let .one(audience): audience == value
    case let .many(audiences): audiences.contains(value)
    }
  }
}

private nonisolated struct ErrorResponse: Decodable {
  let errorCode: String?
  let code: String?

  var resolvedCode: String? {
    errorCode ?? code
  }

  enum CodingKeys: String, CodingKey {
    case errorCode = "error_code"
    case code
  }
}
