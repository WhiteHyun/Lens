import Foundation
import Security

nonisolated struct AccountHTTPResponse {
  var data: Data
  var statusCode: Int
}

nonisolated struct AccountHTTPClient {
  var data: @Sendable (URLRequest) async throws -> AccountHTTPResponse

  nonisolated static let live: AccountHTTPClient = .init { request in
    let configuration = URLSessionConfiguration.ephemeral
    configuration.connectionProxyDictionary = [:]
    let session = URLSession(configuration: configuration)
    defer { session.finishTasksAndInvalidate() }

    let (data, response) = try await session.data(for: request)
    guard let httpResponse = response as? HTTPURLResponse else {
      throw AccountAPIError.invalidResponse
    }
    return AccountHTTPResponse(data: data, statusCode: httpResponse.statusCode)
  }
}

nonisolated enum AccountAPIError: nonisolated LocalizedError, nonisolated Equatable {
  case authenticationUnavailable
  case installationCredentialUnavailable
  case reauthenticationRequired
  case invalidBaseURL
  case invalidResponse
  case httpStatus(Int, message: String?)
  case decodingFailed

  var errorDescription: String? {
    switch self {
    case .authenticationUnavailable:
      String(localized: "Sign in to access your Lens account.")
    case .installationCredentialUnavailable:
      String(localized: "Lens could not securely store this installation credential.")
    case .reauthenticationRequired:
      String(localized: "Sign in again before performing this action.")
    case .invalidBaseURL:
      String(localized: "The Lens server URL is invalid.")
    case .invalidResponse:
      String(localized: "The Lens server returned an invalid response.")
    case let .httpStatus(_, message):
      message ?? String(localized: "The Lens server rejected the request.")
    case .decodingFailed:
      String(localized: "The Lens server response could not be read.")
    }
  }
}

nonisolated struct LensAuthorizationClient: Sendable {
  var accessToken: @Sendable () async throws -> String
  var refreshAfterUnauthorized: @Sendable (String) async throws -> String

  nonisolated static let unavailable: LensAuthorizationClient = .init(
    accessToken: { throw AccountAPIError.authenticationUnavailable },
    refreshAfterUnauthorized: { _ in throw AccountAPIError.authenticationUnavailable },
  )
}

nonisolated struct AccountAPIClient {
  var baseURL: URL?
  var httpClient: AccountHTTPClient
  var installationID: @Sendable () -> String
  var installationSecret: @Sendable () throws -> String
  var instanceName: @Sendable () -> String
  var appVersion: @Sendable () -> String
  var authorization: LensAuthorizationClient

  nonisolated init(
    baseURL: URL?,
    httpClient: AccountHTTPClient = .live,
    installationID: @escaping @Sendable () -> String = { AccountInstallation.currentID() },
    installationSecret: @escaping @Sendable () throws -> String = { try AccountInstallation.currentSecret() },
    instanceName: @escaping @Sendable () -> String = AccountInstallation.currentInstanceName,
    appVersion: @escaping @Sendable () -> String = AccountInstallation.currentAppVersion,
    authorization: LensAuthorizationClient = .unavailable,
  ) {
    self.baseURL = baseURL
    self.httpClient = httpClient
    self.installationID = installationID
    self.installationSecret = installationSecret
    self.instanceName = instanceName
    self.appVersion = appVersion
    self.authorization = authorization
  }

  nonisolated static func live(
    authorization: LensAuthorizationClient = .unavailable
  ) -> AccountAPIClient {
    AccountAPIClient(baseURL: AccountAPIEnvironment.baseURL, authorization: authorization)
  }

  nonisolated func bootstrapAccount() async throws {
    let body = AccountBootstrapRequest(
      instanceName: normalizedInstanceName,
      appVersion: appVersion(),
    )
    _ = try await perform(
      method: "POST",
      path: ["v1", "account", "bootstrap"],
      bodyData: jsonEncoder.encode(body),
    )
  }

  nonisolated func deleteAccount() async throws {
    let body = DeleteAccountRequest(confirmation: "DELETE")
    _ = try await perform(
      method: "POST",
      path: ["v1", "account", "delete"],
      bodyData: jsonEncoder.encode(body),
    )
  }

  private nonisolated func perform(
    method: String,
    path: [String],
    bodyData: Data? = nil,
  ) async throws -> AccountHTTPResponse {
    let accessToken = try await authorization.accessToken()
    var request = try makeRequest(
      method: method,
      path: path,
      bodyData: bodyData,
      accessToken: accessToken,
    )
    var response = try await httpClient.data(request)
    var errorResponse = try? jsonDecoder.decode(ErrorResponse.self, from: response.data)
    if
      response.statusCode == 401,
      errorResponse?.code != "reauthentication_required" {
      let refreshedToken = try await authorization.refreshAfterUnauthorized(accessToken)
      request.setValue("Bearer \(refreshedToken)", forHTTPHeaderField: "Authorization")
      response = try await httpClient.data(request)
      errorResponse = try? jsonDecoder.decode(ErrorResponse.self, from: response.data)
    }
    if response.statusCode == 401, errorResponse?.code == "reauthentication_required" {
      throw AccountAPIError.reauthenticationRequired
    }
    guard 200 ..< 300 ~= response.statusCode else {
      throw AccountAPIError.httpStatus(response.statusCode, message: errorResponse?.resolvedMessage)
    }
    return response
  }

  private nonisolated func makeRequest(
    method: String,
    path: [String],
    bodyData: Data?,
    accessToken: String,
  ) throws -> URLRequest {
    var request = try URLRequest(url: makeURL(path: path))
    request.httpMethod = method
    request.timeoutInterval = 90
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    request.setValue(installationID(), forHTTPHeaderField: "X-Lens-Installation-ID")
    try request.setValue(installationSecret(), forHTTPHeaderField: "X-Lens-Installation-Secret")
    request.setValue(appVersion(), forHTTPHeaderField: "X-Lens-App-Version")
    request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")

    if let bodyData {
      request.httpBody = bodyData
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    }

    return request
  }

  private nonisolated func makeURL(path: [String]) throws -> URL {
    guard let baseURL else { throw AccountAPIError.invalidBaseURL }
    return path.reduce(baseURL) { url, component in
      url.appendingPathComponent(component)
    }
  }

  private nonisolated var normalizedInstanceName: String {
    let trimmed = instanceName().trimmingCharacters(in: .whitespacesAndNewlines)
    return String((trimmed.isEmpty ? "Lens Mac" : trimmed).prefix(128))
  }

  private nonisolated var jsonEncoder: JSONEncoder {
    JSONEncoder()
  }

  private nonisolated var jsonDecoder: JSONDecoder {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    return decoder
  }
}

nonisolated enum AccountAPIEnvironment {
  private nonisolated static let overrideKey = "LENS_LICENSE_API_BASE_URL"

  nonisolated static var baseURL: URL? {
    baseURL(
      environment: ProcessInfo.processInfo.environment,
      infoDictionary: Bundle.main.infoDictionary ?? [:],
      allowsOverride: allowsEnvironmentOverride,
    )
  }

  nonisolated static func baseURL(
    environment: [String: String],
    infoDictionary: [String: Any],
    allowsOverride: Bool,
  ) -> URL? {
    let override = allowsOverride ? environment[overrideKey] : nil
    guard
      let rawValue = override ?? infoDictionary["LensAPIBaseURL"] as? String,
      var components = URLComponents(string: rawValue.trimmingCharacters(in: .whitespacesAndNewlines)),
      let scheme = components.scheme?.lowercased(),
      let host = components.host?.lowercased(),
      !host.isEmpty,
      components.user == nil,
      components.password == nil,
      components.query == nil,
      components.fragment == nil,
      components.path.isEmpty || components.path == "/",
      components.port.map({ 1 ... 65535 ~= $0 }) ?? true,
      scheme == "https" || (scheme == "http" && ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host))
    else { return nil }

    components.scheme = scheme
    components.host = host
    components.path = ""
    return components.url
  }

  private nonisolated static var allowsEnvironmentOverride: Bool {
    #if DEBUG
    true
    #else
    false
    #endif
  }
}

nonisolated enum AccountInstallation {
  private nonisolated static let installationIDKey = "licenseInstallationID"
  private nonisolated static let installationSecretAccount = "licenseInstallationSecret"
  private nonisolated static let installationIDQueue: DispatchQueue = .init(
    label: "com.whitehyun.Lens.account-installation-id"
  )
  private nonisolated static let installationSecretQueue: DispatchQueue = .init(
    label: "com.whitehyun.Lens.account-installation-secret"
  )

  nonisolated static func currentID(
    defaults: UserDefaults = .standard,
    makeID: @Sendable () -> String = { UUID().uuidString },
  ) -> String {
    installationIDQueue.sync {
      currentIDUnlocked(defaults: defaults, makeID: makeID)
    }
  }

  nonisolated static func currentSecret(
    makeSecret: @Sendable () -> String = makeInstallationSecret,
    loadSecret: @Sendable () -> String? = loadInstallationSecret,
    saveSecret: @Sendable (String) -> Bool = saveInstallationSecret,
  ) throws -> String {
    try installationSecretQueue.sync {
      try currentSecretUnlocked(
        makeSecret: makeSecret,
        loadSecret: loadSecret,
        saveSecret: saveSecret,
      )
    }
  }

  private nonisolated static func currentIDUnlocked(
    defaults: UserDefaults,
    makeID: () -> String,
  ) -> String {
    if let existing = defaults.string(forKey: installationIDKey), !existing.isEmpty {
      return existing
    }

    let id = makeID()
    defaults.set(id, forKey: installationIDKey)
    return id
  }

  private nonisolated static func currentSecretUnlocked(
    makeSecret: () -> String,
    loadSecret: () -> String?,
    saveSecret: (String) -> Bool,
  ) throws -> String {
    if let secret = loadSecret() {
      return secret
    }

    let secret = makeSecret()
    if saveSecret(secret) {
      return secret
    }
    if let winner = loadSecret() {
      return winner
    }
    throw AccountAPIError.installationCredentialUnavailable
  }

  private nonisolated static func loadInstallationSecret() -> String? {
    var result: CFTypeRef?
    let status = SecItemCopyMatching(keychainQuery(returnData: true) as CFDictionary, &result)
    guard
      status == errSecSuccess,
      let data = result as? Data,
      let secret = String(data: data, encoding: .utf8),
      !secret.isEmpty
    else { return nil }
    return secret
  }

  private nonisolated static func saveInstallationSecret(_ secret: String) -> Bool {
    var attributes = keychainQuery(returnData: false)
    attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    attributes[kSecValueData as String] = Data(secret.utf8)
    return SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess
  }

  private nonisolated static func keychainQuery(returnData: Bool) -> [String: Any] {
    var query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: keychainService,
      kSecAttrAccount as String: installationSecretAccount,
    ]
    if returnData {
      query[kSecReturnData as String] = true
      query[kSecMatchLimit as String] = kSecMatchLimitOne
    }
    return query
  }

  private nonisolated static func makeInstallationSecret() -> String {
    var bytes = [UInt8](repeating: 0, count: 32)
    let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
    guard status == errSecSuccess else {
      return UUID().uuidString + UUID().uuidString
    }
    return Data(bytes).base64EncodedString()
  }

  private nonisolated static var keychainService: String {
    Bundle.main.bundleIdentifier ?? "com.whitehyun.Lens"
  }

  nonisolated static func currentInstanceName() -> String {
    ProcessInfo.processInfo.hostName
  }

  nonisolated static func currentAppVersion() -> String {
    let info = Bundle.main.infoDictionary
    let version = info?["CFBundleShortVersionString"] as? String
    let build = info?["CFBundleVersion"] as? String

    return switch (version, build) {
    case let (version?, build?) where !version.isEmpty && !build.isEmpty:
      "\(version) (\(build))"
    case let (version?, _) where !version.isEmpty:
      version
    case let (_, build?) where !build.isEmpty:
      build
    default:
      "unknown"
    }
  }
}

private nonisolated struct AccountBootstrapRequest: nonisolated Encodable {
  var instanceName: String
  var appVersion: String
}

private nonisolated struct DeleteAccountRequest: nonisolated Encodable {
  var confirmation: String
}

private nonisolated struct ErrorResponse: nonisolated Decodable {
  var code: String?
  var message: String?
  var error: String?

  nonisolated var resolvedMessage: String? {
    message ?? error
  }
}
