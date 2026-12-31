import Foundation

public enum PatternMatcher {
  private static let regexCache: RegexCache = .init()

  public static func matches(fullURL: String, pattern: String, mode: MatchMode) -> Bool {
    let strippedPattern = stripScheme(pattern)
    if matches(string: fullURL, pattern: strippedPattern, mode: mode) {
      return true
    }
    guard
      !strippedPattern.utf8.allSatisfy({ $0 < 0x80 }),
      let readable = withHostInItsOwnScript(fullURL)
    else { return false }
    return matches(string: readable, pattern: strippedPattern, mode: mode)
  }

  private static func matches(string: String, pattern: String, mode: MatchMode) -> Bool {
    switch mode {
    case .glob:
      matchesGlob(string: string, pattern: pattern)
    case .regex:
      matchesRegex(string: string, pattern: pattern)
    }
  }

  static func withHostInItsOwnScript(_ fullURL: String) -> String? {
    let authority = fullURL.prefix { $0 != "/" && $0 != "?" && $0 != "#" }
    let address = authority.lastIndex(of: "@").map { authority[authority.index(after: $0)...] } ?? authority
    let host = address.hasPrefix("[") ? address : address.prefix { $0 != ":" }
    guard let unicode = InspectedHosts.unicodeName(of: host.lowercased()) else { return nil }
    return fullURL[..<host.startIndex] + unicode + fullURL[host.endIndex...]
  }

  public static func constructFullURL(host: String, uri: String) -> String {
    if uri.hasPrefix("http://") {
      String(uri.dropFirst("http://".count))
    } else if uri.hasPrefix("https://") {
      String(uri.dropFirst("https://".count))
    } else {
      host + uri
    }
  }

  static func stripScheme(_ string: String) -> String {
    if string.hasPrefix("https://") {
      return String(string.dropFirst("https://".count))
    } else if string.hasPrefix("http://") {
      return String(string.dropFirst("http://".count))
    }
    return string
  }

  static func matchesGlob(string: String, pattern: String) -> Bool {
    var regexPattern = ""
    for char in pattern {
      switch char {
      case "*":
        regexPattern += ".*"
      case "?":
        regexPattern += "."
      case ".", "+", "^", "$", "|", "{", "}", "[", "]", "(", ")", "\\":
        regexPattern += "\\\(char)"
      default:
        regexPattern += String(char)
      }
    }
    regexPattern = "(?i)^\(regexPattern)$"

    guard let regex = cachedRegex(pattern: regexPattern) else {
      return false
    }
    return (try? regex.wholeMatch(in: string)) != nil
  }

  static func matchesRegex(string: String, pattern: String) -> Bool {
    let caseInsensitivePattern = "(?i)" + pattern
    guard let regex = cachedRegex(pattern: caseInsensitivePattern) else {
      return false
    }
    return (try? regex.firstMatch(in: string)) != nil
  }

  private static func cachedRegex(pattern: String) -> Regex<AnyRegexOutput>? {
    regexCache.regex(for: pattern)
  }
}

private final class RegexCache: Sendable {
  private let lock: NSLock = .init()
  private nonisolated(unsafe) var storage: [String: Regex<AnyRegexOutput>] = [:]

  func regex(for pattern: String) -> Regex<AnyRegexOutput>? {
    lock.lock()
    if let cached = storage[pattern] {
      lock.unlock()
      return cached
    }
    lock.unlock()

    guard let compiled = try? Regex(pattern) else {
      return nil
    }

    lock.lock()
    storage[pattern] = compiled
    lock.unlock()
    return compiled
  }
}
