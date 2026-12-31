import Foundation
import ProxyEngine

struct Redactor {
  let policy: RedactionPolicy

  static let placeholder = "[REDACTED]"

  private static let sensitiveQueryNames: Set<String> = [
    "token",
    "access_token",
    "refresh_token",
    "id_token",
    "api_key",
    "apikey",
    "key",
    "secret",
    "client_secret",
    "password",
    "passwd",
    "signature",
    "sig",
    "code",
    "auth",
    "session",
    "sessionid",
    "jwt",
  ]

  private static let sensitiveQuerySuffixes = ["_token", "-token", "_key", "_secret", "_password", "_signature"]

  func url(_ url: URL) -> String {
    let raw = url.absoluteString
    guard policy.isEnabled, let queryStart = raw.firstIndex(of: "?") else { return raw }

    let afterQuestion = raw.index(after: queryStart)
    let fragmentStart = raw[afterQuestion...].firstIndex(of: "#") ?? raw.endIndex
    let query = raw[afterQuestion ..< fragmentStart]
    let redactedQuery = query
      .split(separator: "&", omittingEmptySubsequences: false)
      .map(redactQueryItem)
      .joined(separator: "&")
    return String(raw[..<afterQuestion]) + redactedQuery + String(raw[fragmentStart...])
  }

  func fieldValue(name: String, value: String) -> String {
    policy.isEnabled && Self.isSensitiveQueryName(name.lowercased()) ? Self.placeholder : value
  }

  func credential(_ value: String) -> String {
    guard policy.isEnabled, !value.isEmpty else { return value }
    let withoutVariables = value.replacing(/\{\{\s*[\p{L}\p{N}_.\-]+\s*\}\}/, with: "")
    guard !withoutVariables.trimmingCharacters(in: .whitespaces).isEmpty else { return value }
    return Self.masked(value)
  }

  func headerValue(name: String, value: String) -> String {
    guard policy.isEnabled, isSensitiveHeader(name) else { return value }
    switch name.lowercased() {
    case "authorization", "proxy-authorization":
      guard let space = value.firstIndex(of: " ") else { return Self.masked(value) }
      return "\(value[..<space]) \(Self.masked(String(value[value.index(after: space)...])))"

    case "cookie":
      return value
        .split(separator: ";")
        .map { Self.maskedCookiePair($0.trimmingCharacters(in: .whitespaces)) }
        .joined(separator: "; ")

    case "set-cookie":
      var segments = value.split(separator: ";", omittingEmptySubsequences: false).map(String.init)
      if let first = segments.first {
        segments[0] = Self.maskedCookiePair(first.trimmingCharacters(in: .whitespaces))
      }
      return segments.joined(separator: ";")

    default:
      return Self.masked(value)
    }
  }

  private func isSensitiveHeader(_ name: String) -> Bool {
    SensitiveHeaderClassifier.isSensitive(headerName: name)
      || policy.extraHeaderNames.contains { $0.caseInsensitiveCompare(name) == .orderedSame }
  }

  private static func masked(_ value: String) -> String {
    "[REDACTED len=\(value.count)]"
  }

  private static func maskedCookiePair(_ pair: String) -> String {
    guard let equals = pair.firstIndex(of: "=") else { return pair }
    return "\(pair[..<equals])=\(placeholder)"
  }

  private func redactQueryItem(_ item: Substring) -> String {
    guard let equals = item.firstIndex(of: "=") else { return String(item) }
    let name = item[..<equals]
    let decodedName = (name.removingPercentEncoding ?? String(name)).lowercased()
    guard Self.isSensitiveQueryName(decodedName) else { return String(item) }
    return "\(name)=\(Self.placeholder)"
  }

  private static func isSensitiveQueryName(_ name: String) -> Bool {
    sensitiveQueryNames.contains(name) || sensitiveQuerySuffixes.contains { name.hasSuffix($0) }
  }
}
