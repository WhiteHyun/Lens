import Foundation
import LensMCPProtocol
import LensMCPServer
import ProxyEngine
import Testing

struct ControlToolsTests {
  private let client: ClientIdentity = .init(name: "claude-code", version: "2.1.0")

  private func toolbox(_ control: FakeControl, transactions: [TransactionSnapshot] = []) -> MCPToolbox {
    MCPToolbox(snapshots: FixedSnapshots(transactions: transactions), control: control)
  }

  private func call(_ control: FakeControl, _ tool: String, _ arguments: JSONValue) async -> ToolResult {
    await toolbox(control).call(tool, arguments: arguments, client: client)
  }

  @Test
  func `control tools refuse while Control is off`() async {
    let control = FakeControl(enabled: false)

    let result = await call(control, "create_rule", ["kind": "breakpoint", "name": "Pause"])

    #expect(result.isError)
    #expect(result.texts.first?.contains("Settings › MCP") == true)
    #expect(await control.clients.isEmpty)
  }

  @Test
  func `a toolbox without the app's control seam has no control tools`() async {
    let result = await MCPToolbox(snapshots: FixedSnapshots(transactions: []))
      .call("set_breakpoints_armed", arguments: ["armed": true])

    #expect(result.isError)
  }

  @Test
  func `list_rules reads rules even while Control is off`() async throws {
    let mine = BreakpointRule(name: "Pause orders", matchPattern: "*/orders*", matchMethod: "POST")
    let agents = MapLocalRule(
      name: "Fake 500",
      matchPattern: "*/items",
      responseSource: .inlineBody,
      responseBody: #"{"error":"boom"}"#,
      responseContentType: "application/json",
      statusCode: 500,
    )
    let control = FakeControl(enabled: false, inventory: RuleInventory(
      spaceName: "Checkout iOS",
      canEdit: true,
      breakpointsArmed: true,
      breakpoints: [mine],
      mapLocal: [agents],
      agentRuleIDs: [agents.id],
    ))

    let output = try await call(control, "list_rules", [:]).json()

    #expect(output["space"] == "Checkout iOS")
    #expect(output["breakpoints_armed"] == true)
    #expect(output["can_edit"] == true)
    let rules = try #require(output["rules"]?.arrayValue)
    #expect(rules.map { $0["kind"] } == ["map_local", "breakpoint"])
    #expect(rules.map { $0["via_mcp"] } == [true, false])
    #expect(rules[0]["status"] == 500)
    #expect(rules[0]["summary"] == "ANY */items → respond 500 (application/json, inline body)")
    #expect(rules[1]["summary"] == "POST */orders* → pause request")
  }

  @Test
  func `list_rules says when a rule's folder is off`() async throws {
    let parked = RewriteRule(name: "Parked header")
    let live = RewriteRule(name: "Live header")
    let control = FakeControl(inventory: RuleInventory(
      spaceName: "Personal",
      canEdit: true,
      breakpointsArmed: false,
      rewrite: [parked, live],
      inactiveRuleIDs: [parked.id],
    ))

    let output = try await call(control, "list_rules", [:]).json()

    let rules = try #require(output["rules"]?.arrayValue)
    #expect(rules.map { $0["enabled"] } == [true, true])
    #expect(rules.map { $0["applies"] } == [false, true])
  }

  @Test
  func `list_rules says what a Map Local rule's match limit has left`() async throws {
    func mock(_ name: String, limit: Int?) -> MapLocalRule {
      MapLocalRule(name: name, matchPattern: "*/login", responseSource: .inlineBody, responseBody: "{}", matchLimit: limit)
    }
    let fresh = mock("Fresh", limit: 3)
    let partly = mock("Partly", limit: 3)
    let usedUp = mock("Used up", limit: 1)
    let relimited = mock("Relimited", limit: 2)
    let always = mock("Always", limit: nil)
    let control = FakeControl(inventory: RuleInventory(
      spaceName: "Personal",
      canEdit: true,
      breakpointsArmed: false,
      mapLocal: [fresh, partly, usedUp, relimited, always],
      mapLocalMatchCounts: [
        partly.id: MapLocalMatchCount(used: 1, limit: 3),
        usedUp.id: MapLocalMatchCount(used: 1, limit: 1),
        relimited.id: MapLocalMatchCount(used: 1, limit: 1),
      ],
    ))

    let output = try await call(control, "list_rules", [:]).json()

    let rules = try #require(output["rules"]?.arrayValue)
    #expect(rules.map { $0["match_limit"] } == [3, 3, 1, 2, nil])
    #expect(rules.map { $0["matches_left"] } == [3, 2, 0, 2, nil])
    #expect(rules.map { $0["applies"] } == [true, true, false, true, true])
    #expect(rules[1]["summary"] == "ANY */login → respond 200 (inline body) · 2 of 3 left")
    #expect(rules[2]["summary"] == "ANY */login → respond 200 (inline body) · used up")
    #expect(rules[4]["summary"] == "ANY */login → respond 200 (inline body)")
  }

  @Test
  func `create_rule gives a Map Local rule a match limit`() async throws {
    let control = FakeControl()

    let output = try await call(control, "create_rule", [
      "kind": "map_local",
      "name": "Fail once",
      "match_pattern": "*/login",
      "method": "POST",
      "status": 500,
      "match_limit": 1,
    ]).json()

    #expect(await control.inventory.mapLocal.first?.matchLimit == 1)
    #expect(output["rule"]?["match_limit"] == 1)
    #expect(output["rule"]?["matches_left"] == 1)
    #expect(output["rule"]?["applies"] == true)

    let id = try #require(await control.inventory.mapLocal.first?.id)
    let deleted = try await call(control, "delete_rule", ["id": .string(id.uuidString)]).json()
    #expect(deleted["deleted"]?["match_limit"] == 1)
    #expect(deleted["deleted"]?["matches_left"] == nil)
    #expect(deleted["deleted"]?["summary"] == "POST */login → respond 500 (inline body) · answers 1")
  }

  @Test
  func `create_rule refuses a match limit out of range or on another kind`() async {
    let control = FakeControl()

    for limit in [0, 1000] {
      let result = await call(control, "create_rule", ["kind": "map_local", "name": "Mock", "match_limit": .integer(limit)])
      #expect(result.isError)
      #expect(result.texts.first?.contains("`match_limit` must be an integer from 1 to 999.") == true)
    }
    let result = await call(control, "create_rule", ["kind": "breakpoint", "name": "Pause", "match_limit": 1])
    #expect(result.isError)
    #expect(result.texts.first?.contains("`match_limit` applies only to map_local rules.") == true)
    #expect(await control.inventory.mapLocal.isEmpty)
    #expect(await control.inventory.breakpoints.isEmpty)
  }

  @Test
  func `the tools' match_limit schema has the rule's range`() throws {
    for name in ["create_rule", "create_map_local_from_transaction"] {
      let tool = try #require(LensToolCatalog.controlTools.first { $0.name == name })
      let schema = try #require(tool.inputSchema["properties"]?["match_limit"])
      #expect(schema["minimum"] == .integer(MapLocalRule.matchLimitRange.lowerBound))
      #expect(schema["maximum"] == .integer(MapLocalRule.matchLimitRange.upperBound))
    }
  }

  @Test
  func `create_rule builds a breakpoint from tool arguments`() async throws {
    let control = FakeControl()

    let output = try await call(control, "create_rule", [
      "kind": "breakpoint",
      "name": "Pause checkout",
      "match_pattern": "*checkout*",
      "method": "post",
      "pause_response": true,
    ]).json()

    let rule = try #require(await control.inventory.breakpoints.first)
    #expect(rule.name == "Pause checkout")
    #expect(rule.matchPattern == "*checkout*")
    #expect(rule.matchMode == .glob)
    #expect(rule.matchMethod == "POST")
    #expect(rule.interceptRequest)
    #expect(rule.interceptResponse)
    #expect(output["rule"]?["id"] == .string(rule.id.uuidString))
    #expect(output["rule"]?["via_mcp"] == true)
    #expect(await control.clients == [client])
  }

  @Test
  func `create_rule builds an inline Map Local response`() async throws {
    let control = FakeControl()

    _ = await call(control, "create_rule", [
      "kind": "map_local",
      "name": "Empty cart",
      "match_pattern": "^https://api\\.example\\.com/cart$",
      "match_mode": "regex",
      "status": 503,
      "content_type": "application/json",
      "body": #"{"items":[]}"#,
      "headers": [["Retry-After", "30"]],
    ])

    let rule = try #require(await control.inventory.mapLocal.first)
    #expect(rule.matchMode == .regex)
    #expect(rule.responseSource == .inlineBody)
    #expect(rule.statusCode == 503)
    #expect(rule.responseBody == #"{"items":[]}"#)
    #expect(rule.responseContentType == "application/json")
    #expect(rule.responseHeaders.map(\.0) == ["Retry-After"])
  }

  @Test
  func `create_rule maps rewrite actions`() async throws {
    let control = FakeControl()

    _ = await call(control, "create_rule", [
      "kind": "rewrite",
      "name": "Stage auth",
      "actions": [
        ["type": "add_header", "phase": "request", "header_name": "X-Env", "header_value": "stage"],
        ["type": "modify_body", "phase": "response", "find": "\"beta\":false", "replace": "\"beta\":true"],
        ["type": "set_status", "phase": "response", "status": 418],
      ],
    ])

    let rule = try #require(await control.inventory.rewrite.first)
    #expect(rule.actions.map(\.type) == [.addHeader, .modifyBody, .setStatusCode])
    #expect(rule.actions.map(\.phase) == [.request, .response, .response])
    #expect(rule.actions[0].headerName == "X-Env")
    #expect(rule.actions[1].replaceString == "\"beta\":true")
    #expect(rule.actions[2].statusCode == 418)
  }

  @Test(arguments: [
    (["kind": "breakpoint"] as JSONValue, "name"),
    (["kind": "planet", "name": "x"] as JSONValue, "kind"),
    (["kind": "breakpoint", "name": "x", "pause_request": false] as JSONValue, "pause_request"),
    (["kind": "rewrite", "name": "x"] as JSONValue, "actions"),
    (["kind": "rewrite", "name": "x", "actions": [["type": "teleport"]]] as JSONValue, "add_header"),
    (["kind": "breakpoint", "name": "x", "match_pattern": "(", "match_mode": "regex"] as JSONValue, "regular expression"),
  ])
  func `create_rule explains invalid arguments`(arguments: JSONValue, hint: String) async {
    let control = FakeControl()

    let result = await call(control, "create_rule", arguments)

    #expect(result.isError)
    #expect(result.texts.first?.contains(hint) == true, "\(result.texts)")
    #expect(await control.clients.isEmpty)
  }

  @Test
  func `create_map_local_from_transaction passes the capture and overrides to the app`() async throws {
    let control = FakeControl()
    let id = UUID()

    let output = try await call(control, "create_map_local_from_transaction", [
      "id": .string(id.uuidString),
      "status": 500,
      "body": #"{"error":"boom"}"#,
      "headers": [["X-Mock", "1"]],
    ]).json()

    let (requestedID, overrides) = try #require(await control.mapLocalRequests.first)
    #expect(requestedID == id)
    #expect(overrides.statusCode == 500)
    #expect(overrides.body == #"{"error":"boom"}"#)
    #expect(overrides.headers == [OrderedHeader(name: "X-Mock", value: "1")])
    #expect(output["rule"]?["status"] == 500)
  }

  @Test
  func `rules can be switched off, deleted, and breakpoints armed`() async throws {
    let rule = RewriteRule(name: "Header", actions: [RewriteAction(type: .addHeader, headerName: "A", headerValue: "1")])
    let control = FakeControl(inventory: RuleInventory(
      spaceName: "Personal",
      canEdit: true,
      breakpointsArmed: false,
      rewrite: [rule],
    ))

    let disabled = try await call(control, "set_rule_enabled", ["id": .string(rule.id.uuidString), "enabled": false]).json()
    #expect(disabled["rule"]?["enabled"] == false)

    let armed = try await call(control, "set_breakpoints_armed", ["armed": true]).json()
    #expect(armed["breakpoints_armed"] == true)
    #expect(await control.inventory.breakpointsArmed)

    let deleted = try await call(control, "delete_rule", ["id": .string(rule.id.uuidString)]).json()
    #expect(deleted["deleted"]?["name"] == "Header")
    #expect(await control.inventory.rewrite.isEmpty)
  }

  @Test
  func `the app's refusal reaches the agent`() async {
    let control = FakeControl()
    await control.setFailure(ControlFailure("This shared Space is read-only for you."))

    let result = await call(control, "set_breakpoints_armed", ["armed": true])

    #expect(result.isError)
    #expect(result.texts.first == "This shared Space is read-only for you.")
  }
}
