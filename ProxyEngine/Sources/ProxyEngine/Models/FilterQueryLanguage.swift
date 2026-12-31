import Foundation

public enum FilterQueryLanguage {
  public static func serialize(_ rules: [FilterRule]) -> String {
    var parts = [String]()
    for (index, rule) in rules.enumerated() {
      parts.append(serialize(rule))
      if index < rules.count - 1 {
        parts.append(rule.combinator == .or ? "OR" : "AND")
      }
    }
    return parts.joined(separator: " ")
  }

  static func serialize(_ rule: FilterRule) -> String {
    let key = keyword(for: rule.property)
    if rule.property.propertyType == .boolean {
      return rule.operator == .isFalse ? "!\(key)" : key
    }
    return "\(key)\(symbol(for: rule.operator))\(quote(rule.value))"
  }

  public static func parse(_ query: String) -> [FilterRule] {
    parseCollectingUnrecognized(query).rules
  }

  public struct StrictParseError: Error, Equatable, Sendable {
    public let unrecognizedTokens: [String]

    public init(unrecognizedTokens: [String]) {
      self.unrecognizedTokens = unrecognizedTokens
    }
  }

  public static func parseStrict(_ query: String) throws(StrictParseError) -> [FilterRule] {
    let result = parseCollectingUnrecognized(query)
    guard result.unrecognized.isEmpty else {
      throw StrictParseError(unrecognizedTokens: result.unrecognized)
    }
    return result.rules
  }

  private static func parseCollectingUnrecognized(_ query: String) -> (rules: [FilterRule], unrecognized: [String]) {
    let tokens = tokenize(query)
    var rules = [FilterRule]()
    var unrecognized = [String]()
    var index = 0
    while index < tokens.count {
      guard let parsed = parseRule(tokens[index]) else {
        unrecognized.append(tokens[index])
        index += 1
        continue
      }
      var combinator = FilterCombinator.and
      if index + 1 < tokens.count, let next = self.combinator(from: tokens[index + 1]) {
        combinator = next
        if index + 2 == tokens.count {
          unrecognized.append(tokens[index + 1])
        }
        index += 2
      } else {
        index += 1
      }
      rules.append(FilterRule(property: parsed.property, operator: parsed.op, value: parsed.value, combinator: combinator))
    }
    return (rules, unrecognized)
  }

  static func parseRule(_ token: String) -> (property: FilterProperty, op: FilterOperator, value: String)? {
    if
      token.hasPrefix("!"), let property = property(forKeyword: String(token.dropFirst())),
      property.propertyType == .boolean {
      return (property, .isFalse, "")
    }
    for (kw, property) in keywordsByLengthDesc where token.hasPrefix(kw) {
      let remainder = String(token.dropFirst(kw.count))
      if property.propertyType == .boolean {
        if remainder.isEmpty {
          return (property, .isTrue, "")
        }
        continue
      }
      for (sym, op) in operatorsByLengthDesc where remainder.hasPrefix(sym) {
        return (property, op, unquote(String(remainder.dropFirst(sym.count))))
      }
      return nil
    }
    return nil
  }

  static func combinator(from token: String) -> FilterCombinator? {
    switch token {
    case "AND": .and
    case "OR": .or
    default: nil
    }
  }

  static func keyword(for property: FilterProperty) -> String {
    switch property {
    case .method: "method"
    case .status: "status"
    case .host: "host"
    case .path: "path"
    case .url: "url"
    case .contentType: "content-type"
    case .requestSize: "req-size"
    case .responseSize: "resp-size"
    case .duration: "duration"
    case .isWebSocket: "is-ws"
    case .isHTTPS: "is-https"
    case .isSentByLens: "is-lens"
    case .isDuplicate: "is-duplicate"
    case .isNPlusOne: "is-n-plus-one"
    case .requestHeader: "req-header"
    case .responseHeader: "resp-header"
    case .header: "header"
    case .requestBody: "req-body"
    case .responseBody: "resp-body"
    case .body: "body"
    }
  }

  static func property(forKeyword keyword: String) -> FilterProperty? {
    FilterProperty.allCases.first { self.keyword(for: $0) == keyword }
  }

  static let keywordsByLengthDesc: [(String, FilterProperty)] = FilterProperty.allCases
    .map { (keyword(for: $0), $0) }
    .sorted { $0.0.count > $1.0.count }

  static func symbol(for op: FilterOperator) -> String {
    switch op {
    case .is: ":"
    case .isNot: "!:"
    case .contains: "~"
    case .doesNotContain: "!~"
    case .startsWith: "^"
    case .endsWith: "$"
    case .matchesRegex: "=~"
    case .doesNotMatchRegex: "!=~"
    case .equals: "="
    case .greaterThan: ">"
    case .lessThan: "<"
    case .greaterThanOrEqual: ">="
    case .lessThanOrEqual: "<="
    case .isTrue, .isFalse: ""
    }
  }

  static let operatorsByLengthDesc: [(String, FilterOperator)] = [
    ("!=~", .doesNotMatchRegex),
    ("=~", .matchesRegex),
    (">=", .greaterThanOrEqual),
    ("<=", .lessThanOrEqual),
    ("!:", .isNot),
    ("!~", .doesNotContain),
    (":", .is),
    ("~", .contains),
    ("^", .startsWith),
    ("$", .endsWith),
    ("=", .equals),
    (">", .greaterThan),
    ("<", .lessThan),
  ]

  static func quote(_ value: String) -> String {
    let needsQuote = value.isEmpty || value.contains { $0 == "\"" || $0 == "\\" || $0.isWhitespace }
    guard needsQuote else { return value }
    let escaped = value
      .replacingOccurrences(of: "\\", with: "\\\\")
      .replacingOccurrences(of: "\"", with: "\\\"")
    return "\"\(escaped)\""
  }

  static func unquote(_ raw: String) -> String {
    guard raw.hasPrefix("\"") else { return raw }
    var result = ""
    var escaped = false
    for ch in raw.dropFirst() {
      if escaped {
        result.append(ch)
        escaped = false
      } else if ch == "\\" {
        escaped = true
      } else if ch == "\"" {
        break
      } else {
        result.append(ch)
      }
    }
    return result
  }

  static func tokenize(_ string: String) -> [String] {
    var tokens = [String]()
    var current = ""
    var inQuotes = false
    var escaped = false
    var hasContent = false

    for ch in string {
      if escaped {
        current.append(ch)
        escaped = false
        hasContent = true
      } else if ch == "\\" {
        current.append(ch)
        escaped = true
        hasContent = true
      } else if ch == "\"" {
        inQuotes.toggle()
        current.append(ch)
        hasContent = true
      } else if ch.isWhitespace, !inQuotes {
        if hasContent {
          tokens.append(current)
          current = ""
          hasContent = false
        }
      } else {
        current.append(ch)
        hasContent = true
      }
    }
    if hasContent {
      tokens.append(current)
    }
    return tokens
  }
}
