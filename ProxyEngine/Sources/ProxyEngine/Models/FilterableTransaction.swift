import Foundation

public protocol FilterableTransaction {
  var method: String { get }
  var statusCode: Int? { get }
  var host: String { get }
  var url: URL { get }
  var responseHeaders: [(String, String)]? { get }
  var requestSize: Int { get }
  var responseSize: Int? { get }
  var startTime: Date { get }
  var completionTime: Date? { get }
  var isWebSocket: Bool { get }
  var isHTTPS: Bool { get }
  var isSentByLens: Bool { get }
  var isDuplicate: Bool { get }
  var isNPlusOne: Bool { get }
  var searchSubject: TrafficSearchSubject { get }
  var urlText: String { get }
}

extension FilterableTransaction {
  public var urlText: String {
    url.absoluteString
  }
}

extension HttpTransaction: FilterableTransaction {
}

extension [FilterRule] {
  public func matches(
    _ transaction: some FilterableTransaction,
    searchMatch: ((TrafficSearchCondition) -> TrafficSearchAnswer?)? = nil,
  ) -> Bool {
    answer(for: transaction, searchMatch: searchMatch) == .met
  }

  public func answer(
    for transaction: some FilterableTransaction,
    searchMatch: ((TrafficSearchCondition) -> TrafficSearchAnswer?)? = nil,
  ) -> TrafficSearchAnswer {
    guard let first else { return .met }
    var searchMatch = searchMatch
    if searchMatch == nil, contains(where: { TrafficSearchCondition($0) != nil }) {
      let reader = TrafficSearchReader(transaction.searchSubject(for: searchConditions))
      searchMatch = { reader.answer($0) }
    }
    var result = first.answer(against: transaction, searchMatch: searchMatch)
    for index in indices.dropFirst() {
      let ruleResult = self[index].answer(against: transaction, searchMatch: searchMatch)
      switch self[index - 1].combinator {
      case .and:
        result = result.and(ruleResult)
      case .or:
        result = result.or(ruleResult)
      }
    }
    return result
  }
}
