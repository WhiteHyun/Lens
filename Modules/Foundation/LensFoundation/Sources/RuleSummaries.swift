import Foundation
import ProxyEngine

public enum MapLocalRuleSummary {
  public nonisolated static let commonStatusPhrases: [Int: String] = [
    200: "OK",
    201: "Created",
    202: "Accepted",
    204: "No Content",
    301: "Moved Permanently",
    302: "Found",
    304: "Not Modified",
    400: "Bad Request",
    401: "Unauthorized",
    403: "Forbidden",
    404: "Not Found",
    409: "Conflict",
    422: "Unprocessable Content",
    429: "Too Many Requests",
    500: "Internal Server Error",
    502: "Bad Gateway",
    503: "Service Unavailable",
    504: "Gateway Timeout",
  ]

  public nonisolated static func searchableText(_ rule: MapLocalRule) -> [String] {
    var text = [
      rule.name,
      rule.matchPattern ?? "",
      rule.matchMethod ?? "",
      rule.responseContentType ?? "",
      rule.responseSource.rawValue,
    ]
    if rule.responseSource == .localFile {
      text.append(rule.localPath)
    }
    return text
  }

  public nonisolated static func filteredRules(_ rules: [MapLocalRule], searchText: String) -> [MapLocalRule] {
    let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !query.isEmpty else { return rules }
    return rules.filter { rule in
      searchableText(rule).contains { $0.localizedCaseInsensitiveContains(query) }
    }
  }

  public nonisolated static func displayName(for rule: MapLocalRule, locale: Locale = .current) -> String {
    let status = commonStatusPhrases[rule.statusCode].map { "\(rule.statusCode) \($0)" }
      ?? "\(rule.statusCode)"
    let pattern = rule.matchPattern?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let prefix = "\((rule.matchMethod ?? "Any").uppercased()) \(pattern) → \(status) · "
    let sources = rule.responseSource == .inlineBody
      ? ["Inline JSON", "Inline Body"]
      : [rule.localPath.isEmpty ? "Local File" : URL(fileURLWithPath: rule.localPath).lastPathComponent]
    guard sources.contains(where: { rule.name == prefix + $0 }) else { return rule.name }
    if rule.responseSource == .inlineBody {
      return catalogText("Return \(status)", in: locale)
    }
    let file = rule.localPath.isEmpty ? catalogText("Local File", in: locale) : sources[0]
    return catalogText("Serve \(file)", in: locale)
  }
}

public enum BreakpointRuleSummary {
  public nonisolated static func generatedName(for rule: BreakpointRule) -> String {
    "\(RuleMatchSummary.text(rule.matchMethod, rule.matchPattern, rule.matchMode)) → Pause \(pausePhase(rule))"
  }

  public nonisolated static func displayName(for rule: BreakpointRule, locale: Locale = .current) -> String {
    rule.name == generatedName(for: rule) ? effect(rule, locale: locale) : rule.name
  }

  public nonisolated static func effect(_ rule: BreakpointRule, locale: Locale = .current) -> String {
    if rule.interceptRequest, rule.interceptResponse {
      return catalogText("Pause request & response", in: locale)
    }
    return rule.interceptRequest ? catalogText("Pause request", in: locale) : catalogText("Pause response", in: locale)
  }

  public nonisolated static func pausePhase(_ rule: BreakpointRule) -> String {
    if rule.interceptRequest, rule.interceptResponse {
      return "request & response"
    }
    return rule.interceptRequest ? "request" : "response"
  }
}

public enum RuleMatchSummary {
  public nonisolated static func text(_ method: String?, _ pattern: String?, _ mode: MatchMode) -> String {
    "\((method ?? "Any").uppercased()) \(patternText(pattern, mode: mode))"
  }

  public nonisolated static func displayText(
    _ method: String?,
    _ pattern: String?,
    _ mode: MatchMode,
    locale: Locale = .current,
    readable: Bool = true,
  ) -> String {
    "\((method ?? "Any").uppercased()) \(displayPatternText(pattern, mode: mode, locale: locale, readable: readable))"
  }

  public nonisolated static func displayPatternText(
    _ pattern: String?,
    mode: MatchMode,
    locale: Locale = .current,
    readable: Bool = true,
  ) -> String {
    let trimmed = pattern?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    guard !trimmed.isEmpty else { return catalogText("Any URL", in: locale) }
    guard mode == .regex else { return trimmed }
    return (readable ? readableRegex(trimmed) : nil) ?? catalogText("regex: \(trimmed)", in: locale)
  }

  public nonisolated static func readableRegex(_ pattern: String) -> String? {
    guard pattern.hasPrefix("^") else { return nil }
    var rest = Substring(pattern.dropFirst())
    guard let suffix = ["/?(?:\\?.*)?$", "(?:\\?.*)?$", "/?$", "$"].first(where: rest.hasSuffix) else {
      return nil
    }
    rest = rest.dropLast(suffix.count)
    let hostPart: Substring
    if rest.hasPrefix("(?:"), let close = rest.firstIndex(of: ")") {
      hostPart = rest[rest.index(rest.startIndex, offsetBy: 3) ..< close]
      rest = rest[rest.index(after: close)...]
    } else {
      let slash = rest.firstIndex(of: "/") ?? rest.endIndex
      hostPart = rest[..<slash]
      rest = rest[slash...]
      guard !hostPart.contains("|") else { return nil }
    }
    let hosts = hostPart.split(separator: "|").map { $0.replacingOccurrences(of: "\\.", with: ".") }
    let path = rest
      .replacingOccurrences(of: "\\.", with: ".")
      .replacingOccurrences(of: "\\-", with: "-")
      .replacingOccurrences(of: "[^/?#]+", with: "\u{0}")
    guard
      !hosts.isEmpty, hosts.allSatisfy(isHost),
      path.isEmpty || path.hasPrefix("/"),
      !path.contains(where: { "\\()[]{}*+?|^$".contains($0) })
    else { return nil }
    let hostList = hosts.joined(separator: ", ")
    let shownPath = path.replacingOccurrences(of: "\u{0}", with: "*")
    return path.isEmpty ? hostList : "\(shownPath) · \(hostList)"
  }

  private nonisolated static func isHost(_ text: String) -> Bool {
    let parts = text.split(separator: ":", omittingEmptySubsequences: false)
    guard parts.count <= 2, let name = parts.first, !name.isEmpty else { return false }
    if parts.count == 2, parts[1].isEmpty || !parts[1].allSatisfy(\.isNumber) {
      return false
    }
    let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ".-"))
    return name.unicodeScalars.allSatisfy(allowed.contains) && (name.contains(".") || name == "localhost")
  }

  public nonisolated static func patternText(_ pattern: String?, mode: MatchMode) -> String {
    let trimmed = pattern?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    guard !trimmed.isEmpty else { return "Any URL" }
    return mode == .regex ? "regex: \(trimmed)" : trimmed
  }
}

public enum RewriteRuleSummary {
  public nonisolated static func searchableText(_ rule: RewriteRule) -> [String] {
    [rule.name, rule.matchPattern ?? "", rule.matchMethod ?? ""]
  }

  public nonisolated static func filteredRules(_ rules: [RewriteRule], searchText: String) -> [RewriteRule] {
    let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !query.isEmpty else { return rules }
    return rules.filter { rule in
      searchableText(rule).contains { $0.localizedCaseInsensitiveContains(query) }
    }
  }

  public nonisolated static func generatedName(for rule: RewriteRule) -> String {
    "\(RuleMatchSummary.text(rule.matchMethod, rule.matchPattern, rule.matchMode)) → \(action(rule))"
  }

  public nonisolated static func displayName(for rule: RewriteRule, locale: Locale = .current) -> String {
    rule.name == generatedName(for: rule) ? displayAction(rule, locale: locale) : rule.name
  }

  public nonisolated static func displayAction(_ rule: RewriteRule, locale: Locale = .current) -> String {
    guard let action = rule.actions.first else { return catalogText("No actions", in: locale) }
    let summary =
      switch action.type {
      case .addHeader: catalogText("Add \(action.headerName)", in: locale)

      case .removeHeader: catalogText("Remove \(action.headerName)", in: locale)

      case .modifyHeader: catalogText("Set \(action.headerName)", in: locale)

      case .replaceBody:
        action.phase == .request
          ? catalogText("Replace request body", in: locale)
          : catalogText("Replace response body", in: locale)

      case .modifyBody:
        action.phase == .request
          ? catalogText("Modify request body", in: locale)
          : catalogText("Modify response body", in: locale)

      case .modifyURL: catalogText("Modify URL", in: locale)

      case .setStatusCode: catalogText("Return \(String(action.statusCode))", in: locale)
      }
    return rule.actions.count == 1 ? summary : catalogText("\(summary) + \(String(rule.actions.count - 1)) more", in: locale)
  }

  public nonisolated static func action(_ rule: RewriteRule) -> String {
    guard let action = rule.actions.first else { return "No actions" }
    let summary =
      switch action.type {
      case .addHeader: "Add \(action.headerName)"
      case .removeHeader: "Remove \(action.headerName)"
      case .modifyHeader: "Set \(action.headerName)"
      case .replaceBody: "Replace \(action.phase.rawValue) body"
      case .modifyBody: "Modify \(action.phase.rawValue) body"
      case .modifyURL: "Modify URL"
      case .setStatusCode: "Return \(action.statusCode)"
      }
    return rule.actions.count == 1 ? summary : "\(summary) + \(rule.actions.count - 1) more"
  }
}
