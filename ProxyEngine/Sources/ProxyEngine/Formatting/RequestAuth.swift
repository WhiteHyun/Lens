import Foundation

public enum RequestAuth: Equatable, Sendable {
  case none
  case bearer(token: String)
  case basic(username: String, password: String)
  case apiKey(name: String, value: String, placement: APIKeyPlacement)
  case oauth2(OAuth2)

  public enum APIKeyPlacement: String, Sendable, Codable, CaseIterable {
    case header
    case query
  }

  public enum Addition: Equatable, Sendable {
    case header(name: String, value: String)
    case query(name: String, value: String)
  }

  public var isComplete: Bool {
    switch self {
    case .none:
      true
    case let .bearer(token):
      !Self.isBlank(token)
    case let .basic(username, _):
      !Self.isBlank(username)
    case let .apiKey(name, value, _):
      !Self.isBlank(name) && !Self.isBlank(value)
    case let .oauth2(setting):
      setting.isComplete
    }
  }

  public var headerName: String? {
    guard isComplete else { return nil }
    switch self {
    case .none, .apiKey(_, _, .query):
      return nil
    case .bearer, .basic, .oauth2:
      return "Authorization"
    case let .apiKey(name, _, .header):
      return name.trimmingCharacters(in: .whitespaces)
    }
  }

  public var sent: RequestAuth {
    guard case let .oauth2(setting) = self else { return self }
    return setting.isComplete ? setting.bearer : self
  }

  public var fields: [String] {
    switch self {
    case .none:
      []
    case let .bearer(token):
      [token]
    case let .basic(username, password):
      [username, password]
    case let .apiKey(name, value, _):
      [name, value]
    case let .oauth2(setting):
      setting.fields
    }
  }

  public func mapFields(_ transform: (String) -> String) -> RequestAuth {
    switch self {
    case .none:
      .none
    case let .bearer(token):
      .bearer(token: transform(token))
    case let .basic(username, password):
      .basic(username: transform(username), password: transform(password))
    case let .apiKey(name, value, placement):
      .apiKey(name: transform(name), value: transform(value), placement: placement)
    case let .oauth2(setting):
      .oauth2(setting.mapFields(transform))
    }
  }

  public var addition: Addition? {
    guard isComplete else { return nil }
    switch self {
    case .none, .oauth2:
      return nil
    case let .bearer(token):
      return .header(name: "Authorization", value: "Bearer \(token.trimmingCharacters(in: .whitespaces))")
    case let .basic(username, password):
      return .header(name: "Authorization", value: "Basic \(Data("\(username):\(password)".utf8).base64EncodedString())")
    case let .apiKey(name, value, placement):
      let name = name.trimmingCharacters(in: .whitespaces)
      return placement == .header ? .header(name: name, value: value) : .query(name: name, value: value)
    }
  }

  static func isBlank(_ field: String) -> Bool {
    field.trimmingCharacters(in: .whitespaces).isEmpty
  }
}

extension RequestAuth: Codable {
  private enum CodingKeys: String, CodingKey {
    case type
    case token
    case username
    case password
    case name
    case value
    case placement = "add_to"
  }

  public enum Kind: String, Sendable, Codable, CaseIterable {
    case none
    case bearer
    case basic
    case apiKey = "api_key"
    case oauth2
  }

  public var kind: Kind {
    switch self {
    case .none: .none
    case .bearer: .bearer
    case .basic: .basic
    case .apiKey: .apiKey
    case .oauth2: .oauth2
    }
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    switch try container.decode(Kind.self, forKey: .type) {
    case .none:
      self = .none

    case .bearer:
      self = try .bearer(token: container.decodeIfPresent(String.self, forKey: .token) ?? "")

    case .basic:
      self = try .basic(
        username: container.decodeIfPresent(String.self, forKey: .username) ?? "",
        password: container.decodeIfPresent(String.self, forKey: .password) ?? "",
      )

    case .apiKey:
      self = try .apiKey(
        name: container.decodeIfPresent(String.self, forKey: .name) ?? "",
        value: container.decodeIfPresent(String.self, forKey: .value) ?? "",
        placement: container.decodeIfPresent(APIKeyPlacement.self, forKey: .placement) ?? .header,
      )

    case .oauth2:
      self = try .oauth2(OAuth2(from: decoder))
    }
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(kind, forKey: .type)
    switch self {
    case .none:
      break

    case let .bearer(token):
      try container.encode(token, forKey: .token)

    case let .basic(username, password):
      try container.encode(username, forKey: .username)
      try container.encode(password, forKey: .password)

    case let .apiKey(name, value, placement):
      try container.encode(name, forKey: .name)
      try container.encode(value, forKey: .value)
      try container.encode(placement, forKey: .placement)

    case let .oauth2(setting):
      try setting.encode(to: encoder)
    }
  }
}
