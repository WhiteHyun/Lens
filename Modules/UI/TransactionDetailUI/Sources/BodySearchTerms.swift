import Foundation
import ProxyEngine
import SwiftUI

public nonisolated struct BodySearchTerm: Hashable, Sendable {
  public enum Kind: Hashable, Sendable {
    case contains
    case equals
    case prefix
    case suffix
    case regex

    init?(_ filterOperator: FilterOperator) {
      switch filterOperator {
      case .contains: self = .contains
      case .is: self = .equals
      case .startsWith: self = .prefix
      case .endsWith: self = .suffix
      case .matchesRegex: self = .regex
      case .isNot, .doesNotContain, .doesNotMatchRegex, .equals, .greaterThan, .lessThan, .greaterThanOrEqual,
           .lessThanOrEqual, .isTrue, .isFalse:
        return nil
      }
    }
  }

  public var kind: Kind
  public var value: String

  public init(kind: Kind, value: String) {
    self.kind = kind
    self.value = value
  }
}

public nonisolated struct BodySearchTerms: Equatable, Sendable {
  public static let limit = 3

  public var request: [BodySearchTerm] = []
  public var response: [BodySearchTerm] = []

  public init() {
  }

  public init(rules: [FilterRule]) {
    for rule in rules {
      guard !rule.value.isEmpty, let kind = BodySearchTerm.Kind(rule.operator) else { continue }
      let term = BodySearchTerm(kind: kind, value: rule.value)
      switch rule.property {
      case .requestBody:
        Self.add(term, to: &request)

      case .responseBody:
        Self.add(term, to: &response)

      case .body:
        Self.add(term, to: &request)
        Self.add(term, to: &response)

      default:
        break
      }
    }
  }

  public init(filter: TrafficFilter) {
    self.init(rules: (filter.searchRule.map { [$0] } ?? []) + filter.rules)
  }

  private static func add(_ term: BodySearchTerm, to terms: inout [BodySearchTerm]) {
    guard terms.count < limit, !terms.contains(term) else { return }
    terms.append(term)
  }
}

extension EnvironmentValues {
  @Entry public var bodySearchTerms: BodySearchTerms = .init()
}

public nonisolated struct BodySearchMatches: Equatable, Sendable {
  public static let limit = 500

  public var ranges: [NSRange] = []
  public var isTruncated = false
}

public nonisolated enum BodySearchMatcher {
  static func timeLimit(forLength length: Int) -> Duration {
    .milliseconds(250) + .nanoseconds(100 * length)
  }

  public static func matches(
    of terms: [BodySearchTerm],
    in text: String,
    from start: Int = 0,
    limit: Int = BodySearchMatches.limit,
    isCancelled: () -> Bool = { false },
  ) -> BodySearchMatches {
    let string = text as NSString
    guard !terms.isEmpty, start >= 0, start < string.length else { return BodySearchMatches() }
    let searched = NSRange(location: start, length: string.length - start)
    var found = [NSRange]()
    for term in terms {
      guard !isCancelled() else { return BodySearchMatches() }
      found += ranges(of: term, in: string, range: searched, limit: limit + 1, isCancelled: isCancelled)
    }
    found.sort { ($0.location, $1.length) < ($1.location, $0.length) }
    var kept = [NSRange]()
    for range in found where range.length > 0 {
      if let last = kept.last, range.location < NSMaxRange(last) {
        continue
      }
      kept.append(range)
    }
    return BodySearchMatches(ranges: Array(kept.prefix(limit)), isTruncated: kept.count > limit)
  }

  @concurrent
  static func search(
    _ terms: [BodySearchTerm],
    in text: String,
    from start: Int,
  ) async -> BodySearchMatches {
    matches(of: terms, in: text, from: start, isCancelled: { Task.isCancelled })
  }

  private static func ranges(
    of term: BodySearchTerm,
    in string: NSString,
    range searched: NSRange,
    limit: Int,
    isCancelled: () -> Bool,
  ) -> [NSRange] {
    switch term.kind {
    case .contains:
      var found = [NSRange]()
      var remaining = searched
      while found.count < limit, remaining.length > 0 {
        let match = string.range(of: term.value, options: [.caseInsensitive], range: remaining)
        guard match.location != NSNotFound, match.length > 0 else { break }
        found.append(match)
        remaining = NSRange(location: NSMaxRange(match), length: NSMaxRange(searched) - NSMaxRange(match))
      }
      return found

    case .equals:
      let isSame = string.compare(term.value, options: [.caseInsensitive], range: searched) == .orderedSame
      return isSame ? [searched] : []

    case .prefix:
      let match = string.range(of: term.value, options: [.caseInsensitive, .anchored], range: searched)
      return match.location == NSNotFound ? [] : [match]

    case .suffix:
      let match = string.range(of: term.value, options: [.caseInsensitive, .anchored, .backwards], range: searched)
      return match.location == NSNotFound ? [] : [match]

    case .regex:
      return regexRanges(of: term.value, in: string, range: searched, limit: limit, isCancelled: isCancelled)
    }
  }

  private static func regexRanges(
    of pattern: String,
    in string: NSString,
    range searched: NSRange,
    limit: Int,
    isCancelled: () -> Bool,
  ) -> [NSRange] {
    guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
    let clock = ContinuousClock()
    let deadline = clock.now + timeLimit(forLength: searched.length)
    var found = [NSRange]()
    var reports = 0
    regex.enumerateMatches(in: string as String, options: [.reportProgress], range: searched) { result, _, stop in
      if let result {
        if result.range.length > 0 {
          found.append(result.range)
        }
        if found.count >= limit {
          stop.pointee = true
        }
        return
      }
      reports += 1
      if reports.isMultiple(of: 16), isCancelled() || clock.now > deadline {
        stop.pointee = true
      }
    }
    return found
  }
}
