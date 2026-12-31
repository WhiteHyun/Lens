import DesignTokens
import ProxyEngine
import SwiftUI

struct CookiesView: View {
  let cookies: [CookiePair]

  init(requestHeaders: [(String, String)]) {
    cookies = CookieParser.requestCookies(from: requestHeaders)
  }

  init(responseHeaders: [(String, String)]?) {
    cookies = CookieParser.responseCookies(from: responseHeaders ?? [])
  }

  init(cookies: [CookiePair]) {
    self.cookies = cookies
  }

  var body: some View {
    if cookies.isEmpty {
      Text("No cookies")
        .font(.appBody)
        .foregroundStyle(.secondary)
        .italic()
    } else {
      Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 6) {
        ForEach(Array(cookies.enumerated()), id: \.offset) { _, cookie in
          GridRow {
            Text(cookie.name)
              .font(.system(.body, design: .monospaced))
              .fontWeight(.bold)
              .textSelection(.enabled)
              .gridColumnAlignment(.trailing)

            if cookie.value.isEmpty {
              Text("—")
                .font(.system(.body, design: .monospaced))
                .foregroundStyle(.secondary)
                .gridColumnAlignment(.leading)
            } else {
              Text(cookie.value)
                .font(.system(.body, design: .monospaced))
                .textSelection(.enabled)
                .gridColumnAlignment(.leading)
            }
          }
        }
      }
    }
  }
}

nonisolated struct CookiePair: Equatable {
  let name: String
  let value: String
}

nonisolated enum CookieParser {
  /// RFC 6265 5.4: one `Cookie` header holds several cookies.
  static func requestCookies(from headers: [(String, String)]) -> [CookiePair] {
    headers
      .filter { name, _ in name.lowercased() == "cookie" }
      .flatMap { _, value in value.split(separator: ";", omittingEmptySubsequences: true) }
      .compactMap { segment in pair(from: String(segment)) }
  }

  /// RFC 6265 3: each `Set-Cookie` header holds one cookie.
  static func responseCookies(from headers: [(String, String)]) -> [CookiePair] {
    headers
      .filter { name, _ in name.lowercased() == "set-cookie" }
      .compactMap { _, value in
        let firstSegment = value.split(separator: ";", maxSplits: 1, omittingEmptySubsequences: true).first
        return firstSegment.flatMap { pair(from: String($0)) }
      }
  }

  static func pair(from token: String) -> CookiePair? {
    let trimmed = token.trimmingCharacters(in: .whitespaces)
    guard !trimmed.isEmpty else { return nil }

    guard let separator = trimmed.firstIndex(of: "=") else {
      return CookiePair(name: trimmed, value: "")
    }

    let name = String(trimmed[trimmed.startIndex ..< separator]).trimmingCharacters(in: .whitespaces)
    let value = String(trimmed[trimmed.index(after: separator)...]).trimmingCharacters(in: .whitespaces)
    guard !name.isEmpty else { return nil }
    return CookiePair(name: name, value: value)
  }
}
