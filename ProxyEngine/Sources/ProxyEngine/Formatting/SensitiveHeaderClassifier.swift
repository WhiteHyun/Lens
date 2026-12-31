import Foundation

public enum SensitiveHeaderClassifier {
  public static let sensitiveHeaderNames: Set<String> = [
    "authorization",
    "proxy-authorization",
    "cookie",
    "set-cookie",
    "x-api-key",
    "x-auth-token",
    "x-access-token",
    "x-session-token",
    "x-refresh-token",
    "x-csrf-token",
    "x-xsrf-token",
    "api-key",
    "apikey",
  ]

  public static let sensitiveSuffixes: [String] = [
    "-token",
    "-secret",
    "-key",
    "-credential",
    "-credentials",
    "-password",
    "-signature",
  ]

  public static func isSensitive(headerName: String) -> Bool {
    let lower = headerName.lowercased()
    if sensitiveHeaderNames.contains(lower) {
      return true
    }
    for suffix in sensitiveSuffixes where lower.hasSuffix(suffix) {
      return true
    }
    return false
  }

  public static func maskedValue(_ value: String) -> String {
    let count = value.count
    if count == 0 {
      return "(empty)"
    }
    let dots = String(repeating: "•", count: min(8, max(4, count / 4)))
    return "\(dots)  \(count) chars"
  }
}
