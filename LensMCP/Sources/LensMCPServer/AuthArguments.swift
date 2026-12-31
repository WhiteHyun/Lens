import Foundation
import LensMCPProtocol
import ProxyEngine

enum AuthEdit: Equatable {
  case inherit
  case set(RequestAuth)

  var auth: RequestAuth? {
    switch self {
    case .inherit: nil
    case let .set(auth): auth
    }
  }
}

extension ToolArguments {
  func auth(_ key: String, keeping existing: RequestAuth?, redactor: Redactor) throws(ToolFailure) -> AuthEdit? {
    guard let fields = try object(key) else { return nil }
    func text(_ name: String) throws(ToolFailure) -> String? {
      guard let value = fields[name], value != .null else { return nil }
      guard let string = value.stringValue else {
        throw ToolFailure(message: "`\(key).\(name)` must be a string.")
      }
      return string
    }
    func required(_ name: String, of type: String) throws(ToolFailure) -> String {
      guard let value = try text(name), !value.trimmingCharacters(in: .whitespaces).isEmpty else {
        throw ToolFailure(message: "`\(key).\(name)` is required for \(type).")
      }
      return value
    }
    func credential(_ name: String, _ value: String, stored: String?) throws(ToolFailure) -> String {
      guard value.contains("[REDACTED") else { return value }
      guard let stored, redactor.credential(stored) == value else {
        throw ToolFailure(
          message: "`\(key).\(name)` is a redaction mark, not the real value. "
            + "Pass the value itself or a variable such as {{token}}."
        )
      }
      return stored
    }

    switch try text("type") {
    case "inherit":
      return .inherit

    case "none":
      return .set(.none)

    case "bearer":
      var stored: String?
      if case let .bearer(token) = existing {
        stored = token
      }
      return try .set(.bearer(token: credential("token", required("token", of: "bearer"), stored: stored)))

    case "basic":
      var stored: String?
      if case let .basic(_, password) = existing {
        stored = password
      }
      return try .set(.basic(
        username: required("username", of: "basic"),
        password: credential("password", text("password") ?? "", stored: stored),
      ))

    case "api_key":
      var stored: String?
      if case let .apiKey(_, value, _) = existing {
        stored = value
      }
      let place = try text("add_to") ?? RequestAuth.APIKeyPlacement.header.rawValue
      guard let placement = RequestAuth.APIKeyPlacement(rawValue: place) else {
        throw ToolFailure(message: "`\(key).add_to` is \"header\" or \"query\".")
      }
      return try .set(.apiKey(
        name: required("name", of: "api_key"),
        value: credential("value", required("value", of: "api_key"), stored: stored),
        placement: placement,
      ))

    case "oauth2":
      var stored: String?
      if case let .oauth2(setting) = existing {
        stored = setting.clientSecret
      }
      let grant = try text("grant") ?? RequestAuth.OAuth2.Grant.clientCredentials.rawValue
      guard let grant = RequestAuth.OAuth2.Grant(rawValue: grant) else {
        throw ToolFailure(message: "`\(key).grant` is \"client_credentials\" or \"authorization_code\".")
      }
      let place = try text("client_auth") ?? RequestAuth.OAuth2.ClientAuthentication.header.rawValue
      guard let clientAuthentication = RequestAuth.OAuth2.ClientAuthentication(rawValue: place) else {
        throw ToolFailure(message: "`\(key).client_auth` is \"header\" or \"body\".")
      }
      let variable = try text("token_variable") ?? ""
      let setting = try RequestAuth.OAuth2(
        grant: grant,
        authURL: grant == .authorizationCode ? required("auth_url", of: "oauth2") : "",
        tokenURL: required("token_url", of: "oauth2"),
        redirectURL: grant == .authorizationCode ? text("redirect_url") ?? RequestAuth.OAuth2.defaultRedirectURL : "",
        clientID: required("client_id", of: "oauth2"),
        clientSecret: credential("client_secret", text("client_secret") ?? "", stored: stored),
        scope: text("scope") ?? "",
        clientAuthentication: clientAuthentication,
        tokenVariable: variable,
      )
      guard setting.hasValidTokenName else {
        throw ToolFailure(message: "`\(key).token_variable` can have letters, numbers, _, - and . only.")
      }
      guard setting.hasValidRedirectURL else {
        throw ToolFailure(
          message: "`\(key).redirect_url` is an http address on this Mac with a port, "
            + "such as \(RequestAuth.OAuth2.defaultRedirectURL)."
        )
      }
      return .set(.oauth2(setting))

    default:
      throw ToolFailure(
        message: "`\(key).type` is one of \"bearer\", \"basic\", \"api_key\", \"oauth2\", \"none\" (send without auth) "
          + "and \"inherit\" (use the collection's)."
      )
    }
  }
}

extension MCPToolbox {
  static func json(_ auth: RequestAuth?, redactor: Redactor) -> [String: JSONValue] {
    switch auth {
    case nil:
      ["type": "inherit"]

    case RequestAuth.none?:
      ["type": "none"]

    case let .bearer(token)?:
      ["type": "bearer", "token": .string(redactor.credential(token))]

    case let .basic(username, password)?:
      ["type": "basic", "username": .string(username), "password": .string(redactor.credential(password))]

    case let .apiKey(name, value, placement)?:
      [
        "type": "api_key",
        "name": .string(name),
        "value": .string(redactor.credential(value)),
        "add_to": .string(placement.rawValue),
      ]

    case let .oauth2(setting)?:
      json(setting, redactor: redactor)
    }
  }

  private static func json(_ setting: RequestAuth.OAuth2, redactor: Redactor) -> [String: JSONValue] {
    var fields: [String: JSONValue] = [
      "type": "oauth2",
      "grant": .string(setting.grant.rawValue),
      "token_url": .string(setting.tokenURL),
      "client_id": .string(setting.clientID),
      "client_secret": .string(redactor.credential(setting.clientSecret)),
      "scope": .string(setting.scope),
      "client_auth": .string(setting.clientAuthentication.rawValue),
      "token_variable": .string(setting.tokenName),
    ]
    if setting.grant == .authorizationCode {
      fields["auth_url"] = .string(setting.authURL)
      fields["redirect_url"] = .string(setting.sentRedirectURL)
    }
    return fields
  }
}
