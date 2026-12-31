import AppKit
import Dependencies
import DependenciesMacros
import Foundation
import LensFoundation
import ProxyEngine

@DependencyClient
struct OAuthBrowserClient: Sendable {
  var logIn: @Sendable (
    _ page: URL,
    _ redirect: OAuth2Redirect,
    _ accepts: @escaping @Sendable (String) -> Bool,
  ) async throws -> String
}

extension OAuthBrowserClient: DependencyKey {
  static let testValue: OAuthBrowserClient = .init()

  static let liveValue: OAuthBrowserClient = .init { page, redirect, accepts in
    let answer = try await LoopbackAnswer.wait(on: redirect, page: comeBackPage, accepts: accepts) {
      guard await MainActor.run(body: { NSWorkspace.shared.open(page) }) else { throw OAuth2TokenError.browser }
    }
    await MainActor.run { NSApplication.shared.activate() }
    return answer
  }

  static var comeBackPage: String {
    let text = String(localized: "You can close this tab and go back to Lens.")
    return """
      <!doctype html><html><head><meta charset="utf-8"><meta name="color-scheme" content="light dark">\
      <title>Lens</title></head><body style="font: 15px -apple-system, sans-serif; margin: 20vh auto; \
      max-width: 28em; padding: 0 2em; text-align: center"><p>\(text)</p></body></html>
      """
  }
}

extension DependencyValues {
  var oauthBrowser: OAuthBrowserClient {
    get { self[OAuthBrowserClient.self] }
    set { self[OAuthBrowserClient.self] = newValue }
  }
}
