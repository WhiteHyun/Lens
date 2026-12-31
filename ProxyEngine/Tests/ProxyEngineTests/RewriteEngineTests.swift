import Foundation
@preconcurrency import NIOHTTP1
import Testing
@testable import ProxyEngine

@MainActor
struct RewriteEngineTests {
  @Test
  func `matching rules returns all matches`() {
    let engine = RewriteEngine()
    engine.rules = [
      RewriteRule(name: "Rule 1", matchPattern: "*example*", matchMode: .glob),
      RewriteRule(name: "Rule 2", matchPattern: "*example*", matchMode: .glob),
      RewriteRule(name: "Rule 3", matchPattern: "*other*", matchMode: .glob),
    ]

    let matches = engine.matchingRules(fullURL: "https://example.com/api", method: "GET")
    #expect(matches.count == 2)
    #expect(matches[0].name == "Rule 1")
    #expect(matches[1].name == "Rule 2")
  }

  @Test
  func `matching rules skips disabled rules`() {
    let engine = RewriteEngine()
    engine.rules = [
      RewriteRule(isEnabled: false, name: "Disabled", matchPattern: "*example*", matchMode: .glob),
      RewriteRule(name: "Enabled", matchPattern: "*example*", matchMode: .glob),
    ]

    let matches = engine.matchingRules(fullURL: "https://example.com/api", method: "GET")
    #expect(matches.count == 1)
    #expect(matches[0].name == "Enabled")
  }

  @Test
  func `matching rules filters method`() {
    let engine = RewriteEngine()
    engine.rules = [
      RewriteRule(name: "GET only", matchPattern: "*example*", matchMethod: "GET", matchMode: .glob),
      RewriteRule(name: "POST only", matchPattern: "*example*", matchMethod: "POST", matchMode: .glob),
    ]

    let matches = engine.matchingRules(fullURL: "https://example.com", method: "GET")
    #expect(matches.count == 1)
    #expect(matches[0].name == "GET only")
  }

  @Test
  func `matching rules empty pattern matches all`() {
    let engine = RewriteEngine()
    engine.rules = [
      RewriteRule(name: "Match All")
    ]

    let matches = engine.matchingRules(fullURL: "https://anything.com/path", method: "POST")
    #expect(matches.count == 1)
  }

  @Test
  func `matching rules regex mode`() {
    let engine = RewriteEngine()
    engine.rules = [
      RewriteRule(name: "Regex", matchPattern: "api/v[0-9]+", matchMode: .regex)
    ]

    let matches = engine.matchingRules(fullURL: "https://example.com/api/v2/users", method: "GET")
    #expect(matches.count == 1)

    let noMatch = engine.matchingRules(fullURL: "https://example.com/web/page", method: "GET")
    #expect(noMatch.isEmpty)
  }

  @Test
  func `matching rules method case insensitive`() {
    let engine = RewriteEngine()
    engine.rules = [
      RewriteRule(name: "Rule", matchMethod: "get")
    ]

    let matches = engine.matchingRules(fullURL: "https://example.com", method: "GET")
    #expect(matches.count == 1)
  }

  @Test
  func `apply request actions add header`() {
    let engine = RewriteEngine()
    let actions = [
      RewriteAction(type: .addHeader, phase: .request, headerName: "X-Custom", headerValue: "test-value")
    ]

    let head = makeRequestHead(method: .GET, uri: "/api")
    let (newHead, _) = engine.applyRequestActions(actions, head: head, body: nil)

    #expect(newHead.headers["X-Custom"].first == "test-value")
  }

  @Test
  func `apply request actions remove header`() {
    let engine = RewriteEngine()
    let actions = [
      RewriteAction(type: .removeHeader, phase: .request, headerName: "Authorization")
    ]

    var head = makeRequestHead(method: .GET, uri: "/api")
    head.headers.add(name: "Authorization", value: "Bearer token123")
    let (newHead, _) = engine.applyRequestActions(actions, head: head, body: nil)

    #expect(newHead.headers["Authorization"].first == nil)
  }

  @Test
  func `apply request actions modify header`() {
    let engine = RewriteEngine()
    let actions = [
      RewriteAction(
        type: .modifyHeader,
        phase: .request,
        headerName: "Content-Type",
        headerValue: "application/xml",
      )
    ]

    var head = makeRequestHead(method: .POST, uri: "/api")
    head.headers.add(name: "Content-Type", value: "application/json")
    let (newHead, _) = engine.applyRequestActions(actions, head: head, body: nil)

    #expect(newHead.headers["Content-Type"].first == "application/xml")
  }

  @Test
  func `apply request actions replace body`() {
    let engine = RewriteEngine()
    let newBodyContent = "{\"replaced\": true}"
    let actions = [
      RewriteAction(type: .replaceBody, phase: .request, bodyContent: newBodyContent)
    ]

    let head = makeRequestHead(method: .POST, uri: "/api")
    let originalBody = Data("{\"original\": true}".utf8)
    let (newHead, newBody) = engine.applyRequestActions(actions, head: head, body: originalBody)

    #expect(newBody == Data(newBodyContent.utf8))
    #expect(newHead.headers["Content-Length"].first == "\(newBodyContent.utf8.count)")
  }

  @Test
  func `apply request actions modify body plain text`() throws {
    let engine = RewriteEngine()
    let actions = [
      RewriteAction(
        type: .modifyBody,
        phase: .request,
        findPattern: "old-value",
        replaceString: "new-value",
      )
    ]

    let head = makeRequestHead(method: .POST, uri: "/api")
    let body = Data("{\"key\": \"old-value\"}".utf8)
    let (newHead, newBody) = engine.applyRequestActions(actions, head: head, body: body)

    let unwrappedBody = try #require(newBody)
    let bodyString = try #require(String(data: unwrappedBody, encoding: .utf8))
    #expect(bodyString.contains("new-value"))
    #expect(!bodyString.contains("old-value"))
    #expect(newHead.headers["Content-Length"].first == "\(unwrappedBody.count)")
  }

  @Test
  func `apply request actions modify body regex`() throws {
    let engine = RewriteEngine()
    let actions = [
      RewriteAction(
        type: .modifyBody,
        phase: .request,
        findPattern: "id_[0-9]+",
        replaceString: "id_REDACTED",
        useRegex: true,
      )
    ]

    let head = makeRequestHead(method: .POST, uri: "/api")
    let body = Data("{\"user\": \"id_12345\"}".utf8)
    let (_, newBody) = engine.applyRequestActions(actions, head: head, body: body)

    let unwrappedBody = try #require(newBody)
    let bodyString = try #require(String(data: unwrappedBody, encoding: .utf8))
    #expect(bodyString.contains("id_REDACTED"))
  }

  @Test
  func `apply request actions modify URL`() {
    let engine = RewriteEngine()
    let actions = [
      RewriteAction(
        type: .modifyURL,
        phase: .request,
        findPattern: "/v1/",
        replaceString: "/v2/",
      )
    ]

    let head = makeRequestHead(method: .GET, uri: "/v1/users")
    let (newHead, _) = engine.applyRequestActions(actions, head: head, body: nil)

    #expect(newHead.uri == "/v2/users")
  }

  @Test
  func `modify URL can send an HTTPS request to another scheme, host and port`() {
    let engine = RewriteEngine()
    let actions = [
      RewriteAction(
        type: .modifyURL,
        phase: .request,
        findPattern: "https://staging-api.example.com",
        replaceString: "http://localhost:8080",
      )
    ]
    var head = makeRequestHead(method: .GET, uri: "/v1/ranking?sort=new")
    head.headers.replaceOrAdd(name: "Host", value: "staging-api.example.com")

    let (newHead, _) = engine.applyRequestActions(
      actions,
      head: head,
      body: nil,
      origin: "https://staging-api.example.com",
    )

    #expect(newHead.uri == "http://localhost:8080/v1/ranking?sort=new")
    #expect(newHead.headers["Host"] == ["localhost:8080"])
  }

  @Test
  func `modify URL on the same origin keeps the request origin-form`() {
    let engine = RewriteEngine()
    let actions = [RewriteAction(type: .modifyURL, phase: .request, findPattern: "/v1/", replaceString: "/v2/")]
    var head = makeRequestHead(method: .GET, uri: "/v1/users")
    head.headers.replaceOrAdd(name: "Host", value: "api.example.com")

    let (newHead, _) = engine.applyRequestActions(actions, head: head, body: nil, origin: "https://api.example.com")

    #expect(newHead.uri == "/v2/users")
    #expect(newHead.headers["Host"] == ["api.example.com"])
  }

  @Test
  func `a Host header an earlier action set survives sending the request elsewhere`() {
    let engine = RewriteEngine()
    let actions = [
      RewriteAction(type: .modifyHeader, phase: .request, headerName: "Host", headerValue: "staging-api.example.com"),
      RewriteAction(
        type: .modifyURL,
        phase: .request,
        findPattern: "https://api.example.com",
        replaceString: "http://10.0.0.5:8080",
      ),
    ]
    var head = makeRequestHead(method: .GET, uri: "/v1")
    head.headers.replaceOrAdd(name: "Host", value: "api.example.com")

    let (newHead, _) = engine.applyRequestActions(actions, head: head, body: nil, origin: "https://api.example.com")

    #expect(newHead.uri == "http://10.0.0.5:8080/v1")
    #expect(newHead.headers["Host"] == ["staging-api.example.com"])
  }

  @Test
  func `a find that also occurs in the host changes only the path, as before`() {
    let engine = RewriteEngine()
    let actions = [RewriteAction(type: .modifyURL, phase: .request, findPattern: "v1", replaceString: "v2")]
    var head = makeRequestHead(method: .GET, uri: "/v1/users")
    head.headers.replaceOrAdd(name: "Host", value: "api-v1.example.com")

    let (newHead, _) = engine.applyRequestActions(actions, head: head, body: nil, origin: "https://api-v1.example.com")

    #expect(newHead.uri == "/v2/users")
    #expect(newHead.headers["Host"] == ["api-v1.example.com"])
  }

  @Test
  func `a path-anchored regex written for the old Modify URL still applies`() {
    let engine = RewriteEngine()
    let actions = [
      RewriteAction(type: .modifyURL, phase: .request, findPattern: "^/api/", replaceString: "/v2/", useRegex: true)
    ]
    let head = makeRequestHead(method: .GET, uri: "/api/users")

    let (newHead, _) = engine.applyRequestActions(actions, head: head, body: nil, origin: "https://api.example.com")

    #expect(newHead.uri == "/v2/users")
  }

  @Test
  func `modify URL on a plain HTTP request updates the Host header when the host changes`() {
    let engine = RewriteEngine()
    let actions = [
      RewriteAction(type: .modifyURL, phase: .request, findPattern: "old.example.com", replaceString: "new.example.com:8443")
    ]
    var head = makeRequestHead(method: .GET, uri: "http://old.example.com/a")
    head.headers.replaceOrAdd(name: "Host", value: "old.example.com")

    let (newHead, _) = engine.applyRequestActions(actions, head: head, body: nil)

    #expect(newHead.uri == "http://new.example.com:8443/a")
    #expect(newHead.headers["Host"] == ["new.example.com:8443"])
  }

  @Test
  func `apply request actions skips response phase`() {
    let engine = RewriteEngine()
    let actions = [
      RewriteAction(type: .addHeader, phase: .response, headerName: "X-Response", headerValue: "val")
    ]

    let head = makeRequestHead(method: .GET, uri: "/api")
    let (newHead, _) = engine.applyRequestActions(actions, head: head, body: nil)

    #expect(newHead.headers["X-Response"].first == nil)
  }

  @Test
  func `apply request actions skips set status code`() {
    let engine = RewriteEngine()
    let actions = [
      RewriteAction(type: .setStatusCode, phase: .request, statusCode: 404)
    ]

    let head = makeRequestHead(method: .GET, uri: "/api")
    let (newHead, _) = engine.applyRequestActions(actions, head: head, body: nil)
    #expect(newHead.uri == "/api")
  }

  @Test
  func `apply response actions set status code`() {
    let engine = RewriteEngine()
    let actions = [
      RewriteAction(type: .setStatusCode, phase: .response, statusCode: 404)
    ]

    let head = makeResponseHead(status: .ok)
    let (newHead, _) = engine.applyResponseActions(actions, head: head, body: nil)

    #expect(newHead.status.code == 404)
  }

  @Test
  func `apply response actions add header`() {
    let engine = RewriteEngine()
    let actions = [
      RewriteAction(
        type: .addHeader,
        phase: .response,
        headerName: "X-Custom-Response",
        headerValue: "injected",
      )
    ]

    let head = makeResponseHead(status: .ok)
    let (newHead, _) = engine.applyResponseActions(actions, head: head, body: nil)

    #expect(newHead.headers["X-Custom-Response"].first == "injected")
  }

  @Test
  func `apply response actions replace body`() {
    let engine = RewriteEngine()
    let newContent = "{\"mock\": true}"
    let actions = [
      RewriteAction(type: .replaceBody, phase: .response, bodyContent: newContent)
    ]

    let head = makeResponseHead(status: .ok)
    let (newHead, newBody) = engine.applyResponseActions(actions, head: head, body: Data("original".utf8))

    #expect(newBody == Data(newContent.utf8))
    #expect(newHead.headers["Content-Length"].first == "\(newContent.utf8.count)")
  }

  @Test
  func `apply response actions skips modify URL`() {
    let engine = RewriteEngine()
    let actions = [
      RewriteAction(type: .modifyURL, phase: .response, findPattern: "/old", replaceString: "/new")
    ]

    let head = makeResponseHead(status: .ok)
    let (newHead, _) = engine.applyResponseActions(actions, head: head, body: nil)
    #expect(newHead.status == .ok)
  }

  @Test
  func `multiple actions applied sequentially`() {
    let engine = RewriteEngine()
    let actions = [
      RewriteAction(type: .addHeader, phase: .request, headerName: "X-First", headerValue: "1"),
      RewriteAction(type: .addHeader, phase: .request, headerName: "X-Second", headerValue: "2"),
      RewriteAction(
        type: .modifyURL,
        phase: .request,
        findPattern: "/old",
        replaceString: "/new",
      ),
    ]

    let head = makeRequestHead(method: .GET, uri: "/old/path")
    let (newHead, _) = engine.applyRequestActions(actions, head: head, body: nil)

    #expect(newHead.headers["X-First"].first == "1")
    #expect(newHead.headers["X-Second"].first == "2")
    #expect(newHead.uri == "/new/path")
  }

  @Test
  func `empty actions returns original`() {
    let engine = RewriteEngine()
    let head = makeRequestHead(method: .GET, uri: "/api")
    let body = Data("test".utf8)

    let (newHead, newBody) = engine.applyRequestActions([], head: head, body: body)
    #expect(newHead.uri == "/api")
    #expect(newBody == body)
  }

  @Test
  func `empty header name skips action`() {
    let engine = RewriteEngine()
    let actions = [
      RewriteAction(type: .addHeader, phase: .request, headerName: "", headerValue: "value")
    ]

    let head = makeRequestHead(method: .GET, uri: "/api")
    let (newHead, _) = engine.applyRequestActions(actions, head: head, body: nil)

    #expect(newHead.headers.count == head.headers.count)
  }

  @Test
  func `rewrite rule codable round trip`() throws {
    let rule = RewriteRule(
      name: "Test Rule",
      matchPattern: "*api*",
      matchMethod: "POST",
      matchMode: .regex,
      actions: [
        RewriteAction(
          type: .addHeader,
          phase: .request,
          headerName: "X-Test",
          headerValue: "value",
        ),
        RewriteAction(
          type: .modifyBody,
          phase: .response,
          findPattern: "old",
          replaceString: "new",
          useRegex: true,
        ),
      ],
    )

    let data = try JSONEncoder().encode(rule)
    let decoded = try JSONDecoder().decode(RewriteRule.self, from: data)

    #expect(decoded.id == rule.id)
    #expect(decoded.name == rule.name)
    #expect(decoded.matchPattern == rule.matchPattern)
    #expect(decoded.matchMethod == rule.matchMethod)
    #expect(decoded.matchMode == rule.matchMode)
    #expect(decoded.actions.count == 2)
    #expect(decoded.actions[0].type == .addHeader)
    #expect(decoded.actions[1].type == .modifyBody)
    #expect(decoded.actions[1].useRegex == true)
  }

  @Test
  func `rewrite action codable round trip`() throws {
    let action = RewriteAction(
      type: .setStatusCode,
      phase: .response,
      statusCode: 503,
    )

    let data = try JSONEncoder().encode(action)
    let decoded = try JSONDecoder().decode(RewriteAction.self, from: data)

    #expect(decoded.id == action.id)
    #expect(decoded.type == .setStatusCode)
    #expect(decoded.phase == .response)
    #expect(decoded.statusCode == 503)
  }

  private nonisolated func makeRequestHead(
    method: HTTPMethod,
    uri: String,
  ) -> HTTPRequestHead {
    HTTPRequestHead(version: .http1_1, method: method, uri: uri)
  }

  private nonisolated func makeResponseHead(
    status: HTTPResponseStatus
  ) -> HTTPResponseHead {
    HTTPResponseHead(version: .http1_1, status: status)
  }
}
