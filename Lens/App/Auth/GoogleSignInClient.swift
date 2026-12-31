import AppKit
import AuthenticationServices
import CryptoKit
import Dependencies
import Foundation
import OSLog
import Security

nonisolated struct GoogleSignInClient: Sendable {
  var authorize: @MainActor @Sendable (URL) async throws -> URL
  var generateCodeVerifier: @Sendable () throws -> String
  var generateState: @Sendable () throws -> String

  static var unavailable: Self {
    Self(
      authorize: { _ in throw GoogleSignInError.unavailable },
      generateCodeVerifier: { throw GoogleSignInError.unavailable },
      generateState: { throw GoogleSignInError.unavailable },
    )
  }
}

nonisolated extension GoogleSignInClient: DependencyKey {
  static var liveValue: GoogleSignInClient {
    Self(
      authorize: { authorizationURL in
        try await GoogleAuthorizationCoordinator().authorize(authorizationURL)
      },
      generateCodeVerifier: { try GoogleOAuthPKCE.generateCodeVerifier() },
      generateState: { try GoogleOAuthPKCE.generateState() },
    )
  }

  static var previewValue: GoogleSignInClient {
    .unavailable
  }

  static var testValue: GoogleSignInClient {
    .unavailable
  }
}

extension DependencyValues {
  nonisolated var googleSignInClient: GoogleSignInClient {
    get { self[GoogleSignInClient.self] }
    set { self[GoogleSignInClient.self] = newValue }
  }
}

nonisolated enum GoogleSignInError: Error, Equatable, Sendable {
  case cancelled
  case invalidCallback
  case invalidPKCE
  case invalidState
  case providerRejected
  case unavailable
}

nonisolated enum GoogleOAuthPKCE {
  static func generateCodeVerifier() throws -> String {
    try randomURLSafeString(byteCount: 64)
  }

  static func generateState() throws -> String {
    try randomURLSafeString(byteCount: 32)
  }

  static func challenge(for verifier: String) throws -> String {
    guard
      43 ... 128 ~= verifier.utf8.count,
      verifier.unicodeScalars.allSatisfy(allowedPKCECharacters.contains)
    else { throw GoogleSignInError.invalidPKCE }

    return base64URLEncode(Data(SHA256.hash(data: Data(verifier.utf8))))
  }

  private static let allowedPKCECharacters =
    CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))

  private static func randomURLSafeString(byteCount: Int) throws -> String {
    guard byteCount > 0, byteCount <= 64 else {
      throw GoogleSignInError.unavailable
    }
    var bytes = [UInt8](repeating: 0, count: byteCount)
    guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
      throw GoogleSignInError.unavailable
    }
    return base64URLEncode(Data(bytes))
  }

  private static func base64URLEncode(_ data: Data) -> String {
    data.base64EncodedString()
      .replacingOccurrences(of: "+", with: "-")
      .replacingOccurrences(of: "/", with: "_")
      .replacingOccurrences(of: "=", with: "")
  }
}

nonisolated enum GoogleWebAuthenticationCallback {
  typealias Handler = @Sendable (URL?, (any Error)?) -> Void

  fileprivate static let logger: Logger = .init(
    subsystem: "com.whitehyun.Lens",
    category: "GoogleWebAuthentication",
  )

  static func makeHandler(
    deliver: @escaping @MainActor @Sendable (Result<URL, GoogleSignInError>) -> Void
  ) -> Handler {
    { callbackURL, error in
      let result = result(callbackURL: callbackURL, error: error)
      Task { @MainActor in
        deliver(result)
      }
    }
  }

  private static func result(
    callbackURL: URL?,
    error: (any Error)?,
  ) -> Result<URL, GoogleSignInError> {
    if
      let authenticationError = error as? ASWebAuthenticationSessionError,
      authenticationError.code == .canceledLogin {
      logger.notice("ASWebAuthenticationSession completed as cancelled")
      return .failure(.cancelled)
    }
    if error != nil {
      logger.error("ASWebAuthenticationSession completed with a non-cancellation error")
      return .failure(.unavailable)
    }
    if let callbackURL {
      let diagnosticShape = AuthAuthorizationCallback.diagnosticShape(of: callbackURL)
      logger.notice("ASWebAuthenticationSession returned a callback: \(diagnosticShape, privacy: .public)")
      return .success(callbackURL)
    }
    logger.error("ASWebAuthenticationSession completed without a callback URL")
    return .failure(.invalidCallback)
  }
}

@MainActor
private final class GoogleAuthorizationCoordinator: NSObject {
  private var session: ASWebAuthenticationSession?
  private var continuation: CheckedContinuation<URL, any Error>?
  private var presentationAnchor: ASPresentationAnchor?

  func authorize(_ authorizationURL: URL) async throws -> URL {
    guard continuation == nil else { throw GoogleSignInError.unavailable }
    try Task.checkCancellation()
    guard
      let scheme = authorizationURL.scheme?.lowercased(),
      scheme == "https" || (scheme == "http" && Self.localHosts.contains(authorizationURL.host?.lowercased() ?? "")),
      let presentationAnchor = NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.windows.first
    else { throw GoogleSignInError.unavailable }

    self.presentationAnchor = presentationAnchor
    return try await withTaskCancellationHandler {
      try Task.checkCancellation()
      return try await withCheckedThrowingContinuation { continuation in
        self.continuation = continuation
        let callback = GoogleWebAuthenticationCallback.makeHandler { [weak self] result in
          guard let self else { return }
          switch result {
          case let .success(callbackURL):
            complete(.success(callbackURL))
          case let .failure(error):
            complete(.failure(error))
          }
        }
        let session = ASWebAuthenticationSession(
          url: authorizationURL,
          callbackURLScheme: "lens",
          completionHandler: callback,
        )
        session.presentationContextProvider = self
        self.session = session
        guard session.start() else {
          GoogleWebAuthenticationCallback.logger.error("ASWebAuthenticationSession failed to start")
          complete(.failure(GoogleSignInError.unavailable))
          return
        }
        GoogleWebAuthenticationCallback.logger.notice("ASWebAuthenticationSession started")
      }
    } onCancel: {
      Task { @MainActor [weak self] in
        self?.cancel()
      }
    }
  }

  private func cancel() {
    session?.cancel()
    complete(.failure(CancellationError()))
  }

  private func complete(_ result: Result<URL, any Error>) {
    guard let continuation else { return }
    self.continuation = nil
    session = nil
    presentationAnchor = nil
    continuation.resume(with: result)
  }

  private static let localHosts = ["127.0.0.1", "localhost", "::1"]
}

extension GoogleAuthorizationCoordinator: ASWebAuthenticationPresentationContextProviding {
  func presentationAnchor(for _: ASWebAuthenticationSession) -> ASPresentationAnchor {
    presentationAnchor ?? NSWindow()
  }
}
