import Foundation

public nonisolated struct TrafficVariableSource: Identifiable, Codable, Equatable, Sendable {
  public enum Kind: String, Codable, CaseIterable, Sendable {
    case requestHeader
    case requestCookie
    case query
    case requestJSON
    case responseHeader
    case responseCookie
    case responseJSON

    public var isRequestSide: Bool {
      switch self {
      case .requestHeader, .requestCookie, .query, .requestJSON: true
      case .responseHeader, .responseCookie, .responseJSON: false
      }
    }

    public var readsBody: Bool {
      self == .requestJSON || self == .responseJSON
    }

    public var startsOnOnePath: Bool {
      readsBody
    }

    public var isHeader: Bool {
      self == .requestHeader || self == .responseHeader
    }
  }

  public let id: UUID
  public var variable: String
  public var host: String
  public var path: String?
  public var kind: Kind
  public var expression: String
  public var scheme: String?
  public var environmentID: UUID?

  public init(
    id: UUID,
    variable: String,
    host: String,
    path: String? = nil,
    kind: Kind,
    expression: String,
    scheme: String? = nil,
    environmentID: UUID? = nil,
  ) {
    self.id = id
    self.variable = variable
    self.host = host
    self.path = path
    self.kind = kind
    self.expression = expression
    self.scheme = scheme
    self.environmentID = environmentID
  }

  public var isComplete: Bool {
    RequestVariables.isValidName(variable.trimmingCharacters(in: .whitespaces))
      && !host.trimmingCharacters(in: .whitespaces).isEmpty
      && !expression.trimmingCharacters(in: .whitespaces).isEmpty
      && path?.isEmpty != true
  }

  public func matches(_ exchange: CapturedExchange) -> Bool {
    guard exchange.host.caseInsensitiveCompare(host) == .orderedSame else { return false }
    guard let path else { return true }
    return exchange.path == path
  }

  public func value(in exchange: CapturedExchange) -> String? {
    let expression = expression.trimmingCharacters(in: .whitespaces)
    guard !expression.isEmpty, let value = found(expression, in: exchange), !value.isEmpty else { return nil }
    return value
  }

  private func found(_ expression: String, in exchange: CapturedExchange) -> String? {
    switch kind {
    case .requestHeader:
      withoutScheme(Self.header(expression, in: exchange.requestHeaders))

    case .requestCookie:
      exchange.requestCookie(named: expression)

    case .query:
      exchange.query.first { $0.name == expression }?.value

    case .requestJSON:
      exchange.requestBody.flatMap { JSONPath(expression)?.value(in: $0) }

    case .responseHeader:
      withoutScheme(exchange.response.flatMap { Self.header(expression, in: $0.headers) })

    case .responseCookie:
      exchange.response?.cookie(named: expression)

    case .responseJSON:
      exchange.response?.body.flatMap { JSONPath(expression)?.value(in: $0) }
    }
  }

  private static func header(_ name: String, in headers: [OrderedRequestHeader]) -> String? {
    headers.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.value
  }

  private func withoutScheme(_ value: String?) -> String? {
    guard let scheme, !scheme.isEmpty else { return value }
    guard
      let value,
      let parts = Self.schemeAndCredentials(of: value),
      parts.scheme.caseInsensitiveCompare(scheme) == .orderedSame
    else { return nil }
    return parts.credentials
  }

  public static func schemeAndCredentials(of value: String) -> (scheme: String, credentials: String)? {
    let parts = value.split(separator: " ", omittingEmptySubsequences: false)
    guard
      parts.count == 2,
      let first = parts[0].first, first.isLetter,
      parts[0].allSatisfy(isTokenCharacter),
      !parts[1].isEmpty,
      !value.contains(where: { $0.isWhitespace && $0 != " " })
    else { return nil }
    return (String(parts[0]), String(parts[1]))
  }

  private static func isTokenCharacter(_ character: Character) -> Bool {
    character.isASCII && (character.isLetter || character.isNumber || "!#$%&'*+-.^_`|~".contains(character))
  }
}

public nonisolated struct CapturedExchange: Equatable, Sendable {
  public var host: String
  public var path: String
  public var query: [OrderedRequestHeader]
  public var requestHeaders: [OrderedRequestHeader]
  public var requestBody: Data?
  public var response: CapturedResponse?
  public var isSentByLens: Bool
  public var completedAt: Double?

  public init(
    host: String,
    path: String,
    query: [OrderedRequestHeader] = [],
    requestHeaders: [OrderedRequestHeader] = [],
    requestBody: Data? = nil,
    response: CapturedResponse? = nil,
    isSentByLens: Bool = false,
    completedAt: Double? = nil,
  ) {
    self.host = host
    self.path = path
    self.query = query
    self.requestHeaders = requestHeaders
    self.requestBody = requestBody
    self.response = response
    self.isSentByLens = isSentByLens
    self.completedAt = completedAt
  }

  public init(
    host: String,
    url: URL,
    requestHeaders: [OrderedRequestHeader],
    requestBody: Data? = nil,
    response: CapturedResponse? = nil,
    isSentByLens: Bool = false,
    completedAt: Double? = nil,
  ) {
    let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
    self.init(
      host: host,
      path: Self.path(of: components),
      query: (components?.queryItems ?? []).map { OrderedRequestHeader(name: $0.name, value: $0.value ?? "") },
      requestHeaders: requestHeaders,
      requestBody: requestBody,
      response: response,
      isSentByLens: isSentByLens,
      completedAt: completedAt,
    )
  }

  public static func path(of url: URL) -> String {
    path(of: URLComponents(url: url, resolvingAgainstBaseURL: false))
  }

  private static func path(of components: URLComponents?) -> String {
    let path = components?.percentEncodedPath ?? ""
    return path.isEmpty ? "/" : path
  }

  func requestCookie(named name: String) -> String? {
    for header in requestHeaders where header.name.caseInsensitiveCompare("Cookie") == .orderedSame {
      for pair in header.value.split(separator: ";") {
        guard let equals = pair.firstIndex(of: "=") else { continue }
        guard pair[..<equals].trimmingCharacters(in: .whitespaces) == name else { continue }
        var value = pair[pair.index(after: equals)...].trimmingCharacters(in: .whitespaces)
        if value.count >= 2, value.hasPrefix("\""), value.hasSuffix("\"") {
          value = String(value.dropFirst().dropLast())
        }
        return value
      }
    }
    return nil
  }
}

public nonisolated enum TrafficVariableUpdate {
  public struct Current: Equatable, Sendable {
    public var value: String
    public var referenceTime: Double

    public init(value: String, referenceTime: Double) {
      self.value = value
      self.referenceTime = referenceTime
    }
  }

  public enum Decision: Equatable, Sendable {
    case notFound
    case unchanged
    case set(value: String, completedAt: Double)
  }

  public static func decision(
    for source: TrafficVariableSource,
    exchange: CapturedExchange,
    current: Current?,
  ) -> Decision {
    guard readable(exchange, by: source, after: current?.referenceTime), let completedAt = exchange.completedAt
    else { return .notFound }
    guard let value = source.value(in: exchange) else { return .notFound }
    return value == current?.value ? .unchanged : .set(value: value, completedAt: completedAt)
  }

  public static func readable(
    _ exchange: CapturedExchange,
    by source: TrafficVariableSource,
    after referenceTime: Double?,
  ) -> Bool {
    guard !exchange.isSentByLens, let completedAt = exchange.completedAt else { return false }
    if let referenceTime, completedAt <= referenceTime {
      return false
    }
    guard source.matches(exchange) else { return false }
    if source.kind.isRequestSide {
      guard let status = exchange.response?.statusCode, status != 401, status != 403 else { return false }
    }
    return true
  }

  public static func sweepOrder<Item>(
    of items: [Item],
    for source: TrafficVariableSource,
    after referenceTime: Double?,
    exchange: (Item) -> CapturedExchange,
  ) -> [Item] {
    items
      .compactMap { item -> (item: Item, completedAt: Double)? in
        let exchange = exchange(item)
        guard readable(exchange, by: source, after: referenceTime), let completedAt = exchange.completedAt
        else { return nil }
        return (item, completedAt)
      }
      .sorted { $0.completedAt > $1.completedAt }
      .map(\.item)
  }
}
