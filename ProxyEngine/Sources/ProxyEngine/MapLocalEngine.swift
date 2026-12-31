import Foundation

public struct MapLocalMatchCount: Equatable, Sendable, Codable {
  public var used: Int
  public var limit: Int

  public init(used: Int, limit: Int) {
    self.used = used
    self.limit = limit
  }
}

@Observable
@MainActor
public final class MapLocalEngine {
  public var rules: [MapLocalRule] = [] {
    didSet { refillMatchCounts(since: oldValue, inactive: inactiveRuleIDs) }
  }

  public var inactiveRuleIDs: Set<UUID> = [] {
    didSet { refillMatchCounts(since: rules, inactive: oldValue) }
  }

  public var deviceTargets: RuleDeviceTargets = .init()

  public private(set) var matchCounts: [UUID: MapLocalMatchCount] = [:]

  public init() {
  }

  public func claimMatchingRule(
    fullURL: String,
    method: String,
    sentBy sender: TrafficClientID = .unknown,
  ) -> MapLocalRule? {
    guard let rule = matchingRule(fullURL: fullURL, method: method, sentBy: sender) else { return nil }
    if let limit = rule.matchLimit {
      matchCounts[rule.id, default: MapLocalMatchCount(used: 0, limit: limit)].used += 1
    }
    return rule
  }

  public func matchesLeft(for rule: MapLocalRule) -> Int? {
    guard let limit = rule.matchLimit else { return nil }
    return max(0, limit - (matchCounts[rule.id]?.used ?? 0))
  }

  public func resetMatchCounts(for ruleIDs: Set<UUID>) {
    for id in ruleIDs {
      matchCounts[id] = nil
    }
  }

  public func restoreMatchCounts(_ counts: [UUID: MapLocalMatchCount]) {
    let limits = Dictionary(rules.map { ($0.id, $0.matchLimit) }, uniquingKeysWith: { first, _ in first })
    for (id, count) in counts {
      if let limit = limits[id], limit != count.limit {
        continue
      }
      matchCounts[id] = MapLocalMatchCount(used: max(0, count.used), limit: count.limit)
    }
  }

  public func forgetMatchCounts(except ruleIDs: Set<UUID>) {
    matchCounts = matchCounts.filter { ruleIDs.contains($0.key) }
  }

  private func refillMatchCounts(since oldRules: [MapLocalRule], inactive oldInactive: Set<UUID>) {
    guard !matchCounts.isEmpty else { return }
    let applied = Dictionary(
      oldRules.map { ($0.id, $0.isEnabled && !oldInactive.contains($0.id)) },
      uniquingKeysWith: { first, _ in first },
    )
    for rule in rules {
      guard let count = matchCounts[rule.id] else { continue }
      let applies = rule.isEnabled && !inactiveRuleIDs.contains(rule.id)
      if rule.matchLimit != count.limit || (applied[rule.id] == false && applies) {
        matchCounts[rule.id] = nil
      }
    }
  }

  public func matchingRule(
    fullURL: String,
    method: String,
    sentBy sender: TrafficClientID = .unknown,
  ) -> MapLocalRule? {
    for rule in rules where rule.isEnabled && !inactiveRuleIDs.contains(rule.id) {
      guard deviceTargets.applies(rule.id, to: sender) else { continue }

      if !rule.hasValidResponseSource {
        continue
      }

      if matchesLeft(for: rule) == 0 {
        continue
      }

      if let pattern = rule.matchPattern, !pattern.isEmpty {
        if !PatternMatcher.matches(fullURL: fullURL, pattern: pattern, mode: rule.matchMode) {
          continue
        }
      }

      if let ruleMethod = rule.matchMethod, !ruleMethod.isEmpty {
        if method.uppercased() != ruleMethod.uppercased() {
          continue
        }
      }

      return rule
    }
    return nil
  }

  public nonisolated static func mimeType(forExtension ext: String) -> String {
    switch ext.lowercased() {
    case "json":
      "application/json"
    case "html", "htm":
      "text/html"
    case "xml":
      "application/xml"
    case "js":
      "application/javascript"
    case "css":
      "text/css"
    case "txt":
      "text/plain"
    case "png":
      "image/png"
    case "jpg", "jpeg":
      "image/jpeg"
    case "gif":
      "image/gif"
    case "svg":
      "image/svg+xml"
    case "webp":
      "image/webp"
    case "pdf":
      "application/pdf"
    default:
      "application/octet-stream"
    }
  }

  public nonisolated static func mimeType(fromBody body: String) -> String {
    let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
    if
      (trimmed.hasPrefix("{") && trimmed.hasSuffix("}"))
      || (trimmed.hasPrefix("[") && trimmed.hasSuffix("]")) {
      return "application/json"
    }
    if trimmed.hasPrefix("<?xml") {
      return "application/xml"
    }
    if trimmed.hasPrefix("<!DOCTYPE") || trimmed.hasPrefix("<html") {
      return "text/html"
    }
    return "text/plain"
  }
}

extension MapLocalRule {
  public var hasValidResponseSource: Bool {
    switch responseSource {
    case .localFile:
      !localPath.trimmingCharacters(in: .whitespaces).isEmpty
    case .inlineBody:
      responseBody != nil
    }
  }
}
