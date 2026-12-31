import Foundation
import ProxyEngine
import Testing
@testable import LensFoundation

struct RuleSummariesTests {
  @Test
  func `an unnamed breakpoint is named from its method, URL and phase`() {
    let rule = BreakpointRule(
      name: "",
      matchPattern: "api.example.com/orders/*",
      matchMethod: "GET",
      interceptRequest: true,
      interceptResponse: false,
    )

    #expect(BreakpointRuleSummary.generatedName(for: rule) == "GET api.example.com/orders/* → Pause request")
  }

  @Test
  func `a breakpoint for any URL and both phases says so`() {
    let rule = BreakpointRule(name: "", matchPattern: nil, interceptRequest: true, interceptResponse: true)

    #expect(BreakpointRuleSummary.generatedName(for: rule) == "ANY Any URL → Pause request & response")
  }

  @Test
  func `the list shows a generated breakpoint name as its effect and keeps a chosen one`() {
    var rule = BreakpointRule(name: "", matchPattern: "a.com/*", interceptRequest: false, interceptResponse: true)
    rule.name = BreakpointRuleSummary.generatedName(for: rule)
    #expect(BreakpointRuleSummary.displayName(for: rule) == "Pause response")

    rule.name = "Inspect checkout"
    #expect(BreakpointRuleSummary.displayName(for: rule) == "Inspect checkout")
  }

  @Test
  func `an unnamed rewrite is named from its URL and first action`() {
    var rule = RewriteRule(name: "", matchPattern: "a.com/*", matchMethod: "POST")
    rule.actions = [
      RewriteAction(type: .modifyHeader, headerName: "X-Env", headerValue: "staging"),
      RewriteAction(type: .removeHeader, headerName: "Cookie"),
    ]

    #expect(RewriteRuleSummary.generatedName(for: rule) == "POST a.com/* → Set X-Env + 1 more")
    rule.name = RewriteRuleSummary.generatedName(for: rule)
    #expect(RewriteRuleSummary.displayName(for: rule) == "Set X-Env + 1 more")
  }

  @Test
  func `a regex pattern is marked in the generated name`() {
    let rule = BreakpointRule(name: "", matchPattern: "^https://a\\.com", matchMode: .regex)

    #expect(BreakpointRuleSummary.generatedName(for: rule) == "ANY regex: ^https://a\\.com → Pause request")
  }

  @Test
  func `rewrite search preserves identity and execution order`() {
    let first = RewriteRule(name: "Checkout", matchPattern: "api.example.com/orders/*", matchMethod: "POST")
    let other = RewriteRule(name: "Other")
    let last = RewriteRule(name: "Retry checkout", matchMethod: "GET")
    let rules = [first, other, last]
    #expect(RewriteRuleSummary.filteredRules(rules, searchText: " CHECKOUT\n").map(\.id) == [first.id, last.id])
    #expect(RewriteRuleSummary.filteredRules(rules, searchText: "EXAMPLE.COM").map(\.id) == [first.id])
    #expect(RewriteRuleSummary.filteredRules(rules, searchText: "post").map(\.id) == [first.id])
    #expect(RewriteRuleSummary.filteredRules(rules, searchText: " \n") == rules)
    #expect(RewriteRuleSummary.filteredRules(rules, searchText: "absent").isEmpty)
  }

  @Test
  func `Map Local labels shorten generated names and preserve custom names`() {
    var rule = MapLocalRule(
      name: "GET api.example.com/orders/* → 200 OK · Inline JSON",
      matchPattern: "api.example.com/orders/*",
      matchMethod: "GET",
      responseSource: .inlineBody,
    )
    #expect(MapLocalRuleSummary.displayName(for: rule) == "Return 200 OK")
    rule.name = "Checkout succeeds"
    #expect(MapLocalRuleSummary.displayName(for: rule) == "Checkout succeeds")
    rule.name = "GET api.example.com/orders/* → my custom response"
    #expect(MapLocalRuleSummary.displayName(for: rule) == rule.name)
    rule.name = "GET api.example.com/orders/* → 200 OK · orders.json"
    rule.responseSource = .localFile
    rule.localPath = "/tmp/orders.json"
    #expect(MapLocalRuleSummary.displayName(for: rule) == "Serve orders.json")
  }

  @Test
  func `rewrite summary explains the first effect without hiding additional actions`() {
    var rule = RewriteRule(name: "Retry", actions: [RewriteAction(type: .setStatusCode, statusCode: 503)])
    #expect(RewriteRuleSummary.action(rule) == "Return 503")
    rule.actions.append(RewriteAction(type: .addHeader, headerName: "Retry-After", headerValue: "60"))
    #expect(RewriteRuleSummary.action(rule) == "Return 503 + 1 more")
  }

  @Test
  func `what the list shows matches the saved name in english`() {
    for (request, response) in [(true, false), (false, true), (true, true)] {
      let rule = BreakpointRule(name: "", matchPattern: nil, interceptRequest: request, interceptResponse: response)
      #expect(BreakpointRuleSummary.effect(rule) == "Pause \(BreakpointRuleSummary.pausePhase(rule))")
    }

    for (pattern, mode) in [(nil, MatchMode.glob), ("  ", .glob), ("a.com/*", .glob), ("^https://a\\.com", .regex)] {
      #expect(RuleMatchSummary.displayText("get", pattern, mode) == RuleMatchSummary.text("get", pattern, mode))
      #expect(RuleMatchSummary.displayText(nil, pattern, mode) == RuleMatchSummary.text(nil, pattern, mode))
    }

    var rule = RewriteRule(name: "", actions: [])
    #expect(RewriteRuleSummary.displayAction(rule) == RewriteRuleSummary.action(rule))
    for type in RewriteActionType.allCases {
      for phase in RewritePhase.allCases {
        rule.actions = [RewriteAction(type: type, phase: phase, headerName: "X-Env", statusCode: 503)]
        #expect(RewriteRuleSummary.displayAction(rule) == RewriteRuleSummary.action(rule))
        rule.actions.append(RewriteAction(type: .addHeader, headerName: "Retry-After"))
        #expect(RewriteRuleSummary.displayAction(rule) == RewriteRuleSummary.action(rule))
      }
    }
  }

  @Test
  func `a spec-import regex reads as its path and hosts`() {
    let pattern = #"^(?:dev\.example\.com|staging\.example\.com)/v2/stories/[^/?#]+/events/?(?:\?.*)?$"#
    #expect(
      RuleMatchSummary.readableRegex(pattern)
        == "/v2/stories/*/events · dev.example.com, staging.example.com"
    )
    #expect(RuleMatchSummary.readableRegex(#"^localhost:8080/?(?:\?.*)?$"#) == "localhost:8080")
    #expect(RuleMatchSummary.displayPatternText(#"^api\.a\.com/items$"#, mode: .regex) == "/items · api.a.com")
  }

  @Test
  func `any other regex is shown as written`() {
    for pattern in [#"^https://a\.com"#, #"^api\.a\.com/(?!x)items"#, "a.com/.*", #"^api\.a\.com/v[0-9]+/x"#, #"^a\.com/x/.*"#] {
      #expect(RuleMatchSummary.readableRegex(pattern) == nil)
    }
  }

  @Test
  func `a top-level alternation or a missing end anchor is shown as written`() {
    #expect(RuleMatchSummary.readableRegex(#"^a\.com|b\.com/x$"#) == nil)
    #expect(RuleMatchSummary.readableRegex(#"^api\.a\.com/items"#) == nil)
    #expect(
      RuleMatchSummary.displayPatternText(#"^api\.a\.com/items"#, mode: .regex, locale: Locale(identifier: "en"))
        == #"regex: ^api\.a\.com/items"#
    )
  }

  @Test
  func `the tooltip form keeps a readable regex as written`() {
    let pattern = #"^api\.a\.com/items$"#
    #expect(
      RuleMatchSummary.displayText("post", pattern, .regex, locale: Locale(identifier: "en"), readable: false)
        == #"POST regex: ^api\.a\.com/items$"#
    )
    #expect(RuleMatchSummary.displayText("post", pattern, .regex) == "POST /items · api.a.com")
  }
}
