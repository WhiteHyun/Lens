import Foundation
import NIOCore
import NIOEmbedded
import Testing
@testable import ProxyEngine

@MainActor
struct BreakpointEngineTests {
  @Test
  func `add rule`() {
    let engine = BreakpointEngine()
    let rule = BreakpointRule(name: "Rule 1")
    engine.addRule(rule)

    #expect(engine.rules.count == 1)
    #expect(engine.rules[0].id == rule.id)
    #expect(engine.rules[0].name == "Rule 1")
  }

  @Test
  func `add multiple rules`() {
    let engine = BreakpointEngine()
    engine.addRule(BreakpointRule(name: "Rule 1"))
    engine.addRule(BreakpointRule(name: "Rule 2"))
    engine.addRule(BreakpointRule(name: "Rule 3"))

    #expect(engine.rules.count == 3)
  }

  @Test
  func `remove rule`() {
    let engine = BreakpointEngine()
    let rule1 = BreakpointRule(name: "Rule 1")
    let rule2 = BreakpointRule(name: "Rule 2")
    engine.addRule(rule1)
    engine.addRule(rule2)

    engine.removeRule(id: rule1.id)

    #expect(engine.rules.count == 1)
    #expect(engine.rules[0].id == rule2.id)
  }

  @Test
  func `remove rule non existing`() {
    let engine = BreakpointEngine()
    engine.addRule(BreakpointRule(name: "Rule 1"))

    engine.removeRule(id: UUID())
    #expect(engine.rules.count == 1)
  }

  @Test
  func `update rule`() {
    let engine = BreakpointEngine()
    let rule = BreakpointRule(name: "Original")
    engine.addRule(rule)

    var updated = rule
    updated.name = "Updated"
    updated.matchPattern = "*example.com*"
    engine.updateRule(updated)

    #expect(engine.rules.count == 1)
    #expect(engine.rules[0].name == "Updated")
    #expect(engine.rules[0].matchPattern == "*example.com*")
  }

  @Test
  func `update rule non existing`() {
    let engine = BreakpointEngine()
    engine.addRule(BreakpointRule(name: "Original"))

    let unrelated = BreakpointRule(name: "Unrelated")
    engine.updateRule(unrelated)

    #expect(engine.rules.count == 1)
    #expect(engine.rules[0].name == "Original")
  }

  @Test
  func `matching rule glob wildcard`() {
    let engine = BreakpointEngine()
    engine.isArmed = true
    let rule = BreakpointRule(
      name: "API Rule",
      matchPattern: "*example.com/api/*",
      interceptRequest: true,
    )
    engine.addRule(rule)

    let matched = engine.matchingRule(
      fullURL: "example.com/api/v1/users",
      method: "GET",
      phase: .request,
    )
    #expect(matched != nil)
    #expect(matched?.id == rule.id)
  }

  @Test
  func `matching rule glob no match`() {
    let engine = BreakpointEngine()
    engine.isArmed = true
    engine.addRule(BreakpointRule(
      name: "API Rule",
      matchPattern: "*example.com/api/v2*",
      interceptRequest: true,
    ))

    let matched = engine.matchingRule(
      fullURL: "example.com/api/v1/users",
      method: "GET",
      phase: .request,
    )
    #expect(matched == nil)
  }

  @Test
  func `matching rule glob case insensitive`() {
    let engine = BreakpointEngine()
    engine.isArmed = true
    let rule = BreakpointRule(
      name: "Case Rule",
      matchPattern: "*Example.COM/API*",
      interceptRequest: true,
    )
    engine.addRule(rule)

    let matched = engine.matchingRule(
      fullURL: "example.com/api/test",
      method: "GET",
      phase: .request,
    )
    #expect(matched != nil)
  }

  @Test
  func `matching rule glob question mark`() {
    let engine = BreakpointEngine()
    engine.isArmed = true
    let rule = BreakpointRule(
      name: "Single Char",
      matchPattern: "example.com/api/v?/users",
      interceptRequest: true,
    )
    engine.addRule(rule)

    let matched1 = engine.matchingRule(
      fullURL: "example.com/api/v1/users",
      method: "GET",
      phase: .request,
    )
    #expect(matched1 != nil)

    let matched2 = engine.matchingRule(
      fullURL: "example.com/api/v2/users",
      method: "GET",
      phase: .request,
    )
    #expect(matched2 != nil)

    let noMatch = engine.matchingRule(
      fullURL: "example.com/api/v10/users",
      method: "GET",
      phase: .request,
    )
    #expect(noMatch == nil)
  }

  @Test
  func `matching rule glob dots escaped`() {
    let engine = BreakpointEngine()
    engine.isArmed = true
    let rule = BreakpointRule(
      name: "Dot Rule",
      matchPattern: "api.example.com/*",
      interceptRequest: true,
    )
    engine.addRule(rule)

    let matched = engine.matchingRule(
      fullURL: "api.example.com/path",
      method: "GET",
      phase: .request,
    )
    #expect(matched != nil)

    let noMatch = engine.matchingRule(
      fullURL: "apiXexample.com/path",
      method: "GET",
      phase: .request,
    )
    #expect(noMatch == nil)
  }

  @Test
  func `matching rule glob exact match`() {
    let engine = BreakpointEngine()
    engine.isArmed = true
    let rule = BreakpointRule(
      name: "Exact",
      matchPattern: "example.com/api/v1",
      interceptRequest: true,
    )
    engine.addRule(rule)

    let matched = engine.matchingRule(
      fullURL: "example.com/api/v1",
      method: "GET",
      phase: .request,
    )
    #expect(matched != nil)

    let noMatch = engine.matchingRule(
      fullURL: "example.com/api/v1/extra",
      method: "GET",
      phase: .request,
    )
    #expect(noMatch == nil)
  }

  @Test
  func `matching rule glob matches slash`() {
    let engine = BreakpointEngine()
    engine.isArmed = true
    let rule = BreakpointRule(
      name: "Slash Rule",
      matchPattern: "*example.com*",
      interceptRequest: true,
    )
    engine.addRule(rule)

    let matched = engine.matchingRule(
      fullURL: "api.example.com/deep/path/here",
      method: "GET",
      phase: .request,
    )
    #expect(matched != nil)
  }

  @Test
  func `matching rule regex basic`() {
    let engine = BreakpointEngine()
    engine.isArmed = true
    let rule = BreakpointRule(
      name: "Regex Rule",
      matchPattern: "example\\.com/api/v\\d+",
      matchMode: .regex,
      interceptRequest: true,
    )
    engine.addRule(rule)

    let matched = engine.matchingRule(
      fullURL: "example.com/api/v1/users",
      method: "GET",
      phase: .request,
    )
    #expect(matched != nil)
  }

  @Test
  func `matching rule regex case insensitive`() {
    let engine = BreakpointEngine()
    engine.isArmed = true
    let rule = BreakpointRule(
      name: "Regex CI",
      matchPattern: "example\\.com",
      matchMode: .regex,
      interceptRequest: true,
    )
    engine.addRule(rule)

    let matched = engine.matchingRule(
      fullURL: "EXAMPLE.COM/path",
      method: "GET",
      phase: .request,
    )
    #expect(matched != nil)
  }

  @Test
  func `matching rule regex partial match`() {
    let engine = BreakpointEngine()
    engine.isArmed = true
    let rule = BreakpointRule(
      name: "Partial Regex",
      matchPattern: "/api/",
      matchMode: .regex,
      interceptRequest: true,
    )
    engine.addRule(rule)

    let matched = engine.matchingRule(
      fullURL: "example.com/api/v1",
      method: "GET",
      phase: .request,
    )
    #expect(matched != nil)
  }

  @Test
  func `matching rule regex invalid nocrash`() {
    let engine = BreakpointEngine()
    engine.isArmed = true
    engine.addRule(BreakpointRule(
      name: "Invalid Regex",
      matchPattern: "[invalid",
      matchMode: .regex,
      interceptRequest: true,
    ))

    let matched = engine.matchingRule(
      fullURL: "example.com/anything",
      method: "GET",
      phase: .request,
    )
    #expect(matched == nil)
  }

  @Test
  func `matching rule regex no match`() {
    let engine = BreakpointEngine()
    engine.isArmed = true
    engine.addRule(BreakpointRule(
      name: "Regex No Match",
      matchPattern: "^other\\.com",
      matchMode: .regex,
      interceptRequest: true,
    ))

    let matched = engine.matchingRule(
      fullURL: "example.com/path",
      method: "GET",
      phase: .request,
    )
    #expect(matched == nil)
  }

  @Test
  func `matching rule method case insensitive`() {
    let engine = BreakpointEngine()
    engine.isArmed = true
    let rule = BreakpointRule(
      name: "POST Rule",
      matchMethod: "POST",
      interceptRequest: true,
    )
    engine.addRule(rule)

    let matched = engine.matchingRule(
      fullURL: "example.com/data",
      method: "post",
      phase: .request,
    )
    #expect(matched != nil)
    #expect(matched?.id == rule.id)
  }

  @Test
  func `matching rule wrong method`() {
    let engine = BreakpointEngine()
    engine.isArmed = true
    engine.addRule(BreakpointRule(
      name: "POST Rule",
      matchMethod: "POST",
      interceptRequest: true,
    ))

    let matched = engine.matchingRule(
      fullURL: "example.com/data",
      method: "GET",
      phase: .request,
    )
    #expect(matched == nil)
  }

  @Test
  func `matching rule request phase`() {
    let engine = BreakpointEngine()
    engine.isArmed = true
    engine.addRule(BreakpointRule(
      name: "Request Only",
      interceptRequest: true,
      interceptResponse: false,
    ))

    let requestMatch = engine.matchingRule(
      fullURL: "example.com/path",
      method: "GET",
      phase: .request,
    )
    #expect(requestMatch != nil)

    let responseMatch = engine.matchingRule(
      fullURL: "example.com/path",
      method: "GET",
      phase: .response,
    )
    #expect(responseMatch == nil)
  }

  @Test
  func `matching rule response phase`() {
    let engine = BreakpointEngine()
    engine.isArmed = true
    engine.addRule(BreakpointRule(
      name: "Response Only",
      interceptRequest: false,
      interceptResponse: true,
    ))

    let requestMatch = engine.matchingRule(
      fullURL: "example.com/path",
      method: "GET",
      phase: .request,
    )
    #expect(requestMatch == nil)

    let responseMatch = engine.matchingRule(
      fullURL: "example.com/path",
      method: "GET",
      phase: .response,
    )
    #expect(responseMatch != nil)
  }

  @Test
  func `matching rule skips disabled`() {
    let engine = BreakpointEngine()
    engine.isArmed = true
    engine.addRule(BreakpointRule(
      isEnabled: false,
      name: "Disabled Rule",
      interceptRequest: true,
    ))

    let matched = engine.matchingRule(
      fullURL: "example.com/path",
      method: "GET",
      phase: .request,
    )
    #expect(matched == nil)
  }

  @Test
  func `matching rule no rules`() {
    let engine = BreakpointEngine()
    engine.isArmed = true

    let matched = engine.matchingRule(
      fullURL: "example.com/path",
      method: "GET",
      phase: .request,
    )
    #expect(matched == nil)
  }

  @Test
  func `matching rule none match`() {
    let engine = BreakpointEngine()
    engine.isArmed = true
    engine.addRule(BreakpointRule(
      name: "Specific Rule",
      matchPattern: "specific.host.com/very/specific/path",
      matchMethod: "DELETE",
      interceptRequest: true,
    ))

    let matched = engine.matchingRule(
      fullURL: "example.com/other",
      method: "GET",
      phase: .request,
    )
    #expect(matched == nil)
  }

  @Test
  func `matching rule nil pattern matches any`() {
    let engine = BreakpointEngine()
    engine.isArmed = true
    engine.addRule(BreakpointRule(
      name: "Any URL Rule",
      interceptRequest: true,
    ))

    let matched = engine.matchingRule(
      fullURL: "anything.com/any/path",
      method: "GET",
      phase: .request,
    )
    #expect(matched != nil)
  }

  @Test
  func `matching rule empty pattern matches any`() {
    let engine = BreakpointEngine()
    engine.isArmed = true
    engine.addRule(BreakpointRule(
      name: "Empty Pattern Rule",
      matchPattern: "",
      interceptRequest: true,
    ))

    let matched = engine.matchingRule(
      fullURL: "anything.com/any/path",
      method: "GET",
      phase: .request,
    )
    #expect(matched != nil)
  }

  @Test
  func `matching rule empty method matches any`() {
    let engine = BreakpointEngine()
    engine.isArmed = true
    engine.addRule(BreakpointRule(
      name: "Any Method Rule",
      matchMethod: "",
      interceptRequest: true,
    ))

    let matched = engine.matchingRule(
      fullURL: "example.com/path",
      method: "PATCH",
      phase: .request,
    )
    #expect(matched != nil)
  }

  @Test
  func `matching rule pattern with https scheme`() {
    let engine = BreakpointEngine()
    engine.isArmed = true
    let rule = BreakpointRule(
      name: "HTTPS Scheme",
      matchPattern: "https://*.example.com/api/*",
      interceptRequest: true,
    )
    engine.addRule(rule)

    let matched = engine.matchingRule(
      fullURL: "sub.example.com/api/v1",
      method: "GET",
      phase: .request,
    )
    #expect(matched != nil)
  }

  @Test
  func `matching rule pattern with http scheme`() {
    let engine = BreakpointEngine()
    engine.isArmed = true
    let rule = BreakpointRule(
      name: "HTTP Scheme",
      matchPattern: "http://example.com/api/*",
      interceptRequest: true,
    )
    engine.addRule(rule)

    let matched = engine.matchingRule(
      fullURL: "example.com/api/v1",
      method: "GET",
      phase: .request,
    )
    #expect(matched != nil)
  }

  @Test
  func `matching rule pattern without scheme still works`() {
    let engine = BreakpointEngine()
    engine.isArmed = true
    let rule = BreakpointRule(
      name: "No Scheme",
      matchPattern: "*.example.com/api/*",
      interceptRequest: true,
    )
    engine.addRule(rule)

    let matched = engine.matchingRule(
      fullURL: "sub.example.com/api/v1",
      method: "GET",
      phase: .request,
    )
    #expect(matched != nil)
  }

  @Test
  func `matching rule regex pattern with scheme`() {
    let engine = BreakpointEngine()
    engine.isArmed = true
    let rule = BreakpointRule(
      name: "Regex with Scheme",
      matchPattern: "https://example\\.com/api",
      matchMode: .regex,
      interceptRequest: true,
    )
    engine.addRule(rule)

    let matched = engine.matchingRule(
      fullURL: "example.com/api/v1",
      method: "GET",
      phase: .request,
    )
    #expect(matched != nil)
  }

  @Test
  func `cancel arriving before publish fails the interception immediately`() async {
    let engine = BreakpointEngine()
    let eventLoop = EmbeddedEventLoop()

    let id = UUID()
    engine.cancel(interceptionId: id)

    let future = engine.publishInterception(
      interceptionId: id,
      transactionId: UUID(),
      phase: .request,
      rule: BreakpointRule(name: "match all", interceptRequest: true),
      method: "GET",
      url: "/api",
      headers: [],
      body: nil,
      eventLoop: eventLoop,
    )

    await confirmation("pre-cancelled interception fails its promise") { confirmed in
      future.whenFailure { _ in confirmed() }

      for _ in 0 ..< 20 {
        await Task.yield()
        eventLoop.run()
      }
    }

    #expect(engine.activeInterceptions.isEmpty)
  }
}
