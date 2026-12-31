import CryptoKit
import Foundation
import ProxyEngine

public nonisolated struct OAuth2Authorization: Equatable, Sendable {
  public let url: URL
  public let redirect: OAuth2Redirect
  let redirectURL: String
  let verifier: String
  private let state: String

  public init(
    _ setting: RequestAuth.OAuth2,
    values: [String: String],
    random: (Int) -> Data,
  ) throws(OAuth2TokenError) {
    let filled = setting.mapFields { field in
      RequestVariables.substitute(field, values: values).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    redirectURL = filled.sentRedirectURL
    guard let redirect = OAuth2Redirect(redirectURL) else { throw .redirectURL }
    self.redirect = redirect
    state = Self.urlSafe(random(32))
    verifier = Self.urlSafe(random(32))

    guard
      var page = URLComponents(string: RequestVariables.singleLine(filled.authURL)),
      ["https", "http"].contains(page.scheme?.lowercased()), page.host?.isEmpty == false
    else { throw .authURL }
    var items = [
      ("response_type", "code"),
      ("client_id", filled.clientID),
      ("redirect_uri", redirectURL),
      ("state", state),
      ("code_challenge", Self.challenge(for: verifier)),
      ("code_challenge_method", "S256"),
    ]
    if !filled.scope.isEmpty {
      items.append(("scope", filled.scope))
    }
    // RFC 6749 3.1: the address keeps its own query.
    let query = [page.percentEncodedQuery ?? ""] + items.map { "\($0)=\(RequestFieldEncoding.query.encode($1))" }
    page.percentEncodedQuery = query.filter { !$0.isEmpty }.joined(separator: "&")
    page.fragment = nil
    guard let url = page.url else { throw .authURL }
    self.url = url
  }

  public func accepts(_ query: String) -> Bool {
    Self.fields(of: query)["state"] == state
  }

  public func code(from query: String) throws(OAuth2TokenError) -> String {
    let fields = Self.fields(of: query)
    guard fields["state"] == state else { throw .noCode }
    if let code = fields["code"], !code.isEmpty {
      return code
    }
    throw OAuth2TokenError(serverSaid: fields) ?? .noCode
  }

  private static func fields(of query: String) -> [String: String] {
    let items = URLComponents(string: "?\(query.replacing("+", with: "%20"))")?.queryItems ?? []
    return Dictionary(items.map { ($0.name, $0.value ?? "") }) { first, _ in first }
  }

  private static func challenge(for verifier: String) -> String {
    urlSafe(Data(SHA256.hash(data: Data(verifier.utf8))))
  }

  private static func urlSafe(_ data: Data) -> String {
    data.base64EncodedString()
      .replacing("+", with: "-")
      .replacing("/", with: "_")
      .replacing("=", with: "")
  }
}
