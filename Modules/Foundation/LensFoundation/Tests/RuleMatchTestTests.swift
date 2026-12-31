import Foundation
import ProxyEngine
import Testing
@testable import LensFoundation

struct RuleMatchTestTests {
  @Test
  func `wildcards use whole URL matching and preserve ports and query strings`() {
    let matcher = RuleMatchTest(pattern: "api.example.com:8443/users/*?page=?", method: "GET", mode: .glob)
    #expect(matcher.evaluate(url: "https://api.example.com:8443/users/42?page=2", method: "GET") == .matched)
    #expect(matcher.evaluate(url: "https://api.example.com/users/42?page=2", method: "GET") == .urlMismatch(.glob))
    #expect(matcher.evaluate(url: "https://api.example.com:8443/users/42?page=22", method: "GET") == .urlMismatch(.glob))
    #expect(matcher.evaluate(url: "https://api.example.com:8443/users/42?page=2", method: "POST") ==
      .methodMismatch(expected: "GET", actual: "POST"))
  }

  @Test
  func `HTTP and HTTPS patterns share the same case insensitive engine semantics`() {
    let matcher = RuleMatchTest(pattern: "https://API.Example.com/USERS/*", method: "get", mode: .glob)
    #expect(matcher.evaluate(url: "http://api.example.com/users/42", method: "GET") == .matched)
    #expect(matcher.evaluate(url: "https://API.EXAMPLE.COM/users/42", method: "get") == .matched)
  }

  @Test
  func `HTTPS default port follows MITM authority while HTTP preserves its absolute URI`() {
    let withoutPort = RuleMatchTest(pattern: "api.example.com/*", method: nil, mode: .glob)
    #expect(withoutPort.evaluate(url: "https://api.example.com:443/users", method: "GET") == .matched)
    let explicitHTTPSPort = RuleMatchTest(pattern: "api.example.com:443/*", method: nil, mode: .glob)
    #expect(explicitHTTPSPort.evaluate(url: "https://api.example.com:443/users", method: "GET") == .urlMismatch(.glob))

    let explicitHTTPPort = RuleMatchTest(pattern: "api.example.com:80/*", method: nil, mode: .glob)
    #expect(explicitHTTPPort.evaluate(url: "http://api.example.com:80/users", method: "GET") == .matched)
    #expect(withoutPort.evaluate(url: "http://api.example.com:80/users", method: "GET") == .urlMismatch(.glob))
  }

  @Test
  func `regex is partial while wildcard is anchored`() {
    let url = "https://api.example.com/v1/users/42"
    #expect(RuleMatchTest(pattern: "users/[0-9]+", method: nil, mode: .regex)
      .evaluate(url: url, method: "POST") == .matched)
    #expect(RuleMatchTest(pattern: "users/*", method: nil, mode: .glob)
      .evaluate(url: url, method: "POST") == .urlMismatch(.glob))
    #expect(RuleMatchTest(pattern: "users/[a-z]+$", method: nil, mode: .regex)
      .evaluate(url: url, method: "GET") == .urlMismatch(.regex))
  }

  @Test
  func `invalid regex has a useful reason instead of a false URL mismatch`() {
    let matcher = RuleMatchTest(pattern: "https://[", method: nil, mode: .regex)
    #expect(matcher.evaluate(url: "https://api.example.com/", method: "GET") == .invalidPattern)
  }

  @Test(arguments: ["", "api.example.com/users", "/users", "https://", "file:///tmp/response.json", "ftp://example.com/"])
  func `request requires an absolute HTTP or HTTPS URL`(url: String) {
    #expect(RuleMatchTest(pattern: nil, method: nil, mode: .glob).evaluate(url: url, method: "GET") == .invalidURL)
  }

  @Test
  func `fragments do not reach the proxy and empty paths become slash`() {
    let matcher = RuleMatchTest(pattern: "api.example.com/", method: nil, mode: .glob)
    #expect(matcher.evaluate(url: "https://api.example.com#section", method: "GET") == .matched)
    let encoded = RuleMatchTest(pattern: "api.example.com/a%20b?q=x%2Fy", method: nil, mode: .glob)
    #expect(encoded.evaluate(url: "https://api.example.com/a%20b?q=x%2Fy#local", method: "GET") == .matched)
  }

  @Test
  func `empty conditions match any URL but pattern whitespace stays significant`() {
    let url = "https://api.example.com/users"
    #expect(RuleMatchTest(pattern: nil, method: nil, mode: .regex).evaluate(url: url, method: "POST") == .matched)
    #expect(RuleMatchTest(pattern: "", method: "", mode: .glob).evaluate(url: url, method: "POST") == .matched)
    #expect(RuleMatchTest(pattern: " api.example.com/* ", method: nil, mode: .glob)
      .evaluate(url: url, method: "GET") == .urlMismatch(.glob))
  }

  @MainActor
  @Test
  func `match preview agrees with all three runtime rule engines`() {
    let cases: [(String?, String?, MatchMode, String, String, String)] = [
      ("https://api.example.com/*", "GET", .glob, "http://api.example.com/users", "api.example.com/users", "GET"),
      ("api.example.com/users", nil, .glob, "https://api.example.com/users?active=1", "api.example.com/users?active=1", "GET"),
      ("USERS/[0-9]+", "get", .regex, "https://api.example.com/users/42", "api.example.com/users/42", "GET"),
      ("*", "POST", .glob, "https://api.example.com/users", "api.example.com/users", "GET"),
      (nil, nil, .glob, "https://api.example.com", "api.example.com/", "PATCH"),
      ("api.example.com:8443/*", nil, .glob, "https://api.example.com:8443/users", "api.example.com:8443/users", "DELETE"),
      ("api.example.com/*", nil, .glob, "https://api.example.com:443/users", "api.example.com/users", "GET"),
      ("api.example.com:443/*", nil, .glob, "https://api.example.com:443/users", "api.example.com/users", "GET"),
      ("api.example.com:80/*", nil, .glob, "http://api.example.com:80/users", "api.example.com:80/users", "GET"),
      ("[", nil, .regex, "https://api.example.com/users", "api.example.com/users", "GET"),
    ]
    for (pattern, method, mode, url, fullURL, requestMethod) in cases {
      let preview = RuleMatchTest(pattern: pattern, method: method, mode: mode)
        .evaluate(url: url, method: requestMethod) == .matched
      let breakpoint = BreakpointEngine()
      breakpoint.isArmed = true
      breakpoint.rules = [BreakpointRule(name: "Test", matchPattern: pattern, matchMethod: method, matchMode: mode)]
      let mapLocal = MapLocalEngine()
      mapLocal.rules = [MapLocalRule(
        name: "Test",
        matchPattern: pattern,
        matchMethod: method,
        matchMode: mode,
        responseSource: .inlineBody,
        responseBody: "{}",
      )]
      let rewrite = RewriteEngine()
      rewrite.rules = [RewriteRule(name: "Test", matchPattern: pattern, matchMethod: method, matchMode: mode)]

      #expect(preview == (breakpoint.matchingRule(fullURL: fullURL, method: requestMethod, phase: .request) != nil))
      #expect(preview == (mapLocal.matchingRule(fullURL: fullURL, method: requestMethod) != nil))
      #expect(preview == !rewrite.matchingRules(fullURL: fullURL, method: requestMethod).isEmpty)
    }
  }
}
