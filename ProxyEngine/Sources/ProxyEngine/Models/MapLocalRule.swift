import Foundation

public enum ResponseSource: String, Codable, Sendable, Equatable, CaseIterable, Identifiable {
  case localFile
  case inlineBody

  public var id: String {
    rawValue
  }
}

public struct MapLocalRule: Identifiable, Codable, Sendable, Equatable {
  public let id: UUID
  public var isEnabled: Bool
  public var name: String
  public var matchPattern: String?
  public var matchMethod: String?
  public var matchMode: MatchMode
  public var responseSource: ResponseSource
  public var localPath: String
  public var responseBody: String?
  public var responseContentType: String?
  public var statusCode: Int
  public var responseHeaders: [(String, String)]
  public var matchLimit: Int?

  public static let matchLimitRange: ClosedRange<Int> = 1 ... 999

  public static func matchLimit(inRange limit: Int?) -> Int? {
    limit.map { min(max($0, matchLimitRange.lowerBound), matchLimitRange.upperBound) }
  }

  public init(
    id: UUID = UUID(),
    isEnabled: Bool = true,
    name: String,
    matchPattern: String? = nil,
    matchMethod: String? = nil,
    matchMode: MatchMode = .glob,
    responseSource: ResponseSource = .localFile,
    localPath: String = "",
    responseBody: String? = nil,
    responseContentType: String? = nil,
    statusCode: Int = 200,
    responseHeaders: [(String, String)] = [],
    matchLimit: Int? = nil,
  ) {
    self.id = id
    self.isEnabled = isEnabled
    self.name = name
    self.matchPattern = matchPattern
    self.matchMethod = matchMethod
    self.matchMode = matchMode
    self.responseSource = responseSource
    self.localPath = localPath
    self.responseBody = responseBody
    self.responseContentType = responseContentType
    self.statusCode = statusCode
    self.responseHeaders = responseHeaders
    self.matchLimit = matchLimit
  }

  private enum CodingKeys: String, CodingKey {
    case id
    case isEnabled
    case name
    case matchPattern
    case matchMethod
    case matchMode
    case responseSource
    case localPath
    case responseBody
    case responseContentType
    case statusCode
    case responseHeaders
    case matchLimit
  }

  public func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(id, forKey: .id)
    try container.encode(isEnabled, forKey: .isEnabled)
    try container.encode(name, forKey: .name)
    try container.encodeIfPresent(matchPattern, forKey: .matchPattern)
    try container.encodeIfPresent(matchMethod, forKey: .matchMethod)
    try container.encode(matchMode, forKey: .matchMode)
    try container.encode(responseSource, forKey: .responseSource)
    try container.encode(localPath, forKey: .localPath)
    try container.encodeIfPresent(responseBody, forKey: .responseBody)
    try container.encodeIfPresent(responseContentType, forKey: .responseContentType)
    try container.encode(statusCode, forKey: .statusCode)
    let headersArray = responseHeaders.map { name, value in [name, value] }
    try container.encode(headersArray, forKey: .responseHeaders)
    try container.encodeIfPresent(matchLimit, forKey: .matchLimit)
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    id = try container.decode(UUID.self, forKey: .id)
    isEnabled = try container.decode(Bool.self, forKey: .isEnabled)
    name = try container.decode(String.self, forKey: .name)
    matchPattern = try container.decodeIfPresent(String.self, forKey: .matchPattern)
    matchMethod = try container.decodeIfPresent(String.self, forKey: .matchMethod)
    matchMode = try container.decodeIfPresent(MatchMode.self, forKey: .matchMode) ?? .glob
    responseSource = try container.decodeIfPresent(ResponseSource.self, forKey: .responseSource) ?? .localFile
    localPath = try container.decode(String.self, forKey: .localPath)
    responseBody = try container.decodeIfPresent(String.self, forKey: .responseBody)
    responseContentType = try container.decodeIfPresent(String.self, forKey: .responseContentType)
    statusCode = try container.decode(Int.self, forKey: .statusCode)
    let headersArray = try container.decodeIfPresent([[String]].self, forKey: .responseHeaders) ?? []
    responseHeaders = headersArray.compactMap { pair in
      guard pair.count == 2 else { return nil }
      return (pair[0], pair[1])
    }
    matchLimit = try Self.matchLimit(inRange: container.decodeIfPresent(Int.self, forKey: .matchLimit))
  }

  public static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.id == rhs.id
      && lhs.isEnabled == rhs.isEnabled
      && lhs.name == rhs.name
      && lhs.matchPattern == rhs.matchPattern
      && lhs.matchMethod == rhs.matchMethod
      && lhs.matchMode == rhs.matchMode
      && lhs.responseSource == rhs.responseSource
      && lhs.localPath == rhs.localPath
      && lhs.responseBody == rhs.responseBody
      && lhs.responseContentType == rhs.responseContentType
      && lhs.statusCode == rhs.statusCode
      && lhs.matchLimit == rhs.matchLimit
      && lhs.responseHeaders.count == rhs.responseHeaders.count
      && zip(lhs.responseHeaders, rhs.responseHeaders).allSatisfy { $0 == $1 }
  }
}
