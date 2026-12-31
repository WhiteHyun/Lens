import Foundation

extension RequestAuth {
  public struct OAuth2: Hashable, Sendable {
    public enum Grant: String, Sendable, Codable, CaseIterable {
      case clientCredentials = "client_credentials"
      case authorizationCode = "authorization_code"
    }

    public enum ClientAuthentication: String, Sendable, Codable, CaseIterable {
      case header
      case body
    }

    public static let defaultTokenVariable = "access_token"
    public static let defaultRedirectURL = "http://127.0.0.1:8919/callback"

    public var grant: Grant
    public var authURL: String
    public var tokenURL: String
    public var redirectURL: String
    public var clientID: String
    public var clientSecret: String
    public var scope: String
    public var clientAuthentication: ClientAuthentication
    public var tokenVariable: String

    public init(
      grant: Grant = .clientCredentials,
      authURL: String = "",
      tokenURL: String = "",
      redirectURL: String = "",
      clientID: String = "",
      clientSecret: String = "",
      scope: String = "",
      clientAuthentication: ClientAuthentication = .header,
      tokenVariable: String = "",
    ) {
      self.grant = grant
      self.authURL = authURL
      self.tokenURL = tokenURL
      self.redirectURL = redirectURL
      self.clientID = clientID
      self.clientSecret = clientSecret
      self.scope = scope
      self.clientAuthentication = clientAuthentication
      self.tokenVariable = tokenVariable
    }

    public var tokenName: String {
      let name = tokenVariable.trimmingCharacters(in: .whitespaces)
      return name.isEmpty ? Self.defaultTokenVariable : name
    }

    public var refreshTokenName: String {
      "\(tokenName)_refresh"
    }

    public var hasValidTokenName: Bool {
      tokenName.allSatisfy { $0.isLetter || $0.isNumber || "_-.".contains($0) }
    }

    public var hasValidRedirectURL: Bool {
      grant != .authorizationCode || redirectURL.contains("{{") || OAuth2Redirect(sentRedirectURL) != nil
    }

    public var sentRedirectURL: String {
      RequestAuth.isBlank(redirectURL)
        ? Self.defaultRedirectURL
        : redirectURL.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var bearer: RequestAuth {
      .bearer(token: "{{\(tokenName)}}")
    }

    public var isComplete: Bool {
      let hasPage = grant != .authorizationCode || !RequestAuth.isBlank(authURL)
      return hasPage && !RequestAuth.isBlank(tokenURL) && !RequestAuth.isBlank(clientID)
    }

    public var stored: OAuth2 {
      guard grant != .authorizationCode else { return self }
      var stored = self
      stored.authURL = ""
      stored.redirectURL = ""
      return stored
    }

    public var fields: [String] {
      grant == .authorizationCode
        ? [authURL, tokenURL, redirectURL, clientID, clientSecret, scope]
        : [tokenURL, clientID, clientSecret, scope]
    }

    public func mapFields(_ transform: (String) -> String) -> OAuth2 {
      var mapped = self
      mapped.authURL = transform(authURL)
      mapped.tokenURL = transform(tokenURL)
      mapped.redirectURL = transform(redirectURL)
      mapped.clientID = transform(clientID)
      mapped.clientSecret = transform(clientSecret)
      mapped.scope = transform(scope)
      return mapped
    }
  }
}

/// RFC 8252 7.3: the browser can come back to an address on this Mac.
public struct OAuth2Redirect: Hashable, Sendable {
  public let port: UInt16
  public let path: String

  public init?(_ text: String) {
    guard
      let components = URLComponents(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
      components.scheme?.lowercased() == "http",
      let host = components.host?.lowercased(), ["127.0.0.1", "localhost"].contains(host),
      let port = components.port.flatMap(UInt16.init(exactly:)), port > 0,
      components.user == nil, components.password == nil, components.query == nil, components.fragment == nil
    else { return nil }
    self.port = port
    path = components.path.isEmpty ? "/" : components.path
  }
}

extension RequestAuth.OAuth2: Codable {
  private enum CodingKeys: String, CodingKey {
    case grant
    case authURL = "auth_url"
    case tokenURL = "token_url"
    case redirectURL = "redirect_url"
    case clientID = "client_id"
    case clientSecret = "client_secret"
    case scope
    case clientAuthentication = "client_auth"
    case tokenVariable = "token_variable"
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    try self.init(
      grant: container.decodeIfPresent(Grant.self, forKey: .grant) ?? .clientCredentials,
      authURL: container.decodeIfPresent(String.self, forKey: .authURL) ?? "",
      tokenURL: container.decodeIfPresent(String.self, forKey: .tokenURL) ?? "",
      redirectURL: container.decodeIfPresent(String.self, forKey: .redirectURL) ?? "",
      clientID: container.decodeIfPresent(String.self, forKey: .clientID) ?? "",
      clientSecret: container.decodeIfPresent(String.self, forKey: .clientSecret) ?? "",
      scope: container.decodeIfPresent(String.self, forKey: .scope) ?? "",
      clientAuthentication: container.decodeIfPresent(ClientAuthentication.self, forKey: .clientAuthentication) ?? .header,
      tokenVariable: container.decodeIfPresent(String.self, forKey: .tokenVariable) ?? "",
    )
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(grant, forKey: .grant)
    if grant == .authorizationCode {
      try container.encode(authURL, forKey: .authURL)
      try container.encode(redirectURL, forKey: .redirectURL)
    }
    try container.encode(tokenURL, forKey: .tokenURL)
    try container.encode(clientID, forKey: .clientID)
    try container.encode(clientSecret, forKey: .clientSecret)
    try container.encode(scope, forKey: .scope)
    try container.encode(clientAuthentication, forKey: .clientAuthentication)
    try container.encode(tokenVariable, forKey: .tokenVariable)
  }
}
