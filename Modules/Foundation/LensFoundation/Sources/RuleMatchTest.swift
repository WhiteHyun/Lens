import Foundation
import ProxyEngine

public nonisolated struct RuleMatchTest: Equatable, Sendable {
  public let pattern: String?
  public let method: String?
  public let mode: MatchMode

  public init(pattern: String? = nil, method: String? = nil, mode: MatchMode) {
    self.pattern = pattern
    self.method = method
    self.mode = mode
  }

  public var isPatternValid: Bool {
    guard let pattern, !pattern.isEmpty, mode == .regex else { return true }
    let schemeFreePattern = PatternMatcher.constructFullURL(host: "", uri: pattern)
    return (try? Regex("(?i)" + schemeFreePattern)) != nil
  }

  func matches(_ request: RuleRequest) -> Bool {
    if let method, !method.isEmpty, method.uppercased() != request.method.uppercased() {
      return false
    }
    guard let pattern, !pattern.isEmpty else { return true }
    return PatternMatcher.matches(fullURL: request.matchingURL, pattern: pattern, mode: mode)
  }

  public func evaluate(url input: String, method requestMethod: String) -> RuleMatchTestResult {
    let input = input.trimmingCharacters(in: .whitespacesAndNewlines)
    guard
      var components = URLComponents(string: input),
      let scheme = components.scheme?.lowercased(),
      ["http", "https"].contains(scheme),
      let host = components.host, !host.isEmpty,
      components.user == nil, components.password == nil
    else {
      return .invalidURL
    }
    components.scheme = scheme
    components.fragment = nil
    if scheme == "https", components.port == 443 {
      components.port = nil
    }
    if components.path.isEmpty {
      components.path = "/"
    }
    guard let absoluteURL = components.url?.absoluteString else { return .invalidURL }

    guard isPatternValid else { return .invalidPattern }
    if let method, !method.isEmpty, method.uppercased() != requestMethod.uppercased() {
      return .methodMismatch(expected: method.uppercased(), actual: requestMethod.uppercased())
    }
    let fullURL = PatternMatcher.constructFullURL(host: host, uri: absoluteURL)
    if
      let pattern, !pattern.isEmpty,
      !PatternMatcher.matches(fullURL: fullURL, pattern: pattern, mode: mode) {
      return .urlMismatch(mode)
    }
    return .matched
  }
}

public nonisolated enum RuleMatchTestResult: Equatable, Sendable {
  case matched
  case methodMismatch(expected: String, actual: String)
  case urlMismatch(MatchMode)
  case invalidURL
  case invalidPattern

  public var title: String {
    switch self {
    case .matched: String(localized: "Matches")
    case .methodMismatch, .urlMismatch: String(localized: "Does Not Match")
    case .invalidURL: String(localized: "Check URL")
    case .invalidPattern: String(localized: "Check Pattern")
    }
  }

  public var detail: String {
    switch self {
    case .matched:
      String(localized: "The URL and method match this draft.")
    case let .methodMismatch(expected, actual):
      String(localized: "This rule expects \(expected); the test request uses \(actual).")
    case .urlMismatch(.glob):
      String(localized: "The URL does not match the whole wildcard pattern. Use * to match extra characters.")
    case .urlMismatch(.regex):
      String(localized: "The regular expression did not match any part of this URL.")
    case .invalidURL:
      String(localized: "Enter a full HTTP or HTTPS URL, such as https://api.example.com/users.")
    case .invalidPattern:
      String(localized: "Fix the regular expression in the URL pattern.")
    }
  }
}
