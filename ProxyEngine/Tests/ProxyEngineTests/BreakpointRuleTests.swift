import Foundation
import Testing
@testable import ProxyEngine

struct BreakpointRuleTests {
  @Test
  func `default init values`() {
    let rule = BreakpointRule(name: "Test Rule")
    #expect(rule.isEnabled)
    #expect(rule.name == "Test Rule")
    #expect(rule.matchPattern == nil)
    #expect(rule.matchMethod == nil)
    #expect(rule.matchMode == .glob)
    #expect(rule.interceptRequest)
    #expect(!rule.interceptResponse)
  }

  @Test
  func `custom init`() {
    let id = UUID()
    let rule = BreakpointRule(
      id: id,
      isEnabled: false,
      name: "Custom Rule",
      matchPattern: "*example.com/api/*",
      matchMethod: "POST",
      matchMode: .regex,
      interceptRequest: false,
      interceptResponse: true,
    )
    #expect(rule.id == id)
    #expect(!rule.isEnabled)
    #expect(rule.name == "Custom Rule")
    #expect(rule.matchPattern == "*example.com/api/*")
    #expect(rule.matchMethod == "POST")
    #expect(rule.matchMode == .regex)
    #expect(!rule.interceptRequest)
    #expect(rule.interceptResponse)
  }

  @Test
  func `codable roundtrip`() throws {
    let original = BreakpointRule(
      isEnabled: false,
      name: "Encoded Rule",
      matchPattern: "*example.com/api/*",
      matchMethod: "DELETE",
      matchMode: .regex,
      interceptRequest: true,
      interceptResponse: true,
    )

    let data = try JSONEncoder().encode(original)
    let decoded = try JSONDecoder().decode(BreakpointRule.self, from: data)

    #expect(decoded.id == original.id)
    #expect(decoded.isEnabled == original.isEnabled)
    #expect(decoded.name == original.name)
    #expect(decoded.matchPattern == original.matchPattern)
    #expect(decoded.matchMethod == original.matchMethod)
    #expect(decoded.matchMode == original.matchMode)
    #expect(decoded.interceptRequest == original.interceptRequest)
    #expect(decoded.interceptResponse == original.interceptResponse)
  }

  @Test
  func `codable roundtrip nil fields`() throws {
    let original = BreakpointRule(name: "Minimal Rule")

    let data = try JSONEncoder().encode(original)
    let decoded = try JSONDecoder().decode(BreakpointRule.self, from: data)

    #expect(decoded.id == original.id)
    #expect(decoded.name == original.name)
    #expect(decoded.matchPattern == nil)
    #expect(decoded.matchMethod == nil)
    #expect(decoded.matchMode == .glob)
  }

  @Test
  func `codable migration host and URL`() throws {
    let json = """
      {
          "id": "00000000-0000-0000-0000-000000000001",
          "isEnabled": true,
          "name": "Legacy Rule",
          "matchURL": "/api",
          "matchHost": "example.com",
          "interceptRequest": true,
          "interceptResponse": false
      }
      """
    let data = Data(json.utf8)
    let decoded = try JSONDecoder().decode(BreakpointRule.self, from: data)

    #expect(decoded.matchPattern == "*example.com*/api*")
    #expect(decoded.matchMode == .glob)
  }

  @Test
  func `codable migration URL only`() throws {
    let json = """
      {
          "id": "00000000-0000-0000-0000-000000000002",
          "isEnabled": true,
          "name": "URL Only",
          "matchURL": "/api/v1",
          "interceptRequest": true,
          "interceptResponse": false
      }
      """
    let data = Data(json.utf8)
    let decoded = try JSONDecoder().decode(BreakpointRule.self, from: data)

    #expect(decoded.matchPattern == "*/api/v1*")
    #expect(decoded.matchMode == .glob)
  }

  @Test
  func `codable migration host only`() throws {
    let json = """
      {
          "id": "00000000-0000-0000-0000-000000000003",
          "isEnabled": true,
          "name": "Host Only",
          "matchHost": "example.com",
          "interceptRequest": true,
          "interceptResponse": false
      }
      """
    let data = Data(json.utf8)
    let decoded = try JSONDecoder().decode(BreakpointRule.self, from: data)

    #expect(decoded.matchPattern == "*example.com*")
    #expect(decoded.matchMode == .glob)
  }

  @Test
  func `codable migration both nil`() throws {
    let json = """
      {
          "id": "00000000-0000-0000-0000-000000000004",
          "isEnabled": true,
          "name": "No Pattern",
          "interceptRequest": true,
          "interceptResponse": false
      }
      """
    let data = Data(json.utf8)
    let decoded = try JSONDecoder().decode(BreakpointRule.self, from: data)

    #expect(decoded.matchPattern == nil)
    #expect(decoded.matchMode == .glob)
  }

  @Test
  func `match mode default is glob`() {
    let rule = BreakpointRule(name: "Default")
    #expect(rule.matchMode == .glob)
  }

  @Test
  func `match mode all cases`() {
    let cases = MatchMode.allCases
    #expect(cases.count == 2)
    #expect(cases.contains(.glob))
    #expect(cases.contains(.regex))
  }

  @Test
  func `migrate to glob both empty`() {
    #expect(BreakpointRule.migrateToGlob(host: nil, url: nil) == nil)
    #expect(BreakpointRule.migrateToGlob(host: "", url: "") == nil)
    #expect(BreakpointRule.migrateToGlob(host: "  ", url: "  ") == nil)
  }

  @Test
  func `migrate to glob host only`() {
    #expect(BreakpointRule.migrateToGlob(host: "example.com", url: nil) == "*example.com*")
  }

  @Test
  func `migrate to glob URL only`() {
    #expect(BreakpointRule.migrateToGlob(host: nil, url: "/api") == "*/api*")
  }

  @Test
  func `migrate to glob both`() {
    #expect(BreakpointRule.migrateToGlob(host: "example.com", url: "/api") == "*example.com*/api*")
  }
}
