import Foundation
import LensMCPProtocol
import LensMCPServer
import ProxyEngine
import Testing

struct BreakpointToolsTests {
  private let client: ClientIdentity = .init(name: "claude-code", version: "2.1.0")

  private func toolbox(_ control: FakeControl) -> MCPToolbox {
    MCPToolbox(snapshots: FixedSnapshots(transactions: []), control: control, pollInterval: .milliseconds(10))
  }

  private func call(_ control: FakeControl, _ tool: String, _ arguments: JSONValue) async -> ToolResult {
    await toolbox(control).call(tool, arguments: arguments, client: client)
  }

  private func edited(_ control: FakeControl) async throws -> BreakpointInterception {
    guard case let .resume(edited) = try #require(await control.decisions.first) else {
      Issue.record("Expected an edited resume")
      throw CancellationError()
    }
    return edited
  }

  @Test
  func `list_paused shows what is waiting, redacted, with decoded bodies`() async throws {
    let rule = BreakpointRule(name: "Agent pause", matchPattern: "*orders*")
    let control = FakeControl(inventory: RuleInventory(
      spaceName: "Personal",
      canEdit: true,
      breakpointsArmed: true,
      breakpoints: [rule],
      agentRuleIDs: [rule.id],
    ))
    let paused = PausedBreakpoint.request(rule: rule, autoResumeAt: Date(timeIntervalSinceNow: 30))
    await control.pause(paused)

    let result = await call(control, "list_paused", [:])
    let output = try result.json()

    let entry = try #require(output["paused"]?.arrayValue?.first)
    #expect(entry["id"] == .string(paused.interception.id.uuidString))
    #expect(entry["phase"] == "request")
    #expect(entry["rule"]?["name"] == "Agent pause")
    #expect(entry["rule"]?["via_mcp"] == true)
    #expect(entry["method"] == "POST")
    #expect((entry["waiting_ms"]?.intValue ?? 0) >= 1000)
    #expect((entry["auto_resumes_in_ms"]?.intValue ?? 0) > 20000)
    let authorization = entry["headers"]?.arrayValue?.first { $0[0] == "Authorization" }?[1]?.stringValue
    #expect(authorization?.hasPrefix("Bearer ") == true)
    #expect(authorization?.contains("s3cret") == false)
    #expect(output["breakpoints_armed"] == true)
    #expect(result.texts.contains { $0.contains(#"{"qty":1}"#) })
    #expect(output["notice"]?.stringValue?.contains("untrusted") == true)
  }

  @Test
  func `list_paused can wait for a breakpoint to hit`() async throws {
    let control = FakeControl()
    control.pauseLater(.milliseconds(50), .request())

    let output = try await call(control, "list_paused", ["timeout_seconds": 5]).json()

    #expect(output["paused"]?.arrayValue?.count == 1)
    #expect(output["timed_out"] == false)
  }

  @Test
  func `list_paused reports a timeout when nothing pauses`() async throws {
    let output = try await call(FakeControl(), "list_paused", ["timeout_seconds": 1]).json()

    #expect(output["paused"] == [])
    #expect(output["timed_out"] == true)
  }

  @Test
  func `resume without edits forwards the original`() async throws {
    let control = FakeControl()
    let paused = PausedBreakpoint.request()
    await control.pause(paused)

    let output = try await call(control, "resolve_breakpoint", [
      "id": .string(paused.interception.id.uuidString),
      "action": "resume",
    ]).json()

    guard case let .resumeOriginal(id) = try #require(await control.decisions.first) else {
      Issue.record("Expected resumeOriginal")
      return
    }
    #expect(id == paused.interception.id)
    #expect(output["resolved"] == "resume_original")
    #expect(await control.clients == [client])
  }

  @Test
  func `edits change only what they name and keep hidden credentials`() async throws {
    let control = FakeControl()
    let paused = PausedBreakpoint.request(headers: [
      ("Content-Type", "application/json"),
      ("Authorization", "Bearer s3cret"),
      ("X-Debug", "1"),
    ])
    await control.pause(paused)

    _ = await call(control, "resolve_breakpoint", [
      "id": .string(paused.interception.id.uuidString),
      "action": "resume",
      "set_headers": [["content-type", "text/plain"], ["X-New", "yes"]],
      "remove_headers": ["x-debug"],
      "body": "qty=2",
      "url": "https://api.example.com/v1/orders?retry=1",
    ])

    let edited = try await edited(control)
    #expect(edited.headers.map(\.0) == ["content-type", "Authorization", "X-New"])
    #expect(edited.headers.first { $0.0 == "Authorization" }?.1 == "Bearer s3cret")
    #expect(edited.body == Data("qty=2".utf8))
    #expect(edited.url == "https://api.example.com/v1/orders?retry=1")
    #expect(edited.method == "POST")
  }

  @Test
  func `a replaced body drops a stale content encoding`() async throws {
    let control = FakeControl()
    let paused = PausedBreakpoint.response(headers: [("Content-Type", "application/json"), ("Content-Encoding", "gzip")])
    await control.pause(paused)

    let output = try await call(control, "resolve_breakpoint", [
      "id": .string(paused.interception.id.uuidString),
      "action": "resume",
      "status": 503,
      "status_message": "Service Unavailable",
      "body": #"{"error":"maintenance"}"#,
    ]).json()

    let edited = try await edited(control)
    #expect(edited.statusCode == 503)
    #expect(edited.statusMessage == "Service Unavailable")
    #expect(edited.headers.map(\.0) == ["Content-Type"])
    #expect(output["removed_content_encoding"] == true)
  }

  @Test(arguments: [
    ("취소", "text/html; charset=euc-kr", [0xC3, 0xEB, 0xBC, 0xD2] as [UInt8]),
    ("똠", "text/html; charset=utf-8", [0xEB, 0x98, 0xA0]),
  ])
  func `a replaced body is written in the charset its type declares`(
    body: String,
    contentType: String,
    bytes: [UInt8],
  ) async throws {
    let control = FakeControl()
    let paused = PausedBreakpoint.response(headers: [
      ("Content-Type", "text/html; charset=euc-kr"),
      ("Digest", "sha-256=old"),
      ("Content-MD5", "old"),
    ])
    await control.pause(paused)

    let output = try await call(control, "resolve_breakpoint", [
      "id": .string(paused.interception.id.uuidString),
      "action": "resume",
      "set_headers": [["Content-MD5", "new"]],
      "body": .string(body),
    ]).json()

    let edited = try await edited(control)
    #expect(edited.headers.elementsEqual([("Content-Type", contentType), ("Content-MD5", "new")], by: ==))
    #expect(edited.body == Data(bytes))
    #expect(output["removed_content_encoding"] == false)
  }

  @Test
  func `drop closes the paused connection`() async throws {
    let control = FakeControl()
    let paused = PausedBreakpoint.request()
    await control.pause(paused)

    let output = try await call(control, "resolve_breakpoint", [
      "id": .string(paused.interception.id.uuidString),
      "action": "drop",
    ]).json()

    guard case .drop = try #require(await control.decisions.first) else {
      Issue.record("Expected drop")
      return
    }
    #expect(output["resolved"] == "drop")
  }

  @Test(arguments: [
    (["action": "resume", "status": 500] as JSONValue, "status"),
    (["action": "launch"] as JSONValue, "action"),
    (["action": "drop", "body": "x"] as JSONValue, "drop"),
  ])
  func `resolve_breakpoint explains invalid decisions`(arguments: JSONValue, hint: String) async {
    let control = FakeControl()
    let paused = PausedBreakpoint.request()
    await control.pause(paused)
    guard case var .object(fields) = arguments else { return }
    fields["id"] = .string(paused.interception.id.uuidString)

    let result = await call(control, "resolve_breakpoint", .object(fields))

    #expect(result.isError)
    #expect(result.texts.first?.contains(hint) == true, "\(result.texts)")
    #expect(await control.decisions.isEmpty)
  }

  @Test
  func `a breakpoint that already moved on is reported`() async {
    let result = await call(FakeControl(), "resolve_breakpoint", ["id": .string(UUID().uuidString), "action": "drop"])

    #expect(result.isError)
    #expect(result.texts.first?.contains("list_paused") == true)
  }

  @Test
  func `resolving needs Control`() async {
    let control = FakeControl(enabled: false)
    let paused = PausedBreakpoint.request()
    await control.pause(paused)

    let result = await call(control, "resolve_breakpoint", [
      "id": .string(paused.interception.id.uuidString),
      "action": "resume",
    ])

    #expect(result.isError)
    #expect(await control.decisions.isEmpty)
  }

  @Test
  func `get_status counts paused breakpoints`() async throws {
    var status = LensStatus.fixture
    status.pausedBreakpoints = 2
    let toolbox = MCPToolbox(snapshots: FixedSnapshots(status: status, transactions: []))

    let output = try await toolbox.call("get_status", arguments: [:]).json()

    #expect(output["breakpoints"]?["paused"] == 2)
  }
}
