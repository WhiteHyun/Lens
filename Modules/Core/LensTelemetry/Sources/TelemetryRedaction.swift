import Foundation

public enum TelemetryRedaction {
  private static let patterns: [(NSRegularExpression, String)] = [
    (#"[A-Za-z][A-Za-z0-9+.\-]*://[^\s"'<>]+"#, "<url>"),
    (#"\beyJ[A-Za-z0-9_\-]+\.[A-Za-z0-9_\-]+\.[A-Za-z0-9_\-]*"#, "<token>"),
    (#"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}"#, "<email>"),
    (#"\b(?:\d{1,3}\.){3}\d{1,3}(?::\d{1,5})?\b"#, "<ip>"),
    (
      #"\b(?:[A-Za-z0-9](?:[A-Za-z0-9\-]{0,61}[A-Za-z0-9])?\.)+(?:com|net|org|io|dev|app|co|ai|kr|jp|cn|de|uk|us|eu|me|sh|so|gg|tv|xyz|info|biz|cloud|local|localhost|internal|corp|lan|home|test|example)(?::\d{1,5})?\b"#,
      "<host>",
    ),
  ].map { pattern, replacement in
    // swiftlint:disable:next force_try
    (try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive]), replacement)
  }

  // swiftlint:disable:next force_try
  private static let lowercaseHost = try! NSRegularExpression(
    pattern: #"\b(?:[a-z0-9](?:[a-z0-9\-]{0,61}[a-z0-9])?\.)+([a-z]{2,24})(?::\d{1,5})?\b"#
  )

  static let fileExtensions: Set<String> = [
    "swift",
    "h",
    "m",
    "mm",
    "c",
    "cc",
    "cpp",
    "json",
    "plist",
    "strings",
    "xcstrings",
    "txt",
    "log",
    "md",
    "dylib",
    "framework",
    "bundle",
    "xib",
    "nib",
    "storyboard",
    "sqlite",
    "db",
    "png",
    "jpg",
    "pdf",
    "zip",
  ]

  public static func scrub(_ text: String) -> String {
    let listed = patterns.reduce(text) { text, rule in
      let (expression, replacement) = rule
      let range = NSRange(text.startIndex..., in: text)
      return expression.stringByReplacingMatches(in: text, range: range, withTemplate: replacement)
    }
    return scrubLowercaseHosts(listed)
  }

  private static func scrubLowercaseHosts(_ text: String) -> String {
    var result = text
    let matches = lowercaseHost.matches(in: text, range: NSRange(text.startIndex..., in: text))
    for match in matches.reversed() {
      guard
        let range = Range(match.range, in: text),
        let tld = Range(match.range(at: 1), in: text),
        !fileExtensions.contains(String(text[tld]))
      else { continue }
      result.replaceSubrange(range, with: "<host>")
    }
    return result
  }

  public static func scrubUserPath(_ path: String?) -> String? {
    path?.replacing(#/^/Users/[^/]+/#, with: "/Users/<user>")
  }

  public static func scrub(_ text: String?) -> String? {
    text.map { scrub($0) }
  }
}
