import Foundation
import LensMCPProtocol
import LensMCPServer
import ProxyEngine
import Testing

struct SessionToolsTests {
  private let client: ClientIdentity = .init(name: "claude-code", version: "2.1.0")
  private let liveID: UUID = .init()

  private func call(
    _ control: FakeControl,
    _ tool: String,
    _ arguments: JSONValue = [:],
    live: [TransactionSnapshot]? = nil,
  ) async -> ToolResult {
    let live = live ?? [.fixture(id: liveID, seq: 1, url: "https://api.example.com/live")]
    let toolbox = MCPToolbox(snapshots: FixedSnapshots(transactions: live), control: control)
    return await toolbox.call(tool, arguments: arguments, client: client)
  }

  private func savedSession(in control: FakeControl) async -> (SessionSummary, UUID) {
    let transactionID = UUID()
    let session = SessionSummary(
      id: UUID(),
      name: "Checkout bug",
      kind: .recording,
      startedAt: Date(timeIntervalSince1970: 1_800_000_000),
      completedAt: Date(timeIntervalSince1970: 1_800_000_120),
      transactionCount: 2,
      tags: ["checkout"],
      environment: "staging",
      ruleCount: 1,
    )
    await control.addSession(session, transactions: [
      .fixture(id: transactionID, seq: 1, method: "POST", url: "https://api.example.com/orders", status: 500),
      .fixture(seq: 2, url: "https://api.example.com/cart"),
    ])
    return (session, transactionID)
  }

  @Test(arguments: [
    "list_sessions",
    "export_curl",
    "get_websocket_messages",
    "start_proxy",
    "set_system_proxy",
    "create_rule",
  ])
  func `full tools are refused while the full tool set is off`(tool: String) async {
    let control = FakeControl()
    await control.setFullToolSet(false)
    let result = await call(control, tool, ["id": .string(liveID.uuidString)])

    #expect(result.isError)
    #expect(result.texts.first?.contains("Full tool set") == true, "\(result.texts)")
    #expect(await control.clients.isEmpty)
  }

  @Test
  func `reading a session needs the full tool set too`() async {
    let control = FakeControl()
    let (session, _) = await savedSession(in: control)
    await control.setFullToolSet(false)
    let result = await call(control, "list_transactions", ["session_id": .string(session.id.uuidString)])

    #expect(result.isError)
    #expect(result.texts.first?.contains("Full tool set") == true)
  }

  @Test
  func `list_sessions shows saved sessions and the recording in progress`() async throws {
    let control = FakeControl()
    let (session, _) = await savedSession(in: control)
    _ = await call(control, "start_recording", ["name": "Now", "tags": ["login"]])

    let output = try await call(control, "list_sessions").json()

    #expect(output["space"] == "Personal")
    #expect(output["recording"]?["name"] == "Now")
    #expect(output["recording"]?["completed_at"] == .null)
    let entry = try #require(output["sessions"]?.arrayValue?.first)
    #expect(entry["id"] == .string(session.id.uuidString))
    #expect(entry["kind"] == "recording")
    #expect(entry["transactions"] == 2)
    #expect(entry["tags"] == ["checkout"])
    #expect(entry["environment"] == "staging")
    #expect(entry["rules"] == 1)
  }

  @Test
  func `session_id reads a saved session instead of the live capture`() async throws {
    let control = FakeControl()
    let (session, transactionID) = await savedSession(in: control)
    let sessionArgument = JSONValue.string(session.id.uuidString)

    let listed = try await call(control, "list_transactions", ["session_id": sessionArgument, "filter": "status>=500"])
      .json()
    let detail = try await call(control, "get_transaction", [
      "session_id": sessionArgument,
      "id": .string(transactionID.uuidString),
    ]).json()
    let summary = try await call(control, "summarize_traffic", ["session_id": sessionArgument]).json()

    #expect(listed["transactions"]?.arrayValue?.map { $0["id"] } == [.string(transactionID.uuidString)])
    #expect(detail["request"]?["method"] == "POST")
    #expect(summary["totals"]?["count"] == 2)
  }

  @Test
  func `session_id is refused where it has no meaning and for unknown sessions`() async {
    let control = FakeControl()
    let status = await call(control, "get_status", ["session_id": .string(UUID().uuidString)])
    let unknown = await call(control, "list_transactions", ["session_id": .string(UUID().uuidString)])

    #expect(status.isError)
    #expect(status.texts.first?.contains("doesn't apply") == true)
    #expect(unknown.isError)
    #expect(unknown.texts.first?.contains("No session") == true)
  }

  @Test
  func `recordings start with metadata and stop into a saved session`() async throws {
    let control = FakeControl()
    let started = try await call(control, "start_recording", [
      "name": "Login flow",
      "tags": ["auth", "ios"],
      "environment": "staging",
      "device": "iPhone 17 simulator",
      "notes": "Repro for LENS-12",
    ]).json()
    let stopped = try await call(control, "stop_recording").json()

    #expect(await control.recordingMetadata == SessionMetadata(
      name: "Login flow",
      tags: ["auth", "ios"],
      environment: "staging",
      device: "iPhone 17 simulator",
      notes: "Repro for LENS-12",
    ))
    #expect(started["recording"]?["name"] == "Login flow")
    #expect(stopped["session"]?["completed_at"] != .null)
    #expect(await control.clients == [client, client])
  }

  @Test
  func `save_snapshot saves the transactions the query selects`() async throws {
    let control = FakeControl()
    let failing = UUID()
    let live: [TransactionSnapshot] = [
      .fixture(seq: 1, url: "https://api.example.com/ok"),
      .fixture(id: failing, seq: 2, url: "https://api.example.com/fail", status: 503),
    ]
    let output = try await call(control, "save_snapshot", ["name": "Errors", "filter": "status>=500"], live: live)
      .json()

    let saved = try #require(await control.savedSnapshots.first)
    #expect(saved.0.name == "Errors")
    #expect(saved.1 == [failing])
    #expect(output["session"]?["transactions"] == 1)
  }

  @Test
  func `save_snapshot with nothing selected is refused`() async {
    let control = FakeControl()
    let result = await call(control, "save_snapshot", ["filter": "status>=500"])

    #expect(result.isError)
    #expect(await control.savedSnapshots.isEmpty)
  }

  @Test
  func `the proxy starts, stops and pauses capture through the app`() async throws {
    let control = FakeControl()
    let started = try await call(control, "start_proxy").json()
    _ = await call(control, "set_capture_paused", ["paused": true])

    #expect(started["endpoint"] == "127.0.0.1:9090")
    #expect(started["note"]?.stringValue?.contains("system proxy is unchanged") == true)
    #expect(await control.proxyRunning)
    #expect(await control.capturePaused)

    let stopped = try await call(control, "stop_proxy").json()
    #expect(stopped["running"] == false)
    #expect(await !control.proxyRunning)
  }

  @Test
  func `the system proxy turns on and off, and says whether that changed it`() async throws {
    let control = FakeControl()

    let on = try await call(control, "set_system_proxy", ["enabled": true]).json()
    #expect(on["system_proxy"] == true)
    #expect(on["changed"] == true)
    #expect(on["note"]?.stringValue?.contains("turn it off again") == true)
    #expect(await control.systemProxyOn)

    let again = try await call(control, "set_system_proxy", ["enabled": true]).json()
    #expect(again == ["system_proxy": true, "changed": false])

    let off = try await call(control, "set_system_proxy", ["enabled": false]).json()
    #expect(off == ["system_proxy": false, "changed": true])
    #expect(await !control.systemProxyOn)
  }

  @Test
  func `set_system_proxy needs to be told which way`() async {
    let control = FakeControl()
    let result = await call(control, "set_system_proxy")

    #expect(result.isError)
    #expect(result.texts.first == "`enabled` is required: true or false.")
    #expect(await control.clients.isEmpty)
  }

  @Test(arguments: ["start_proxy", "stop_proxy", "set_system_proxy", "start_recording", "stop_recording"])
  func `proxy and recording tools refuse while Control is off`(tool: String) async {
    let control = FakeControl(enabled: false)
    let result = await call(control, tool, tool == "set_system_proxy" ? ["enabled": true] : [:])

    #expect(result.isError)
    #expect(result.texts.first?.contains("turned off") == true)
    #expect(await control.clients.isEmpty)
  }

  @Test
  func `inspect_host adds a host and reports the list`() async throws {
    let control = FakeControl()
    let added = try await call(control, "inspect_host", ["host": " API.Example.com "]).json()
    #expect(added["inspected_hosts"] == ["api.example.com"])
    #expect(await control.inspected == ["api.example.com"])
  }

  @Test
  func `inspect_host takes a name in its own script`() async throws {
    let control = FakeControl()
    let added = try await call(control, "inspect_host", ["host": "*.한글.KR"]).json()
    #expect(added["inspected_hosts"] == ["*.xn--bj0bj06e.kr"])
    #expect(await control.inspected == ["*.한글.kr"])
  }

  @Test(arguments: ["", "https://api.example.com", "api.example.com/v1", "api.example.com:443", "*", "-한글.kr"])
  func `inspect_host refuses what is not a host`(host: String) async {
    let control = FakeControl()
    let result = await call(control, "inspect_host", ["host": .string(host)])
    #expect(result.isError)
    #expect(await control.inspected.isEmpty)
  }

  @Test
  func `set_capture_paused needs paused`() async {
    let result = await call(FakeControl(), "set_capture_paused")
    #expect(result.isError)
    #expect(result.texts.first?.contains("`paused` is required") == true)
  }
}
