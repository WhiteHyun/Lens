import Foundation
import Testing
@testable import ProxyEngine

struct PatternMatcherTests {
  @Test
  func `glob wildcard matches any`() {
    let result = PatternMatcher.matches(
      fullURL: "example.com/api/v1/users",
      pattern: "*example.com/api/*",
      mode: .glob,
    )
    #expect(result == true)
  }

  @Test
  func `glob no match`() {
    let result = PatternMatcher.matches(
      fullURL: "example.com/api/v1/users",
      pattern: "*example.com/api/v2*",
      mode: .glob,
    )
    #expect(result == false)
  }

  @Test
  func `glob case insensitive`() {
    let result = PatternMatcher.matches(
      fullURL: "example.com/api/test",
      pattern: "*Example.COM/API*",
      mode: .glob,
    )
    #expect(result == true)
  }

  @Test
  func `glob question mark`() {
    #expect(PatternMatcher.matches(
      fullURL: "example.com/api/v1/users",
      pattern: "example.com/api/v?/users",
      mode: .glob,
    ) == true)

    #expect(PatternMatcher.matches(
      fullURL: "example.com/api/v10/users",
      pattern: "example.com/api/v?/users",
      mode: .glob,
    ) == false)
  }

  @Test
  func `glob dots are escaped`() {
    #expect(PatternMatcher.matches(
      fullURL: "api.example.com/path",
      pattern: "api.example.com/*",
      mode: .glob,
    ) == true)

    #expect(PatternMatcher.matches(
      fullURL: "apiXexample.com/path",
      pattern: "api.example.com/*",
      mode: .glob,
    ) == false)
  }

  @Test
  func `glob exact match`() {
    #expect(PatternMatcher.matches(
      fullURL: "example.com/api/v1",
      pattern: "example.com/api/v1",
      mode: .glob,
    ) == true)

    #expect(PatternMatcher.matches(
      fullURL: "example.com/api/v1/extra",
      pattern: "example.com/api/v1",
      mode: .glob,
    ) == false)
  }

  @Test
  func `glob matches across slash`() {
    let result = PatternMatcher.matches(
      fullURL: "api.example.com/deep/path/here",
      pattern: "*example.com*",
      mode: .glob,
    )
    #expect(result == true)
  }

  @Test
  func `regex basic`() {
    let result = PatternMatcher.matches(
      fullURL: "example.com/api/v1/users",
      pattern: "example\\.com/api/v\\d+",
      mode: .regex,
    )
    #expect(result == true)
  }

  @Test
  func `regex case insensitive`() {
    let result = PatternMatcher.matches(
      fullURL: "EXAMPLE.COM/path",
      pattern: "example\\.com",
      mode: .regex,
    )
    #expect(result == true)
  }

  @Test
  func `regex partial match`() {
    let result = PatternMatcher.matches(
      fullURL: "example.com/api/v1",
      pattern: "/api/",
      mode: .regex,
    )
    #expect(result == true)
  }

  @Test
  func `regex invalid no crash`() {
    let result = PatternMatcher.matches(
      fullURL: "example.com/anything",
      pattern: "[invalid",
      mode: .regex,
    )
    #expect(result == false)
  }

  @Test
  func `regex no match`() {
    let result = PatternMatcher.matches(
      fullURL: "example.com/path",
      pattern: "^other\\.com",
      mode: .regex,
    )
    #expect(result == false)
  }

  @Test
  func `scheme stripped from https`() {
    let result = PatternMatcher.matches(
      fullURL: "sub.example.com/api/v1",
      pattern: "https://*.example.com/api/*",
      mode: .glob,
    )
    #expect(result == true)
  }

  @Test
  func `scheme stripped from http`() {
    let result = PatternMatcher.matches(
      fullURL: "example.com/api/v1",
      pattern: "http://example.com/api/*",
      mode: .glob,
    )
    #expect(result == true)
  }

  @Test
  func `no scheme still works`() {
    let result = PatternMatcher.matches(
      fullURL: "sub.example.com/api/v1",
      pattern: "*.example.com/api/*",
      mode: .glob,
    )
    #expect(result == true)
  }

  @Test
  func `regex scheme stripped`() {
    let result = PatternMatcher.matches(
      fullURL: "example.com/api/v1",
      pattern: "https://example\\.com/api",
      mode: .regex,
    )
    #expect(result == true)
  }

  @Test
  func `cached regex returns consistent results`() {
    let pattern = "*example.com/api/*"
    let url = "example.com/api/v1/users"

    let first = PatternMatcher.matches(fullURL: url, pattern: pattern, mode: .glob)
    let second = PatternMatcher.matches(fullURL: url, pattern: pattern, mode: .glob)

    #expect(first == true)
    #expect(second == true)
  }

  @Test
  func `cached regex handles different patterns`() {
    let url = "example.com/api/v1"

    let matchA = PatternMatcher.matches(fullURL: url, pattern: "*example.com*", mode: .glob)
    let matchB = PatternMatcher.matches(fullURL: url, pattern: "*other.com*", mode: .glob)

    #expect(matchA == true)
    #expect(matchB == false)
  }

  @Test
  func `regex cache concurrent access`() async {
    await withTaskGroup(of: Bool.self) { group in
      for i in 0 ..< 100 {
        group.addTask {
          let pattern = i % 2 == 0 ? "example\\.com" : "other\\.com"
          return PatternMatcher.matches(
            fullURL: "example.com/path",
            pattern: pattern,
            mode: .regex,
          )
        }
      }

      var results = [Bool]()
      for await result in group {
        results.append(result)
      }

      let matchCount = results.filter(\.self).count
      let missCount = results.count(where: { !$0 })
      #expect(matchCount == 50)
      #expect(missCount == 50)
    }
  }

  @Test(arguments: [
    ("한글.kr/v1/*", MatchMode.glob, "xn--bj0bj06e.kr/v1/users"),
    ("https://한글.KR/v1/*", .glob, "xn--bj0bj06e.kr/v1/users"),
    ("*.한글.kr/*", .glob, "api.xn--bj0bj06e.kr/v1/users"),
    ("한글.kr:8443/v1/*", .glob, "xn--bj0bj06e.kr:8443/v1/users"),
    ("*münchen.de/*", .glob, "XN--MNCHEN-3YA.de/"),
    ("MÜNCHEN.de/*", .glob, "xn--mnchen-3ya.de/"),
    ("^MÜNCHEN\\.DE/", .regex, "xn--mnchen-3ya.de/"),
    ("*한글.kr/v1", .glob, "user:secret@xn--bj0bj06e.kr/v1"),
    ("^한글\\.kr/v1", .regex, "xn--bj0bj06e.kr/v1/users"),
    ("^(api\\.)?münchen\\.de/", .regex, "api.xn--mnchen-3ya.de/v1"),
    ("xn--bj0bj06e.kr/v1/*", .glob, "xn--bj0bj06e.kr/v1/users"),
    ("*/v1/*", .glob, "xn--bj0bj06e.kr/v1/users"),
  ])
  func `a pattern matches a host however the host is written`(pattern: String, mode: MatchMode, fullURL: String) {
    #expect(PatternMatcher.matches(fullURL: fullURL, pattern: pattern, mode: mode))
  }

  @Test(arguments: [
    ("münchen.de/*", MatchMode.glob, "xn--bj0bj06e.kr/v1/users"),
    ("한글.kr/v2/*", .glob, "xn--bj0bj06e.kr/v1/users"),
    ("example.com/한글.kr", .glob, "example.com/xn--bj0bj06e.kr"),
    ("^한글\\.kr/", .regex, "example.com/?next=xn--bj0bj06e.kr/"),
  ])
  func `a pattern in its own script matches no other host`(pattern: String, mode: MatchMode, fullURL: String) {
    #expect(!PatternMatcher.matches(fullURL: fullURL, pattern: pattern, mode: mode))
  }

  @Test
  func `only the host of a URL is written in its own script`() {
    #expect(PatternMatcher
      .withHostInItsOwnScript("xn--bj0bj06e.kr:8443/v1?q=xn--bj0bj06e.kr") == "한글.kr:8443/v1?q=xn--bj0bj06e.kr")
    #expect(PatternMatcher.withHostInItsOwnScript("api.xn--mnchen-3ya.de") == "api.münchen.de")
    #expect(PatternMatcher.withHostInItsOwnScript("user:secret@xn--bj0bj06e.kr:8443/v1") == "user:secret@한글.kr:8443/v1")
    #expect(PatternMatcher.withHostInItsOwnScript("xn--bj0bj06e@example.com/") == nil)
    #expect(PatternMatcher.withHostInItsOwnScript("example.com/xn--bj0bj06e.kr") == nil)
    #expect(PatternMatcher.withHostInItsOwnScript("[::1]:8080/xn--bj0bj06e") == nil)
    #expect(PatternMatcher.withHostInItsOwnScript("xn--zz.kr/") == nil)
    #expect(PatternMatcher.withHostInItsOwnScript("") == nil)
  }

  @Test
  func `construct full URLMITM path only`() {
    let result = PatternMatcher.constructFullURL(host: "example.com:443", uri: "/api/v1")
    #expect(result == "example.com:443/api/v1")
  }

  @Test
  func `construct full URLHTTP proxy`() {
    let result = PatternMatcher.constructFullURL(host: "example.com", uri: "http://example.com/api/v1")
    #expect(result == "example.com/api/v1")
  }

  @Test
  func `construct full URLHTTPS proxy`() {
    let result = PatternMatcher.constructFullURL(host: "example.com", uri: "https://example.com/api/v1")
    #expect(result == "example.com/api/v1")
  }

  @Test
  func `construct full URL root path`() {
    let result = PatternMatcher.constructFullURL(host: "example.com", uri: "/")
    #expect(result == "example.com/")
  }
}
