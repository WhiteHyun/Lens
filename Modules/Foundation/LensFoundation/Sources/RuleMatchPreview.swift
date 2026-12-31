import Foundation
import ProxyEngine

public nonisolated struct RuleRequest: Identifiable, Equatable, Sendable {
  public let id: UUID
  public let sequenceNumber: Int
  public let startTime: Date
  public let method: String
  public let url: URL
  public let host: String
  public let sender: TrafficClientID

  public init(_ transaction: HttpTransaction) {
    id = transaction.id
    sequenceNumber = transaction.sequenceNumber
    startTime = transaction.startTime
    method = transaction.method
    url = transaction.url
    host = transaction.host
    sender = transaction.clientID
  }

  public var matchingURL: String {
    PatternMatcher.constructFullURL(host: host, uri: url.absoluteString)
  }

  public var address: String {
    let authority = String(matchingURL.prefix { $0 != "/" && $0 != "?" })
    let path = url.path(percentEncoded: false)
    let query = url.query.map { "?\($0)" } ?? ""
    return authority + (path.isEmpty ? "/" : path) + query
  }
}

public nonisolated struct RuleSourceRequest: Equatable, Sendable {
  public let request: RuleRequest
  private let condition: RuleMatchTest

  public init(_ transaction: HttpTransaction) {
    request = RuleRequest(transaction)
    condition = RuleMatchTest(
      pattern: TransactionRuleSource(transaction).pattern,
      method: transaction.method.uppercased(),
      mode: .regex,
    )
  }

  public func isOnlyMatch(of matcher: RuleMatchTest) -> Bool {
    matcher.mode == condition.mode
      && matcher.pattern == condition.pattern
      && matcher.method?.uppercased() == condition.method
  }
}

public nonisolated struct RuleMatchPreview: Equatable, Sendable {
  public static let recentLimit = 5

  public let totalCount: Int
  public let recentMatches: [RuleRequest]

  @MainActor
  public static func candidates(from transactions: [HttpTransaction]) -> [RuleRequest] {
    transactions.filter { !$0.isUninspectedTunnel }.map { RuleRequest($0) }
  }

  @concurrent
  public static func evaluate(
    _ matcher: RuleMatchTest,
    sentBy devices: Set<TrafficClientID>? = nil,
    among candidates: [RuleRequest],
  ) async -> Self? {
    guard matcher.isPatternValid else { return nil }
    var matches = [RuleRequest]()
    for candidate in candidates {
      guard !Task.isCancelled else { return nil }
      if devices?.contains(candidate.sender) ?? true, matcher.matches(candidate) {
        matches.append(candidate)
      }
    }
    matches.sort { ($0.startTime, $0.sequenceNumber) > ($1.startTime, $1.sequenceNumber) }
    return Self(totalCount: matches.count, recentMatches: Array(matches.prefix(recentLimit)))
  }
}
