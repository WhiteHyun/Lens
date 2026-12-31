import Foundation

public struct TrafficFilter: Sendable, Equatable {
  public var searchText: String
  public var searchTarget: TrafficSearchTarget
  public var scope: TrafficScope
  public var statusCodeFilter: StatusCodeFilter
  public var selectedMethods: Set<String>
  public var hostFilter: String?
  public var clientFilter: TrafficClientID?
  public var clientAppFilter: TrafficClientApp.ID?
  public var contentTypeFilter: ContentType?
  public var showOnlyBreakpointed: Bool

  public var rules: [FilterRule]

  public init(
    searchText: String = "",
    searchTarget: TrafficSearchTarget = .urlAndHost,
    scope: TrafficScope = .all,
    statusCodeFilter: StatusCodeFilter = .all,
    selectedMethods: Set<String> = [],
    hostFilter: String? = nil,
    clientFilter: TrafficClientID? = nil,
    clientAppFilter: TrafficClientApp.ID? = nil,
    contentTypeFilter: ContentType? = nil,
    showOnlyBreakpointed: Bool = false,
    rules: [FilterRule] = [],
  ) {
    self.searchText = searchText
    self.searchTarget = searchTarget
    self.scope = scope
    self.statusCodeFilter = statusCodeFilter
    self.selectedMethods = selectedMethods
    self.hostFilter = hostFilter
    self.clientFilter = clientFilter
    self.clientAppFilter = clientAppFilter
    self.contentTypeFilter = contentTypeFilter
    self.showOnlyBreakpointed = showOnlyBreakpointed
    self.rules = rules
  }

  public var showsOnlyDuplicates: Bool {
    rules.contains { $0.property == .isDuplicate && $0.operator == .isTrue }
  }

  public mutating func setShowsOnlyDuplicates(_ isOn: Bool) {
    if isOn {
      guard !showsOnlyDuplicates else { return }
      if !rules.isEmpty {
        rules[rules.count - 1].combinator = .and
      }
      rules.append(FilterRule(property: .isDuplicate, operator: .isTrue))
    } else {
      rules.removeAll { $0.property == .isDuplicate && $0.operator == .isTrue }
    }
  }

  public var showsOnlyNPlusOne: Bool {
    rules.contains { $0.property == .isNPlusOne && $0.operator == .isTrue }
  }

  public mutating func setShowsOnlyNPlusOne(_ isOn: Bool) {
    if isOn {
      guard !showsOnlyNPlusOne else { return }
      if !rules.isEmpty {
        rules[rules.count - 1].combinator = .and
      }
      rules.append(FilterRule(property: .isNPlusOne, operator: .isTrue))
    } else {
      rules.removeAll { $0.property == .isNPlusOne && $0.operator == .isTrue }
    }
  }

  public mutating func removeRule(id: UUID) {
    guard let index = rules.firstIndex(where: { $0.id == id }) else { return }
    if index > 0 {
      rules[index - 1].combinator = rules[index].combinator
    }
    rules.remove(at: index)
  }

  public var searchRule: FilterRule? {
    guard !searchText.isEmpty, let property = searchTarget.property else { return nil }
    return FilterRule(property: property, operator: .contains, value: searchText)
  }

  public var searchConditions: [TrafficSearchCondition] {
    ((searchRule.map { [$0] } ?? []) + rules).searchConditions
  }

  public func matches(_ transaction: HttpTransaction) -> Bool {
    matches(transaction, searchMatch: nil)
  }

  public func answer(
    for transaction: HttpTransaction,
    searchMatch: @escaping (TrafficSearchCondition) -> TrafficSearchAnswer?,
  ) -> TrafficSearchAnswer {
    var readsUnfinished = false
    let kept = matches(transaction) { condition in
      let answer = searchMatch(condition)
      if answer == .unfinished {
        readsUnfinished = true
      }
      return answer
    }
    if kept {
      return .met
    }
    guard readsUnfinished else { return .notMet }
    let keptIfMatched = matches(transaction) { condition in
      let answer = searchMatch(condition)
      return answer == .unfinished ? .met : answer
    }
    return keptIfMatched ? .unfinished : .notMet
  }

  public func matches(
    _ transaction: HttpTransaction,
    searchMatch: ((TrafficSearchCondition) -> TrafficSearchAnswer?)?,
  ) -> Bool {
    if let searchRule {
      if !searchRule.evaluate(against: transaction, searchMatch: searchMatch) {
        return false
      }
    } else if !searchText.isEmpty {
      let url = transaction.url.absoluteString.lowercased()
      let host = transaction.host.lowercased()
      let query = searchText.lowercased()
      if !url.contains(query), !host.contains(query) {
        return false
      }
    }

    if !scope.matches(transaction) {
      return false
    }

    if let statusCode = transaction.statusCode {
      switch statusCodeFilter {
      case .all:
        break

      case .informational:
        if statusCode < 100 || statusCode >= 200 {
          return false
        }

      case .success:
        if statusCode < 200 || statusCode >= 300 {
          return false
        }

      case .redirection:
        if statusCode < 300 || statusCode >= 400 {
          return false
        }

      case .clientError:
        if statusCode < 400 || statusCode >= 500 {
          return false
        }

      case .serverError:
        if statusCode < 500 || statusCode >= 600 {
          return false
        }

      case let .specificCode(code):
        if statusCode != code {
          return false
        }
      }
    } else if statusCodeFilter != .all {
      return false
    }

    if !selectedMethods.isEmpty, !selectedMethods.contains(transaction.method.uppercased()) {
      return false
    }

    if let host = hostFilter, transaction.host != host {
      return false
    }

    if !transaction.isSent(by: clientFilter, app: clientAppFilter) {
      return false
    }

    if let expectedType = contentTypeFilter {
      if !transaction.contentType.matches(expectedType) {
        return false
      }
    }

    if
      showOnlyBreakpointed,
      !transaction.isBreakpointed,
      !transaction.appliedRules.contains(where: { $0.kind == .breakpoint }) {
      return false
    }

    if !rules.matches(transaction, searchMatch: searchMatch) {
      return false
    }

    return true
  }
}

public enum TrafficSearchTarget: String, CaseIterable, Sendable {
  case urlAndHost
  case headers
  case bodies

  public var property: FilterProperty? {
    switch self {
    case .urlAndHost: nil
    case .headers: .header
    case .bodies: .body
    }
  }
}

public enum StatusCodeFilter: Sendable, Equatable {
  case all
  case informational
  case success
  case redirection
  case clientError
  case serverError
  case specificCode(Int)
}
