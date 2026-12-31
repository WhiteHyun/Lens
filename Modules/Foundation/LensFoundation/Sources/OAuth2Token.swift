import Foundation
import ProxyEngine

public nonisolated enum OAuth2Token {
  public enum Exchange: Equatable, Sendable {
    case clientCredentials
    case code(String, of: OAuth2Authorization)
    case refreshToken(String)
  }

  public static let requestName = "OAuth 2.0"

  public static func request(
    _ setting: RequestAuth.OAuth2,
    exchange: Exchange,
    values: [String: String],
    id: UUID,
  ) -> RepeatableRequest {
    let filled = setting.mapFields { field in
      RequestVariables.substitute(field, values: values).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    var form: [(String, String)]
    switch exchange {
    case .clientCredentials:
      form = [("grant_type", "client_credentials")]
      if !filled.scope.isEmpty {
        form.append(("scope", filled.scope))
      }

    case let .code(code, login):
      form = [
        ("grant_type", "authorization_code"),
        ("code", code),
        ("redirect_uri", login.redirectURL),
        ("code_verifier", login.verifier),
      ]

    case let .refreshToken(token):
      // RFC 6749 6: without a scope the new token has the one before it.
      form = [("grant_type", "refresh_token"), ("refresh_token", token)]
    }
    var headers = [
      OrderedRequestHeader(name: "Content-Type", value: "application/x-www-form-urlencoded"),
      OrderedRequestHeader(name: "Accept", value: "application/json"),
    ]
    // RFC 6749 3.2.1: a client without a secret only names itself.
    let isPublic = filled.grant == .authorizationCode && filled.clientSecret.isEmpty
    if filled.clientAuthentication == .header, !isPublic {
      // RFC 6749 2.3.1: the ID and the secret are form-encoded first.
      let client = "\(encode(filled.clientID)):\(encode(filled.clientSecret))"
      headers.append(OrderedRequestHeader(
        name: "Authorization",
        value: "Basic \(Data(client.utf8).base64EncodedString())",
      ))
    } else {
      form.append(("client_id", filled.clientID))
      if !filled.clientSecret.isEmpty {
        form.append(("client_secret", filled.clientSecret))
      }
    }
    return RepeatableRequest(
      id: id,
      source: .new,
      name: requestName,
      method: "POST",
      urlString: RequestVariables.singleLine(filled.tokenURL),
      headers: headers,
      body: Data(form.map { "\($0)=\(encode($1))" }.joined(separator: "&").utf8),
    )
  }

  public static func values(
    for setting: RequestAuth.OAuth2,
    exchange: Exchange,
    from response: CapturedResponse?,
  ) throws(OAuth2TokenError) -> [String: String] {
    guard let response else { throw .noResponse }
    let object = response.body.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any] ?? [:]
    if let token = object["access_token"] as? String, !token.isEmpty {
      var values = [setting.tokenName: token]
      // RFC 6749 6: a server that keeps the refresh token doesn't send it again.
      if setting.grant == .authorizationCode, let refresh = object["refresh_token"] as? String, !refresh.isEmpty {
        values[setting.refreshTokenName] = refresh
      }
      return values
    }
    let said = object.compactMapValues { $0 as? String }
    if case .refreshToken = exchange, said["error"] == "invalid_grant" {
      throw .loginNeeded
    }
    if let refused = OAuth2TokenError(serverSaid: said) {
      throw refused
    }
    if let status = response.statusCode, !(200 ..< 300).contains(status) {
      throw .status(status)
    }
    throw .noToken
  }

  private static func encode(_ text: String) -> String {
    RequestFieldEncoding.form.encode(text)
  }
}

public nonisolated enum OAuth2TokenError: CatalogError, Equatable {
  case refused(String)
  case status(Int)
  case noToken
  case noResponse
  case authURL
  case redirectURL
  case port(UInt16)
  case browser
  case timedOut
  case noCode
  case loginNeeded

  init?(serverSaid fields: [String: String]) {
    let reasons = ["error_description", "error"].compactMap { key in
      fields[key]?.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
    guard let reason = reasons.first(where: { !$0.isEmpty }) else { return nil }
    self = .refused(String(reason.prefix(200)))
  }

  public func description(in locale: Locale) -> String {
    switch self {
    case let .refused(reason):
      reason
    case let .status(code):
      catalogText("The server answered \(String(code)) and sent no token.", in: locale)
    case .noToken:
      catalogText("The response has no access_token.", in: locale)
    case .noResponse:
      catalogText("Lens didn’t get the response.", in: locale)
    case .authURL:
      catalogText("Auth URL isn’t a web address.", in: locale)
    case .redirectURL:
      catalogText("Lens can’t wait at the Redirect URL.", in: locale)
    case let .port(port):
      catalogText("Port \(String(port)) of the Redirect URL is in use by another app.", in: locale)
    case .browser:
      catalogText("The browser didn’t open.", in: locale)
    case .timedOut:
      catalogText("Nobody logged in for 5 minutes.", in: locale)
    case .noCode:
      catalogText("The browser came back without a code.", in: locale)
    case .loginNeeded:
      catalogText("You need to log in. Get a token in the Auth tab.", in: locale)
    }
  }
}
