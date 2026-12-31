import Foundation
import ProxyEngine
import Testing
@testable import APISpecKit

struct ScenarioRulesTests {
  private let dev = APISpec.Server(url: "https://dev.bookshop.example/api")
  private let staging = APISpec.Server(url: "https://staging.bookshop.example/api")

  private func matches(_ url: String, _ pattern: String) -> Bool {
    PatternMatcher.matches(fullURL: url, pattern: pattern, mode: .regex)
  }

  @Test
  func `a path template becomes a regex that takes one segment per parameter`() {
    let pattern = ScenarioRules.pattern(path: "/stores/{store_identifier}/menus", servers: [dev])

    #expect(pattern == #"^dev\.bookshop\.example/api/stores/[^/?#]+/menus/?(?:\?.*)?$"#)
    #expect(matches("dev.bookshop.example/api/stores/42/menus", pattern))
    #expect(matches("dev.bookshop.example/api/stores/42/menus/", pattern))
    #expect(matches("dev.bookshop.example/api/stores/a-b_c/menus?page=2&size=10", pattern))
    #expect(!matches("dev.bookshop.example/api/stores/42/menus/7", pattern))
    #expect(!matches("dev.bookshop.example/api/stores/42/7/menus", pattern))
    #expect(!matches("dev.bookshop.example/api/stores//menus", pattern))
    #expect(!matches("staging.bookshop.example/api/stores/42/menus", pattern))
    #expect(!matches("evil.example/dev.bookshop.example/api/stores/42/menus", pattern))
    #expect(!matches("devxbookshop.example/api/stores/42/menus", pattern))
  }

  @Test
  func `several servers are alternatives in one pattern`() {
    let pattern = ScenarioRules.pattern(path: "/books", servers: [dev, staging, dev])

    #expect(pattern == #"^(?:dev\.bookshop\.example/api|staging\.bookshop\.example/api)/books/?(?:\?.*)?$"#)
    #expect(matches("dev.bookshop.example/api/books", pattern))
    #expect(matches("staging.bookshop.example/api/books?q=dune", pattern))
    #expect(!matches("prod.bookshop.example/api/books", pattern))
  }

  @Test
  func `with no server to name, any host matches`() {
    let pattern = ScenarioRules.pattern(path: "/books/{id}.json", servers: [])

    #expect(pattern == #"^[^/]+/books/[^/?#]+\.json/?(?:\?.*)?$"#)
    #expect(matches("anything.example:8443/books/7.json", pattern))
    #expect(!matches("anything.example/v1/books/7.json", pattern))

    let relative = ScenarioRules.pattern(path: "/books", servers: [APISpec.Server(url: "/v1")])
    #expect(matches("anything.example/v1/books", relative))
  }

  @Test
  func `a template leaves a sibling's concrete path to the sibling`() throws {
    let spec = try BookshopSpec.spec("""
      openapi: 3.0.3
      info: { title: Users }
      servers:
        - url: https://api.example.com
      paths:
        /users/{id}:
          get: { responses: { '200': { description: ok } } }
          delete: { responses: { '204': { description: ok } } }
        /users/me:
          get: { responses: { '200': { description: ok } } }
        /users/{id}/posts/{post_id}:
          get: { responses: { '200': { description: ok } } }
        /users/me/posts/latest:
          get: { responses: { '200': { description: ok } } }
        /users/{id}/posts/latest:
          get: { responses: { '200': { description: ok } } }
      """)
    func pattern(_ title: String) throws -> String {
      let operation = try #require(spec.operations.first { $0.title == title })
      return ScenarioRules.pattern(for: operation, in: spec, servers: spec.servers)
    }

    let user = try pattern("GET /users/{id}")
    #expect(user == #"^api\.example\.com/(?!(?:users/me)/?(?:\?|$))users/[^/?#]+/?(?:\?.*)?$"#)
    #expect(matches("api.example.com/users/42", user))
    #expect(matches("api.example.com/users/42?full=1", user))
    #expect(matches("api.example.com/users/meow", user))
    #expect(!matches("api.example.com/users/me", user))
    #expect(!matches("api.example.com/users/me/", user))
    #expect(!matches("api.example.com/users/me?full=1", user))
    #expect(try matches("api.example.com/users/me", pattern("GET /users/me")))
    #expect(InspectedHosts.host(namedBy: user, mode: .regex) == "api.example.com")

    #expect(try matches("api.example.com/users/me", pattern("DELETE /users/{id}")))

    let post = try pattern("GET /users/{id}/posts/{post_id}")
    #expect(matches("api.example.com/users/42/posts/7", post))
    #expect(!matches("api.example.com/users/me/posts/latest", post))
    #expect(!matches("api.example.com/users/42/posts/latest", post))
    let latest = try pattern("GET /users/{id}/posts/latest")
    #expect(matches("api.example.com/users/42/posts/latest", latest))
    #expect(!matches("api.example.com/users/me/posts/latest", latest))
  }

  @Test
  func `what isn't ASCII in a path is matched as a request sends it`() {
    let pattern = ScenarioRules.pattern(path: "/매장/{id}/메뉴", servers: [])

    #expect(matches("host.example/%EB%A7%A4%EC%9E%A5/42/%EB%A9%94%EB%89%B4", pattern))
    #expect(matches("host.example/%eb%a7%a4%ec%9e%a5/42/%eb%a9%94%eb%89%b4?page=1", pattern))
    #expect(!matches("host.example/%EB%A7%A4/42/%EB%A9%94%EB%89%B4", pattern))
  }

  @Test
  func `a one-host pattern still names its host for the inspected-hosts check`() {
    let pattern = ScenarioRules.pattern(path: "/books/{id}", servers: [dev])

    #expect(InspectedHosts.host(namedBy: pattern, mode: .regex) == "dev.bookshop.example")
  }

  @Test
  func `a rule is a switched-off inline Map Local named after its scenario`() throws {
    let spec = try BookshopSpec.spec()
    let operation = spec.operations[0]
    let scenario = try #require(operation.scenarios.first { $0.exampleKey == "duplicate-isbn" })

    let rule = ScenarioRules.rule(
      spaceID: BookshopSpec.spaceID,
      specTitle: spec.title,
      operation: operation,
      scenario: scenario,
      pattern: ScenarioRules.pattern(for: operation, in: spec, servers: spec.servers),
    )

    #expect(rule.name == "POST /books → 400 duplicate-isbn")
    #expect(!rule.isEnabled)
    #expect(rule.matchMethod == "POST")
    #expect(rule.matchMode == .regex)
    #expect(rule.responseSource == .inlineBody)
    #expect(rule.statusCode == 400)
    #expect(rule.responseContentType == "application/json")
    #expect(rule.responseBody == scenario.body)
    #expect(rule.hasValidResponseSource)
  }

  @Test
  func `a response without content still serves, with an empty body`() throws {
    let spec = try BookshopSpec.spec()
    let operation = try #require(spec.operations.first { $0.method == "DELETE" })

    let rule = ScenarioRules.rule(
      spaceID: BookshopSpec.spaceID,
      specTitle: spec.title,
      operation: operation,
      scenario: operation.scenarios[0],
      pattern: ScenarioRules.pattern(for: operation, in: spec, servers: spec.servers),
    )

    #expect(rule.name == "DELETE /books/{book_id} → 204")
    #expect(rule.responseBody?.isEmpty == true)
    #expect(rule.hasValidResponseSource)
  }

  @Test
  func `a scenario's rule id is the same every time and differs by Space, spec and example`() throws {
    let spec = try BookshopSpec.spec()
    let operation = spec.operations[0]
    func id(space: UUID = BookshopSpec.spaceID, title: String = "Bookshop API", _ index: Int) -> UUID {
      ScenarioRules.ruleID(spaceID: space, specTitle: title, operation: operation, scenario: operation.scenarios[index])
    }

    #expect(id(1) == id(1))
    #expect(id(1) != id(2))
    #expect(id(1) != id(space: UUID(), 1))
    #expect(id(1) != id(title: "Other API", 1))
    #expect(Set(operation.scenarios.indices.map { id($0) }).count == operation.scenarios.count)

    var named = operation.scenarios[0]
    named.exampleKey = ""
    let unnamed = ScenarioRules.ruleID(
      spaceID: BookshopSpec.spaceID,
      specTitle: spec.title,
      operation: operation,
      scenario: operation.scenarios[0],
    )
    #expect(unnamed != ScenarioRules.ruleID(
      spaceID: BookshopSpec.spaceID,
      specTitle: spec.title,
      operation: operation,
      scenario: named,
    ))
  }

  @Test
  func `a fingerprint follows what a person can edit, not the switch`() {
    let rule = MapLocalRule(name: "A", matchPattern: "^a$", responseSource: .inlineBody, responseBody: "{}", statusCode: 400)
    var switched = rule
    switched.isEnabled.toggle()
    var edited = rule
    edited.responseBody = "{ }"
    var recoded = rule
    recoded.statusCode = 401
    var headed = rule
    headed.responseHeaders = [("X-A", "1")]

    #expect(ScenarioRules.fingerprint(rule) == ScenarioRules.fingerprint(switched))
    #expect(ScenarioRules.fingerprint(rule) != ScenarioRules.fingerprint(edited))
    #expect(ScenarioRules.fingerprint(rule) != ScenarioRules.fingerprint(recoded))
    #expect(ScenarioRules.fingerprint(rule) != ScenarioRules.fingerprint(headed))
  }
}
