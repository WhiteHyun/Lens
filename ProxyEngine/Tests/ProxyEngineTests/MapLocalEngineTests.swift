import Foundation
import Testing
@testable import ProxyEngine

@MainActor
struct MapLocalEngineTests {
  @Test
  func `matching rule glob wildcard`() {
    let engine = MapLocalEngine()
    let rule = MapLocalRule(
      name: "API Rule",
      matchPattern: "*example.com/api/*",
      localPath: "/tmp/response.json",
    )
    engine.rules.append(rule)

    let matched = engine.matchingRule(fullURL: "example.com/api/v1/users", method: "GET")
    #expect(matched != nil)
    #expect(matched?.id == rule.id)
  }

  @Test
  func `matching rule glob no match`() {
    let engine = MapLocalEngine()
    engine.rules.append(MapLocalRule(
      name: "API Rule",
      matchPattern: "*example.com/api/v2*",
      localPath: "/tmp/response.json",
    ))

    let matched = engine.matchingRule(fullURL: "example.com/api/v1/users", method: "GET")
    #expect(matched == nil)
  }

  @Test
  func `matching rule regex`() {
    let engine = MapLocalEngine()
    let rule = MapLocalRule(
      name: "Regex Rule",
      matchPattern: "example\\.com/api/v\\d+",
      matchMode: .regex,
      localPath: "/tmp/response.json",
    )
    engine.rules.append(rule)

    let matched = engine.matchingRule(fullURL: "example.com/api/v1/users", method: "GET")
    #expect(matched != nil)
  }

  @Test
  func `matching rule skips disabled`() {
    let engine = MapLocalEngine()
    engine.rules.append(MapLocalRule(
      isEnabled: false,
      name: "Disabled Rule",
      localPath: "/tmp/response.json",
    ))

    let matched = engine.matchingRule(fullURL: "example.com/path", method: "GET")
    #expect(matched == nil)
  }

  @Test
  func `matching rule method filter`() {
    let engine = MapLocalEngine()
    engine.rules.append(MapLocalRule(
      name: "POST Rule",
      matchMethod: "POST",
      localPath: "/tmp/response.json",
    ))

    let noMatch = engine.matchingRule(fullURL: "example.com/data", method: "GET")
    #expect(noMatch == nil)

    let matched = engine.matchingRule(fullURL: "example.com/data", method: "POST")
    #expect(matched != nil)
  }

  @Test
  func `matching rule method case insensitive`() {
    let engine = MapLocalEngine()
    engine.rules.append(MapLocalRule(
      name: "POST Rule",
      matchMethod: "POST",
      localPath: "/tmp/response.json",
    ))

    let matched = engine.matchingRule(fullURL: "example.com/data", method: "post")
    #expect(matched != nil)
  }

  @Test
  func `matching rule nil pattern matches any`() {
    let engine = MapLocalEngine()
    engine.rules.append(MapLocalRule(
      name: "Any URL Rule",
      localPath: "/tmp/response.json",
    ))

    let matched = engine.matchingRule(fullURL: "anything.com/any/path", method: "GET")
    #expect(matched != nil)
  }

  @Test
  func `matching rule empty pattern matches any`() {
    let engine = MapLocalEngine()
    engine.rules.append(MapLocalRule(
      name: "Empty Pattern Rule",
      matchPattern: "",
      localPath: "/tmp/response.json",
    ))

    let matched = engine.matchingRule(fullURL: "anything.com/any/path", method: "GET")
    #expect(matched != nil)
  }

  @Test
  func `matching rule empty method matches any`() {
    let engine = MapLocalEngine()
    engine.rules.append(MapLocalRule(
      name: "Any Method Rule",
      matchMethod: "",
      localPath: "/tmp/response.json",
    ))

    let matched = engine.matchingRule(fullURL: "example.com/path", method: "PATCH")
    #expect(matched != nil)
  }

  @Test
  func `matching rule no rules`() {
    let engine = MapLocalEngine()

    let matched = engine.matchingRule(fullURL: "example.com/path", method: "GET")
    #expect(matched == nil)
  }

  @Test
  func `matching rule skips empty local path`() {
    let engine = MapLocalEngine()
    engine.rules.append(MapLocalRule(
      name: "Empty Path Rule",
      localPath: "",
    ))

    let matched = engine.matchingRule(fullURL: "example.com/path", method: "GET")
    #expect(matched == nil)
  }

  @Test
  func `matching rule skips whitespace local path`() {
    let engine = MapLocalEngine()
    engine.rules.append(MapLocalRule(
      name: "Whitespace Path Rule",
      localPath: "   ",
    ))

    let matched = engine.matchingRule(fullURL: "example.com/path", method: "GET")
    #expect(matched == nil)
  }

  @Test
  func `matching rule first match wins`() {
    let engine = MapLocalEngine()
    let rule1 = MapLocalRule(
      name: "First",
      matchPattern: "*example.com*",
      localPath: "/tmp/first.json",
    )
    let rule2 = MapLocalRule(
      name: "Second",
      matchPattern: "*example.com*",
      localPath: "/tmp/second.json",
    )
    engine.rules.append(rule1)
    engine.rules.append(rule2)

    let matched = engine.matchingRule(fullURL: "example.com/path", method: "GET")
    #expect(matched?.id == rule1.id)
  }

  @Test
  func `mime type JSON`() {
    #expect(MapLocalEngine.mimeType(forExtension: "json") == "application/json")
  }

  @Test
  func `mime type HTML`() {
    #expect(MapLocalEngine.mimeType(forExtension: "html") == "text/html")
    #expect(MapLocalEngine.mimeType(forExtension: "htm") == "text/html")
  }

  @Test
  func `mime type images`() {
    #expect(MapLocalEngine.mimeType(forExtension: "png") == "image/png")
    #expect(MapLocalEngine.mimeType(forExtension: "jpg") == "image/jpeg")
    #expect(MapLocalEngine.mimeType(forExtension: "jpeg") == "image/jpeg")
    #expect(MapLocalEngine.mimeType(forExtension: "gif") == "image/gif")
    #expect(MapLocalEngine.mimeType(forExtension: "svg") == "image/svg+xml")
  }

  @Test
  func `mime type unknown`() {
    #expect(MapLocalEngine.mimeType(forExtension: "xyz") == "application/octet-stream")
  }

  @Test
  func `mime type case insensitive`() {
    #expect(MapLocalEngine.mimeType(forExtension: "JSON") == "application/json")
    #expect(MapLocalEngine.mimeType(forExtension: "PNG") == "image/png")
  }

  @Test
  func `response metadata uses custom header before explicit override`() {
    let rule = MapLocalRule(
      name: "Header override",
      responseSource: .inlineBody,
      responseBody: "{}",
      responseContentType: "application/json",
      responseHeaders: [("content-type", "application/problem+json")],
    )

    let metadata = MapLocalResponseMetadataResolver.resolve(for: rule)

    #expect(metadata.contentType == "application/problem+json")
    #expect(metadata.contentTypeSource == .customHeader)
  }

  @Test
  func `response metadata uses explicit override before inference`() {
    let rule = MapLocalRule(
      name: "Explicit override",
      responseSource: .localFile,
      localPath: "/tmp/response.json",
      responseContentType: "application/vnd.api+json",
    )

    let metadata = MapLocalResponseMetadataResolver.resolve(for: rule)

    #expect(metadata.contentType == "application/vnd.api+json")
    #expect(metadata.contentTypeSource == .explicitOverride)
  }

  @Test
  func `response metadata infers from inline body and local extension`() {
    let inlineMetadata = MapLocalResponseMetadataResolver.resolve(for: MapLocalRule(
      name: "Inline",
      responseSource: .inlineBody,
      responseBody: "{\"ok\":true}",
    ))
    let fileMetadata = MapLocalResponseMetadataResolver.resolve(for: MapLocalRule(
      name: "File",
      responseSource: .localFile,
      localPath: "/tmp/response.png",
    ))

    #expect(inlineMetadata == MapLocalResolvedResponseMetadata(
      contentType: "application/json",
      contentTypeSource: .inferred,
    ))
    #expect(fileMetadata == MapLocalResolvedResponseMetadata(
      contentType: "image/png",
      contentTypeSource: .inferred,
    ))
  }

  @Test
  func `matching rule inline body`() {
    let engine = MapLocalEngine()
    let rule = MapLocalRule(
      name: "Inline Rule",
      matchPattern: "*example.com/api*",
      responseSource: .inlineBody,
      responseBody: "{\"status\": \"ok\"}",
      responseContentType: "application/json",
    )
    engine.rules.append(rule)

    let matched = engine.matchingRule(fullURL: "example.com/api/test", method: "GET")
    #expect(matched != nil)
    #expect(matched?.responseSource == .inlineBody)
    #expect(matched?.responseBody == "{\"status\": \"ok\"}")
  }

  @Test
  func `matching rule accepts an explicit empty inline body`() {
    let engine = MapLocalEngine()
    engine.rules.append(MapLocalRule(
      name: "Empty Inline",
      responseSource: .inlineBody,
      responseBody: "",
    ))

    let matched = engine.matchingRule(fullURL: "example.com/path", method: "GET")
    #expect(matched?.id == engine.rules.first?.id)
    #expect(matched?.responseBody == "")
  }

  @Test
  func `matching rule skips nil inline body`() {
    let engine = MapLocalEngine()
    engine.rules.append(MapLocalRule(
      name: "Nil Inline",
      responseSource: .inlineBody,
      responseBody: nil,
    ))

    let matched = engine.matchingRule(fullURL: "example.com/path", method: "GET")
    #expect(matched == nil)
  }

  @Test
  func `has valid response source local file`() {
    let validRule = MapLocalRule(name: "Valid", localPath: "/tmp/file.json")
    #expect(validRule.hasValidResponseSource == true)

    let emptyRule = MapLocalRule(name: "Empty", localPath: "")
    #expect(emptyRule.hasValidResponseSource == false)

    let whitespaceRule = MapLocalRule(name: "Whitespace", localPath: "   ")
    #expect(whitespaceRule.hasValidResponseSource == false)
  }

  @Test
  func `has valid response source inline body`() {
    let validRule = MapLocalRule(
      name: "Valid",
      responseSource: .inlineBody,
      responseBody: "body",
    )
    #expect(validRule.hasValidResponseSource == true)

    let emptyRule = MapLocalRule(
      name: "Empty",
      responseSource: .inlineBody,
      responseBody: "",
    )
    #expect(emptyRule.hasValidResponseSource == true)

    let nilRule = MapLocalRule(
      name: "Nil",
      responseSource: .inlineBody,
      responseBody: nil,
    )
    #expect(nilRule.hasValidResponseSource == false)
  }

  @Test
  func `mime type from body JSON`() {
    #expect(MapLocalEngine.mimeType(fromBody: "{\"key\": \"value\"}") == "application/json")
    #expect(MapLocalEngine.mimeType(fromBody: "[1, 2, 3]") == "application/json")
    #expect(MapLocalEngine.mimeType(fromBody: "  { \"key\": 1 }  ") == "application/json")
  }

  @Test
  func `mime type from body XML`() {
    #expect(MapLocalEngine.mimeType(fromBody: "<?xml version=\"1.0\"?>") == "application/xml")
    #expect(MapLocalEngine.mimeType(fromBody: "<xml>data</xml>") == "text/plain")
  }

  @Test
  func `mime type from body HTML`() {
    #expect(MapLocalEngine.mimeType(fromBody: "<!DOCTYPE html>") == "text/html")
    #expect(MapLocalEngine.mimeType(fromBody: "<html>") == "text/html")
  }

  @Test
  func `mime type from body plain text`() {
    #expect(MapLocalEngine.mimeType(fromBody: "Hello, World!") == "text/plain")
  }
}

@MainActor
struct MapLocalMatchLimitTests {
  private let url = "https://api.example.com/login"

  private func rule(_ name: String, limit: Int?, status: Int = 200, isEnabled: Bool = true) -> MapLocalRule {
    MapLocalRule(
      isEnabled: isEnabled,
      name: name,
      matchPattern: "*api.example.com/login",
      matchMethod: "POST",
      responseSource: .inlineBody,
      responseBody: "{}",
      statusCode: status,
      matchLimit: limit,
    )
  }

  private func claim(_ engine: MapLocalEngine) -> String? {
    engine.claimMatchingRule(fullURL: url, method: "POST")?.name
  }

  @Test
  func `a rule answers as many requests as its limit, then steps aside`() {
    let engine = MapLocalEngine()
    let twice = rule("twice", limit: 2)
    engine.rules = [twice]

    #expect(claim(engine) == "twice")
    #expect(engine.matchesLeft(for: twice) == 1)
    #expect(claim(engine) == "twice")
    #expect(engine.matchesLeft(for: twice) == 0)
    #expect(claim(engine) == nil)
    #expect(engine.matchCounts[twice.id] == MapLocalMatchCount(used: 2, limit: 2))
  }

  @Test
  func `rules with limits on one request answer in order, then the server does`() {
    let engine = MapLocalEngine()
    engine.rules = [rule("500", limit: 1, status: 500), rule("401", limit: 1, status: 401)]

    #expect(claim(engine) == "500")
    #expect(claim(engine) == "401")
    #expect(claim(engine) == nil)
  }

  @Test
  func `a rule without a limit below takes over for good`() {
    let engine = MapLocalEngine()
    engine.rules = [rule("once", limit: 1), rule("always", limit: nil)]

    #expect(claim(engine) == "once")
    #expect(claim(engine) == "always")
    #expect(claim(engine) == "always")
    #expect(engine.matchCounts.count == 1)
  }

  @Test
  func `looking a rule up doesn't count`() {
    let engine = MapLocalEngine()
    engine.rules = [rule("once", limit: 1)]

    #expect(engine.matchingRule(fullURL: url, method: "POST")?.name == "once")
    #expect(engine.matchingRule(fullURL: url, method: "POST")?.name == "once")
    #expect(engine.matchCounts.isEmpty)
    #expect(claim(engine) == "once")
    #expect(engine.matchingRule(fullURL: url, method: "POST") == nil)
  }

  @Test
  func `a request the rule doesn't answer isn't counted`() {
    let engine = MapLocalEngine()
    let off = rule("off", limit: 1, isEnabled: false)
    let inFolderThatIsOff = rule("folder off", limit: 1)
    var noSource = rule("no source", limit: 1)
    noSource.responseBody = nil
    engine.rules = [off, inFolderThatIsOff, noSource]
    engine.inactiveRuleIDs = [inFolderThatIsOff.id]

    #expect(claim(engine) == nil)
    #expect(engine.claimMatchingRule(fullURL: url, method: "GET") == nil)
    #expect(engine.matchCounts.isEmpty)
  }

  @Test
  func `the count outlives the rules being replaced, as a change to any rule does`() {
    let engine = MapLocalEngine()
    var once = rule("once", limit: 1)
    engine.rules = [once]
    #expect(claim(engine) == "once")

    once.name = "renamed"
    once.responseBody = "{\"edited\":true}"
    engine.rules = [once, rule("other", limit: nil)]

    #expect(engine.matchesLeft(for: once) == 0)
    #expect(claim(engine) == "other")
  }

  @Test
  func `switching the rule off and on starts the count over`() {
    let engine = MapLocalEngine()
    var once = rule("once", limit: 1)
    engine.rules = [once]
    #expect(claim(engine) == "once")

    once.isEnabled = false
    engine.rules = [once]
    #expect(engine.matchesLeft(for: once) == 0)
    once.isEnabled = true
    engine.rules = [once]

    #expect(engine.matchesLeft(for: once) == 1)
    #expect(claim(engine) == "once")
  }

  @Test
  func `switching the rule off and on starts the count over as the core sets it`() {
    let engine = MapLocalEngine()
    var once = rule("once", limit: 1)
    engine.rules = [once]
    engine.inactiveRuleIDs = []
    #expect(claim(engine) == "once")

    once.isEnabled = false
    engine.rules = [once]
    engine.inactiveRuleIDs = [once.id]
    #expect(claim(engine) == nil)

    once.isEnabled = true
    engine.rules = [once]
    #expect(engine.matchesLeft(for: once) == 0)
    engine.inactiveRuleIDs = []

    #expect(engine.matchesLeft(for: once) == 1)
    #expect(claim(engine) == "once")
  }

  @Test
  func `a used-up rule in a folder that is off stays used up through another Space`() {
    let engine = MapLocalEngine()
    let once = rule("once", limit: 1)
    let elsewhere = rule("elsewhere", limit: nil)
    engine.rules = [once]
    engine.inactiveRuleIDs = []
    #expect(claim(engine) == "once")
    engine.inactiveRuleIDs = [once.id]
    engine.rules = [elsewhere]
    engine.inactiveRuleIDs = []
    engine.rules = [once]
    engine.inactiveRuleIDs = [once.id]

    #expect(engine.matchesLeft(for: once) == 0)

    engine.inactiveRuleIDs = []
    #expect(claim(engine) == "once")
  }

  @Test
  func `switching a folder above the rule off and on starts the count over`() {
    let engine = MapLocalEngine()
    let once = rule("once", limit: 1)
    engine.rules = [once]
    #expect(claim(engine) == "once")

    engine.inactiveRuleIDs = [once.id]
    #expect(engine.matchesLeft(for: once) == 0)
    engine.inactiveRuleIDs = []

    #expect(claim(engine) == "once")
  }

  @Test
  func `changing the limit starts the count over`() {
    let engine = MapLocalEngine()
    var limited = rule("limited", limit: 1)
    engine.rules = [limited]
    #expect(claim(engine) == "limited")

    limited.matchLimit = 3
    engine.rules = [limited]
    #expect(engine.matchesLeft(for: limited) == 3)

    limited.matchLimit = nil
    engine.rules = [limited]
    #expect(engine.matchCounts.isEmpty)
    #expect(engine.matchesLeft(for: limited) == nil)
  }

  @Test
  func `a rule that comes back from another Space carries on`() {
    let engine = MapLocalEngine()
    let once = rule("once", limit: 1)
    engine.rules = [once]
    #expect(claim(engine) == "once")

    engine.rules = [rule("elsewhere", limit: nil)]
    engine.inactiveRuleIDs = []
    engine.rules = [once]

    #expect(engine.matchesLeft(for: once) == 0)
    #expect(claim(engine) == nil)
  }

  @Test
  func `Reset Count starts the named rules over`() {
    let engine = MapLocalEngine()
    let first = rule("first", limit: 1)
    let second = rule("second", limit: 1)
    engine.rules = [first, second]
    #expect(claim(engine) == "first")
    #expect(claim(engine) == "second")

    engine.resetMatchCounts(for: [first.id])

    #expect(claim(engine) == "first")
    #expect(claim(engine) == nil)
  }

  @Test
  func `counts written down before a restart are taken up`() {
    let engine = MapLocalEngine()
    let used = rule("used", limit: 1)
    let relimited = rule("relimited", limit: 3)
    let elsewhere = UUID()
    engine.restoreMatchCounts([
      used.id: MapLocalMatchCount(used: 1, limit: 1),
      relimited.id: MapLocalMatchCount(used: 1, limit: 1),
      elsewhere: MapLocalMatchCount(used: 2, limit: 2),
    ])
    engine.rules = [used, relimited]

    #expect(engine.matchesLeft(for: used) == 0)
    #expect(engine.matchesLeft(for: relimited) == 3)
    #expect(engine.matchCounts[elsewhere] == MapLocalMatchCount(used: 2, limit: 2))

    engine.restoreMatchCounts([relimited.id: MapLocalMatchCount(used: 1, limit: 1)])
    #expect(engine.matchesLeft(for: relimited) == 3)

    engine.restoreMatchCounts([relimited.id: MapLocalMatchCount(used: -5, limit: 3)])
    #expect(engine.matchesLeft(for: relimited) == 3)

    engine.forgetMatchCounts(except: [used.id])
    #expect(engine.matchCounts.keys.sorted { $0.uuidString < $1.uuidString } == [used.id])
  }

  @Test
  func `requests that arrive together get exactly as many answers as the limit`() async {
    let engine = MapLocalEngine()
    engine.rules = [rule("three", limit: 3)]
    let url = url

    let requests = (0 ..< 50).map { _ in
      Task { @MainActor in engine.claimMatchingRule(fullURL: url, method: "POST") != nil }
    }
    var answered = 0
    for request in requests where await request.value {
      answered += 1
    }

    #expect(answered == 3)
  }

  @Test
  func `a stored rule keeps the limit, and one out of range is brought into range`() throws {
    let limited = rule("limited", limit: 2)
    let decoded = try JSONDecoder().decode(MapLocalRule.self, from: JSONEncoder().encode(limited))
    #expect(decoded == limited)

    let json = try #require(String(data: JSONEncoder().encode(rule("every time", limit: nil)), encoding: .utf8))
    #expect(!json.contains("matchLimit"))
    #expect(try JSONDecoder().decode(MapLocalRule.self, from: Data(json.utf8)).matchLimit == nil)

    for (stored, read) in [(0, 1), (-1, 1), (1000, 999)] {
      let other = json.replacingOccurrences(of: "\"statusCode\"", with: "\"matchLimit\":\(stored),\"statusCode\"")
      #expect(try JSONDecoder().decode(MapLocalRule.self, from: Data(other.utf8)).matchLimit == read)
    }
  }
}
