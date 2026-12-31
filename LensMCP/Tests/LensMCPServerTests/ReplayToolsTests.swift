import Foundation
import LensMCPProtocol
import LensMCPServer
import ProxyEngine
import Testing

struct ReplayToolsTests {
  private let client: ClientIdentity = .init(name: "claude-code", version: "2.1.0")
  private let sourceID: UUID = .init()

  private var source: TransactionSnapshot {
    .fixture(
      id: sourceID,
      seq: 1,
      method: "POST",
      url: "https://api.example.com/v1/orders?page=2",
      requestHeaders: [
        ("Authorization", "Bearer s3cret"),
        ("Content-Type", "application/json"),
        ("Content-Encoding", "gzip"),
        ("X-Trace", "a"),
        ("x-trace", "b"),
      ],
      requestBody: Data(#"{"qty":1}"#.utf8),
    )
  }

  private func call(
    _ control: FakeControl,
    _ arguments: JSONValue,
    snapshots: ChangingSnapshots? = nil,
  ) async -> ToolResult {
    let snapshots = snapshots ?? ChangingSnapshots([source])
    let toolbox = MCPToolbox(snapshots: snapshots, control: control, pollInterval: .milliseconds(10))
    return await toolbox.call("replay_transaction", arguments: arguments, client: client)
  }

  @Test
  func `replays the captured request with only the named edits and returns its capture`() async throws {
    let snapshots = ChangingSnapshots([source])
    let control = FakeControl()
    await control.setReplay(outcome: .init(approval: .always, completed: true)) { request in
      await snapshots.append(.fixture(id: request.transactionID, seq: 2, method: request.method, status: 201))
    }

    let result = await call(control, [
      "id": .string(sourceID.uuidString),
      "url": "https://staging.example.com/v1/orders",
      "set_headers": [["x-trace", "edited"]],
      "remove_headers": ["Content-Type"],
    ], snapshots: snapshots)
    let output = try result.json()

    let request = try #require(await control.replays.first)
    #expect(request.sourceTransactionID == sourceID)
    #expect(request.method == "POST")
    #expect(request.url.absoluteString == "https://staging.example.com/v1/orders")
    #expect(request.headers.first { $0.0 == "Authorization" }?.1 == "Bearer s3cret")
    #expect(!request.headers.contains { $0.0 == "Content-Type" })
    #expect(request.headers.filter { $0.0.lowercased() == "x-trace" }.map(\.1) == ["edited"])
    #expect(request.body == Data(#"{"qty":1}"#.utf8))
    #expect(request.appliesRules)
    #expect(request.timeout == .seconds(30))
    #expect(await control.clients == [client])

    #expect(output["transaction_id"] == .string(request.transactionID.uuidString))
    #expect(output["source_transaction_id"] == .string(sourceID.uuidString))
    #expect(output["approval"] == "always")
    #expect(output["completed"] == true)
    #expect(output["applied_space_rules"] == true)
    #expect(output["transaction"]?["status"] == 201)
    #expect(output["transaction"]?["id"] == .string(request.transactionID.uuidString))
  }

  @Test
  func `a new body drops the captured Content-Encoding`() async throws {
    let control = FakeControl()
    let output = try await call(control, ["id": .string(sourceID.uuidString), "body": #"{"qty":0}"#]).json()

    let request = try #require(await control.replays.first)
    #expect(request.body == Data(#"{"qty":0}"#.utf8))
    #expect(!request.headers.contains { $0.0 == "Content-Encoding" })
    #expect(output["removed_content_encoding"] == true)
  }

  @Test
  func `rules can be skipped and the wait shortened`() async throws {
    let control = FakeControl()
    await control.setReplay(outcome: .init(approval: .remembered, completed: false))
    let output = try await call(control, [
      "id": .string(sourceID.uuidString),
      "apply_space_rules": false,
      "timeout_seconds": 5,
    ]).json()

    let request = try #require(await control.replays.first)
    #expect(!request.appliesRules)
    #expect(request.timeout == .seconds(5))
    #expect(output["completed"] == false)
    #expect(output["approval"] == "remembered")
    #expect(output["transaction"] == .null)
  }

  @Test
  func `a denial reaches the agent as the tool error`() async {
    let control = FakeControl()
    await control.setFailure(ControlFailure("The user denied sending requests to api.example.com."))
    let result = await call(control, ["id": .string(sourceID.uuidString)])

    #expect(result.isError)
    #expect(result.texts.first?.contains("denied") == true)
  }

  @Test(arguments: [
    (JSONValue.object(["id": "not-a-uuid"]), "id"),
    (JSONValue.object(["id": .string(UUID().uuidString)]), "No captured transaction"),
    (JSONValue.object(["url": "ftp://example.com/file"]), "http or https"),
    (JSONValue.object(["method": " "]), "can't be empty"),
    (JSONValue.object(["timeout_seconds": 0]), "timeout_seconds"),
  ])
  func `bad calls are refused before anything is sent`(arguments: JSONValue, message: String) async {
    var arguments = arguments
    if case var .object(fields) = arguments, fields["id"] == nil {
      fields["id"] = .string(sourceID.uuidString)
      arguments = .object(fields)
    }
    let control = FakeControl()
    let result = await call(control, arguments)

    #expect(result.isError)
    #expect(result.texts.first?.contains(message) == true, "\(result.texts)")
    #expect(await control.replays.isEmpty)
  }

  @Test
  func `WebSocket connections are refused`() async {
    var webSocket = source
    webSocket.isWebSocket = true
    let control = FakeControl()
    let result = await call(control, ["id": .string(sourceID.uuidString)], snapshots: ChangingSnapshots([webSocket]))

    #expect(result.isError)
    #expect(await control.replays.isEmpty)
  }

  @Test
  func `nothing is sent while Control is off`() async {
    let control = FakeControl(enabled: false)
    let result = await call(control, ["id": .string(sourceID.uuidString)])

    #expect(result.isError)
    #expect(result.texts.first?.contains("turned off") == true)
    #expect(await control.replays.isEmpty)
  }
}
