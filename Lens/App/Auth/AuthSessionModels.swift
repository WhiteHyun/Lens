import CryptoKit
import Foundation

nonisolated struct AuthIdentity: Equatable, Sendable {
  let userID: UUID
  let sessionID: UUID
}

nonisolated struct AuthSession: Equatable, Sendable {
  let accessToken: String
  let refreshToken: String
  let identity: AuthIdentity
  let expiresAt: Date

  func hasUsableAccessToken(at date: Date, refreshLeeway: TimeInterval) -> Bool {
    expiresAt.timeIntervalSince(date) > refreshLeeway
  }
}

nonisolated struct PersistedAuthSession: Codable, Equatable, Sendable {
  let refreshToken: String
  let userID: UUID
  let sessionID: UUID
  let lastValidatedAt: Date

  var identity: AuthIdentity {
    AuthIdentity(userID: userID, sessionID: sessionID)
  }
}

nonisolated struct OfflineAuthIdentity: Equatable, Sendable {
  let identity: AuthIdentity
  let lastValidatedAt: Date
  let failure: AuthSessionFailure

  init(
    identity: AuthIdentity,
    lastValidatedAt: Date,
    failure: AuthSessionFailure = .network,
  ) {
    self.identity = identity
    self.lastValidatedAt = lastValidatedAt
    self.failure = failure
  }
}

nonisolated enum AuthSessionFailure: String, Error, Equatable, Sendable {
  case accountConflict
  case clockSkew
  case configuration
  case expired
  case invalidCallback
  case invalidCredentials
  case invalidSession
  case keychain
  case network
  case noSession
  case rateLimited
  case revoked
}

nonisolated enum AuthSessionState: Equatable, Sendable {
  case restoring
  case signedOut
  case requestingEmailOTP
  case awaitingEmailOTP
  case verifyingEmailOTP
  case authenticated(AuthIdentity)
  case offline(OfflineAuthIdentity)
  case failed(AuthSessionFailure)

  var isAuthenticated: Bool {
    guard case .authenticated = self else { return false }
    return true
  }

  var canUseOfflineLocalData: Bool {
    guard case .offline = self else { return false }
    return true
  }

  var canAutomaticallyRetryRestore: Bool {
    guard case let .offline(offline) = self else { return false }
    return offline.failure == .network
  }

  var canUseSessionFeatures: Bool {
    isAuthenticated || canUseOfflineLocalData
  }
}

nonisolated enum AuthAPIError: Error, Equatable, Sendable {
  case accountConflict
  case clockSkew
  case configuration
  case expired
  case invalidEmail
  case invalidOTP
  case invalidSession
  case network
  case rateLimited
  case rejected
  case revoked
}

nonisolated enum AuthProviderSignInOutcome: Equatable, Sendable {
  case authenticated
  case cancelled
  case failed
}

nonisolated struct AuthSignOutOutcome: Equatable, Sendable {
  enum Scope: String, Codable, Equatable, Sendable {
    case currentDevice
    case allDevices
  }

  enum LocalCredentialRemoval: Equatable, Sendable {
    case removed
    case pendingCleanup
    case notRemoved
  }

  enum ServerRevocation: Equatable, Sendable {
    case revoked
    case failed
    case notAttemptedWithoutAccessToken
    case notAttemptedLocalFailure
  }

  let scope: Scope
  let localCredentialRemoval: LocalCredentialRemoval
  let serverRevocation: ServerRevocation

  var isComplete: Bool {
    localCredentialRemoval == .removed && serverRevocation == .revoked
  }
}

nonisolated struct PendingAuthSignOut: Codable, Equatable, Sendable {
  var scope: AuthSignOutOutcome.Scope
  let userID: UUID?
  var sessionID: UUID? = nil
  var localCredentialRemovalPending: Bool
  var accountCacheClearPending: Bool
  var serverRevocationPending: Bool
  var deferredServerRevocations: [PendingAuthServerRevocation]? = nil

  var hasPendingLocalCleanup: Bool {
    localCredentialRemovalPending || accountCacheClearPending
  }

  var isComplete: Bool {
    !localCredentialRemovalPending &&
      !accountCacheClearPending &&
      !hasPendingServerRevocation
  }

  var pendingServerRevocations: [PendingAuthServerRevocation] {
    var revocations = deferredServerRevocations ?? []
    if serverRevocationPending {
      revocations.insert(
        PendingAuthServerRevocation(scope: scope, userID: userID, sessionID: sessionID),
        at: 0,
      )
    }
    var merged = [PendingAuthServerRevocation]()
    for revocation in revocations {
      if let index = merged.firstIndex(where: { $0.userID == revocation.userID }) {
        if
          revocation.scope == .allDevices ||
          merged[index].scope == .allDevices ||
          revocation.sessionID != merged[index].sessionID {
          merged[index].scope = .allDevices
          merged[index].sessionID = nil
        }
      } else {
        merged.append(revocation)
      }
    }
    return merged
  }

  var hasPendingServerRevocation: Bool {
    !pendingServerRevocations.isEmpty
  }
}

nonisolated struct PendingAuthServerRevocation: Codable, Equatable, Sendable {
  var scope: AuthSignOutOutcome.Scope
  let userID: UUID?
  var sessionID: UUID? = nil
}

nonisolated enum AuthEmailOTPVerificationOutcome: Equatable, Sendable {
  case authenticated
  case accountMismatch
  case failed
}

nonisolated struct AuthRefreshClockSkewError: Error, Equatable, Sendable {
  let session: AuthSession
}

nonisolated struct AuthAuthorizationCallback: Equatable, Sendable {
  enum Payload: Equatable, Sendable {
    case authorizationCode(code: String, state: String?)
    case providerError(error: String, errorCode: String?, state: String?)
  }

  let payload: Payload
  let fingerprint: String

  static func diagnosticShape(of url: URL) -> String {
    guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
      return "unparseable"
    }

    let queryNames = diagnosticNames(in: components.queryItems)
    let fragmentDescription: String =
      if let fragment = components.fragment {
        if fragment.isEmpty {
          "empty"
        } else {
          diagnosticNames(inPercentEncodedParameters: fragment)
        }
      } else {
        "none"
      }
    return "query=\(queryNames), fragment=\(fragmentDescription)"
  }

  init(url: URL) throws {
    guard
      url.scheme?.lowercased() == "lens",
      url.host?.lowercased() == "auth",
      url.path == "/callback",
      url.user == nil,
      url.password == nil,
      url.port == nil
    else {
      throw AuthCallbackError.unexpectedOrigin
    }
    guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
      throw AuthCallbackError.malformedURL
    }

    let queryItems = components.queryItems ?? []
    let codeItems = queryItems.filter { $0.name == "code" }
    let stateItems = queryItems.filter { $0.name == "state" }
    let errorItems = queryItems.filter { $0.name == "error" }
    let errorCodeItems = queryItems.filter { $0.name == "error_code" }
    let errorDescriptionItems = queryItems.filter { $0.name == "error_description" }
    let fingerprintItems: [URLQueryItem]
    guard
      codeItems.count <= 1,
      stateItems.count <= 1,
      errorItems.count <= 1,
      errorCodeItems.count <= 1,
      errorDescriptionItems.count <= 1
    else {
      throw AuthCallbackError.duplicateParameter
    }

    if let code = codeItems.first?.value, !code.isEmpty, code.utf8.count <= 4096, errorItems.isEmpty {
      guard url.fragment?.isEmpty != false else { throw AuthCallbackError.fragmentNotAllowed }
      payload = .authorizationCode(code: code, state: stateItems.first?.value)
      fingerprintItems = [
        URLQueryItem(name: "code", value: code),
        URLQueryItem(name: "state", value: stateItems.first?.value),
      ]
    } else if let error = errorItems.first?.value, !error.isEmpty, error.utf8.count <= 256, codeItems.isEmpty {
      let errorCode = errorCodeItems.first?.value
      let errorDescription = errorDescriptionItems.first?.value
      guard
        errorCode?.isEmpty != true,
        errorCode?.utf8.count ?? 0 <= 256,
        errorDescription?.utf8.count ?? 0 <= 4096,
        Self.hasValidProviderErrorFragment(
          url.fragment,
          error: error,
          errorCode: errorCode,
          errorDescription: errorDescription,
        )
      else { throw AuthCallbackError.fragmentNotAllowed }
      payload = .providerError(
        error: error,
        errorCode: errorCode,
        state: stateItems.first?.value,
      )
      fingerprintItems = [
        URLQueryItem(name: "error", value: error),
        URLQueryItem(name: "error_code", value: errorCode),
        URLQueryItem(name: "error_description", value: errorDescription),
        URLQueryItem(name: "state", value: stateItems.first?.value),
      ]
    } else if url.fragment != nil {
      throw AuthCallbackError.fragmentNotAllowed
    } else {
      throw AuthCallbackError.missingPayload
    }

    var fingerprintComponents = URLComponents()
    fingerprintComponents.scheme = "lens"
    fingerprintComponents.host = "auth"
    fingerprintComponents.path = "/callback"
    fingerprintComponents.queryItems = fingerprintItems.filter { $0.value != nil }
    guard let canonicalURL = fingerprintComponents.url else {
      throw AuthCallbackError.malformedURL
    }
    fingerprint = SHA256.hash(data: Data(canonicalURL.absoluteString.utf8))
      .map { String(format: "%02x", $0) }
      .joined()
  }

  private static func hasValidProviderErrorFragment(
    _ fragment: String?,
    error: String,
    errorCode: String?,
    errorDescription: String?,
  ) -> Bool {
    guard let fragment else { return true }
    var fragmentComponents = URLComponents()
    fragmentComponents.percentEncodedQuery = fragment
    guard let items = fragmentComponents.queryItems else { return false }
    let allowedNames = Set(["error", "error_code", "error_description", "sb"])
    guard items.allSatisfy({ allowedNames.contains($0.name) }) else { return false }

    func values(named name: String) -> [String] {
      items.filter { $0.name == name }.map { $0.value ?? "" }
    }

    let errors = values(named: "error")
    let errorCodes = values(named: "error_code")
    let errorDescriptions = values(named: "error_description")
    let supabaseMarkers = values(named: "sb")
    guard
      errors.count == 1,
      errors[0] == error,
      errorCodes.count == (errorCode == nil ? 0 : 1),
      errorCodes == (errorCode.map { [$0] } ?? []),
      errorDescriptions.count == (errorDescription == nil ? 0 : 1),
      errorDescriptions == (errorDescription.map { [$0] } ?? []),
      supabaseMarkers.count == 1,
      supabaseMarkers[0].isEmpty
    else { return false }
    return true
  }

  private static func diagnosticNames(in items: [URLQueryItem]?) -> String {
    let knownNames = Set([
      "access_token",
      "code",
      "error",
      "error_code",
      "error_description",
      "expires_in",
      "provider_refresh_token",
      "provider_token",
      "refresh_token",
      "sb",
      "state",
      "token_type",
    ])
    let names = Set((items ?? []).map { knownNames.contains($0.name) ? $0.name : "other" }).sorted()
    return names.isEmpty ? "none" : names.joined(separator: ",")
  }

  private static func diagnosticNames(inPercentEncodedParameters parameters: String) -> String {
    let items = parameters.split(separator: "&").map { parameter in
      let encodedName = parameter.split(separator: "=", maxSplits: 1).first.map(String.init) ?? ""
      return URLQueryItem(name: encodedName.removingPercentEncoding ?? "other", value: nil)
    }
    return diagnosticNames(in: items)
  }
}

nonisolated enum AuthCallbackError: Error, Equatable, Sendable {
  case duplicateParameter
  case fragmentNotAllowed
  case malformedURL
  case missingPayload
  case unexpectedOrigin
}

nonisolated enum AuthCallbackDisposition: Equatable, Sendable {
  case accepted
  case duplicate
  case rejected(AuthCallbackError)
}
