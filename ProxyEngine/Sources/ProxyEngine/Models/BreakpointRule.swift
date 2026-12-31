import Foundation

public enum MatchMode: String, Codable, Sendable, CaseIterable, Identifiable {
  case glob
  case regex

  public var id: String {
    rawValue
  }
}

public struct BreakpointRule: Identifiable, Codable, Sendable, Equatable {
  public let id: UUID
  public var isEnabled: Bool
  public var name: String
  public var matchPattern: String?
  public var matchMethod: String?
  public var matchMode: MatchMode
  public var interceptRequest: Bool
  public var interceptResponse: Bool

  public init(
    id: UUID = UUID(),
    isEnabled: Bool = true,
    name: String,
    matchPattern: String? = nil,
    matchMethod: String? = nil,
    matchMode: MatchMode = .glob,
    interceptRequest: Bool = true,
    interceptResponse: Bool = false,
  ) {
    self.id = id
    self.isEnabled = isEnabled
    self.name = name
    self.matchPattern = matchPattern
    self.matchMethod = matchMethod
    self.matchMode = matchMode
    self.interceptRequest = interceptRequest
    self.interceptResponse = interceptResponse
  }

  private enum CodingKeys: String, CodingKey {
    case id
    case isEnabled
    case name
    case matchPattern
    case matchMethod
    case matchMode
    case interceptRequest
    case interceptResponse
    case matchURL
    case matchHost
  }

  public func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(id, forKey: .id)
    try container.encode(isEnabled, forKey: .isEnabled)
    try container.encode(name, forKey: .name)
    try container.encodeIfPresent(matchPattern, forKey: .matchPattern)
    try container.encodeIfPresent(matchMethod, forKey: .matchMethod)
    try container.encode(matchMode, forKey: .matchMode)
    try container.encode(interceptRequest, forKey: .interceptRequest)
    try container.encode(interceptResponse, forKey: .interceptResponse)
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)

    id = try container.decode(UUID.self, forKey: .id)
    isEnabled = try container.decode(Bool.self, forKey: .isEnabled)
    name = try container.decode(String.self, forKey: .name)
    matchMethod = try container.decodeIfPresent(String.self, forKey: .matchMethod)
    interceptRequest = try container.decode(Bool.self, forKey: .interceptRequest)
    interceptResponse = try container.decode(Bool.self, forKey: .interceptResponse)

    if let pattern = try container.decodeIfPresent(String.self, forKey: .matchPattern) {
      matchPattern = pattern
      matchMode = try container.decodeIfPresent(MatchMode.self, forKey: .matchMode) ?? .glob
    } else {
      let legacyURL = try container.decodeIfPresent(String.self, forKey: .matchURL)
      let legacyHost = try container.decodeIfPresent(String.self, forKey: .matchHost)
      matchPattern = Self.migrateToGlob(host: legacyHost, url: legacyURL)
      matchMode = .glob
    }
  }

  static func migrateToGlob(host: String?, url: String?) -> String? {
    let h = (host ?? "").trimmingCharacters(in: .whitespaces)
    let u = (url ?? "").trimmingCharacters(in: .whitespaces)

    if h.isEmpty, u.isEmpty {
      return nil
    }

    var pattern = "*"
    if !h.isEmpty {
      pattern += h + "*"
    }
    if !u.isEmpty {
      pattern += u + "*"
    }
    return pattern
  }
}
