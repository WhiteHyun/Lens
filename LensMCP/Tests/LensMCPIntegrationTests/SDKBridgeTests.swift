import Foundation
import LensMCPProtocol
import LensMCPServer
import MCP
import Synchronization
import System
import Testing
@testable import LensMCPBridge

@Suite(.timeLimit(.minutes(1)))
struct SDKBridgeTests {
  private struct Capture: TrafficSnapshotProvider {
    func version() async -> Int {
      0
    }

    func snapshot() async -> TrafficSnapshot {
      TrafficSnapshot(
        status: LensStatus(
          appVersion: "test",
          isProxyRunning: true,
          proxyEndpoint: nil,
          isCapturePaused: false,
          isRecording: false,
          captureLimitBytes: 1024,
        ),
        redaction: RedactionPolicy(isEnabled: true, extraHeaderNames: []),
        transactions: [],
      )
    }
  }

  private func withBridge(
    _ body: (InMemoryTransport, MCPSocketServer, LensAppConnection) async throws -> Void
  ) async throws {
    let path = NSTemporaryDirectory() + "sdk-\(UUID().uuidString.prefix(8)).sock"
    let core = MCPSocketServer(
      path: path,
      appVersion: "test",
      toolbox: MCPToolbox(snapshots: Capture(), app: AppForwarding { name, arguments, client in
        ToolResult(texts: [name, client?.name ?? "anonymous", arguments.encoded()])
      }),
    )
    try core.start()
    defer { core.stop() }
    let app = LensAppConnection(socketPath: path, bridgeVersion: "test", client: nil)
    let pair = InMemoryTransport.makePair()
    let (server, updates) = try await BridgeRunner.start(transport: pair.server, app: app, version: "test")
    defer { updates.cancel() }
    do {
      try await body(pair.client, core, app)
    } catch {
      await server.stop()
      await app.close()
      throw error
    }
    await server.stop()
    await app.close()
  }

  @Test
  func `all Lens schemas annotations and client hints survive the SDK`() throws {
    for item in LensToolCatalog.listed(ToolAccess(control: true, fullTools: true)) {
      let tool = try item.sdkTool()
      let roundTrip = try JSONValue.decode(JSONEncoder().encode(tool))
      #expect(roundTrip == item.jsonValue, "\(item.name)")
    }
  }

  @Test(arguments: [Client.ProtocolMode.handshake, .stateless(version: Version.v2026_07_28)])
  func `both protocol eras call the real toolbox and keep errors as tool results`(_ mode: Client.ProtocolMode) async throws {
    try await withBridge { transport, core, _ in
      let client = Client(name: "integration", version: "1", configuration: .init(isStrict: false, protocolMode: mode))
      let info = try await client.connect(transport: transport)
      #expect(info.protocolVersion == (mode == .handshake ? "2025-11-25" : "2026-07-28"))
      #expect(info.serverInfo?.title == "Lens")
      #expect(info.instructions == LensToolCatalog.instructions)
      #expect(await core.connectedClients().first?.client?.name == "integration")
      let listed = try await client.listTools().tools
      #expect(listed.map(\.name) == LensToolCatalog.listed(.coreReadOnly).map(\.name))
      async let status = client.callTool(name: "get_status")
      async let invalid = client.callTool(name: "get_transaction", arguments: ["id": "bad"])
      let response = try await status
      let json = try JSONValue.decode(#require(response.content.first?.textValue))
      #expect(json["lens_version"] == "test")
      #expect(!response.isError)
      let failed = try await invalid
      #expect(failed.isError)
      #expect(failed.content.first?.textValue?.contains("id") == true)
      await client.disconnect()
    }
  }

  @Test
  func `one setting change notifies once then hidden tools cannot be invoked`() async throws {
    try await withBridge { transport, core, _ in
      let client = Client(name: "test", version: "1", configuration: .handshake)
      let changes = Mutex(0)
      await client.addNotificationHandler(for: ToolListChangedNotification.self) { _ in
        changes.withLock { $0 += 1 }
      }
      try await client.connect(transport: transport)
      for (index, access) in [
        ToolAccess(control: true, fullTools: false),
        ToolAccess(control: true, fullTools: true),
        ToolAccess(control: false, fullTools: true),
        .coreReadOnly,
      ].enumerated() {
        await core.setAccess(access)
        await core.setAccess(access)
        let deadline = ContinuousClock.now + .seconds(3)
        while changes.withLock({ $0 }) < index + 1, ContinuousClock.now < deadline {
          try await Task.sleep(for: .milliseconds(10))
        }
        #expect(changes.withLock { $0 } == index + 1)
        let tools = try await client.listTools().tools
        #expect(tools.map(\.name) == LensToolCatalog.listed(access).map(\.name))
      }
      await #expect(throws: MCPError.self) {
        try await client.callTool(name: "set_breakpoints_armed", arguments: ["armed": true])
      }
      await client.disconnect()
    }
  }

  @Test
  func `stateless calls without discovery keep each caller and all text blocks`() async throws {
    try await withBridge { transport, core, _ in
      await core.setAccess(ToolAccess(control: true, fullTools: false))
      try await transport.connect()
      var replies = await transport.receive().makeAsyncIterator()
      for (number, caller) in ["first", nil, "second"].enumerated() {
        var meta: [String: JSONValue] = [
          "io.modelcontextprotocol/protocolVersion": "2026-07-28",
          "io.modelcontextprotocol/clientCapabilities": [:],
        ]
        if let caller {
          meta["io.modelcontextprotocol/clientInfo"] = ["name": .string(caller), "version": "1"]
        }
        let args: JSONValue = ["armed": true, "sample": [1, 1.5, .null, "data:text/plain;base64,YQ=="]]
        let request: JSONValue = [
          "jsonrpc": "2.0",
          "id": .integer(number),
          "method": "tools/call",
          "params": ["name": "set_breakpoints_armed", "arguments": args, "_meta": .object(meta)],
        ]
        try await transport.send(Data(request.encoded().utf8))
        let reply = try JSONValue.decode(#require(try await replies.next()))
        #expect(reply["result"]?["resultType"] == "complete")
        let blocks = reply["result"]?["content"]?.arrayValue?.compactMap { $0["text"]?.stringValue }
        #expect(blocks == ["set_breakpoints_armed", caller ?? "anonymous", args.encoded()])
      }
      await transport.disconnect()
    }
  }

  @Test(arguments: ["2025-03-26", "2025-06-18", "2025-11-25", "2099-01-01"])
  func `legacy handshake negotiates and notifications never receive a reply`(_ version: String) async throws {
    try await withBridge { transport, _, _ in
      try await transport.connect()
      var replies = await transport.receive().makeAsyncIterator()
      let introduction: JSONValue = [
        "jsonrpc": "2.0",
        "id": "init",
        "method": "initialize",
        "params": [
          "protocolVersion": .string(version),
          "capabilities": [:],
          "clientInfo": ["name": "legacy", "version": "1"],
        ],
      ]
      try await transport.send(Data(introduction.encoded().utf8))
      let hello = try JSONValue.decode(#require(try await replies.next()))
      #expect(hello["id"] == "init")
      #expect(hello["result"]?["protocolVersion"]?.stringValue == (version == "2099-01-01" ? "2025-11-25" : version))
      #expect(hello["result"]?["capabilities"] == ["tools": ["listChanged": true]])
      try await transport.send(Data(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#.utf8))
      try await transport.send(Data(#"{"jsonrpc":"2.0","id":1,"method":"ping"}"#.utf8))
      let pong = try JSONValue.decode(#require(try await replies.next()))
      #expect(pong == ["jsonrpc": "2.0", "id": 1, "result": [:]])
      await transport.disconnect()
    }
  }

  @Test
  func `invalid input and unknown methods or tools return protocol errors`() async throws {
    try await withBridge { transport, _, _ in
      try await transport.connect()
      var replies = await transport.receive().makeAsyncIterator()
      for (message, code) in [
        ("{broken", -32700),
        (#"{"jsonrpc":"2.0","id":1,"method":"unknown"}"#, -32601),
        (#"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"nope"}}"#, -32602),
      ] {
        try await transport.send(Data(message.utf8))
        let response = try JSONValue.decode(#require(try await replies.next()))
        #expect(response["error"]?["code"]?.intValue == code)
        if code == -32700 {
          #expect(response["id"] == .null)
        }
      }
      await transport.disconnect()
    }
  }

  @Test
  func `a disabled core still lists read tools and explains the refusal`() async throws {
    try await withBridge { transport, core, _ in
      await core.setAcceptsAgents(false)
      let client = Client(name: "test", version: "1")
      try await client.connect(transport: transport)
      #expect(try await client.listTools().tools.map(\.name) == LensToolCatalog.listed(.coreReadOnly).map(\.name))
      let denied = try await client.callTool(name: "get_status")
      #expect(denied.isError)
      #expect(denied.content.first?.textValue?.contains("off") == true)
      await core.setAcceptsAgents(true)
      let retry = try await client.callTool(name: "get_status")
      #expect(!retry.isError)
      await client.disconnect()
    }
  }

  @Test
  func `inline rules larger than the SDK default fit the Lens transport`() async throws {
    let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    var request = Data(
      #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"import_rules","arguments":{"name":"test","file":""#
        .utf8
    )
    request.append(Data(repeating: 97, count: 16 << 20))
    request.append(Data("\"}}}\n".utf8))
    try request.write(to: url)
    let input = try FileHandle(forReadingFrom: url)
    defer { try? input.close() }
    let output = Pipe()
    let transport = DrainingStdioTransport(
      input: FileDescriptor(rawValue: input.fileDescriptor),
      output: FileDescriptor(rawValue: output.fileHandleForWriting.fileDescriptor),
    )
    try await transport.connect()
    var messages = await transport.receive().makeAsyncIterator()
    let received = try await messages.next()
    await transport.disconnect()
    #expect(received?.count == request.count - 1)
  }

  @Test
  func `closing stdin still delivers every queued reply`() async throws {
    let input = Pipe()
    let output = Pipe()
    let stdio = DrainingStdioTransport(
      input: FileDescriptor(rawValue: input.fileHandleForReading.fileDescriptor),
      output: FileDescriptor(rawValue: output.fileHandleForWriting.fileDescriptor),
    )
    let app = LensAppConnection(socketPath: "/tmp/unused-\(UUID()).sock", bridgeVersion: "test", client: nil)
    let (server, updates) = try await BridgeRunner.start(transport: stdio, app: app, version: "test")
    defer { updates.cancel() }
    let requests = (1 ... 15).map { #"{"jsonrpc":"2.0","id":\#($0),"method":"ping"}"# }
    try input.fileHandleForWriting.write(contentsOf: Data((requests.joined(separator: "\n") + "\n").utf8))
    try input.fileHandleForWriting.close()
    try await server.waitUntilFinished()
    await server.stop()
    try output.fileHandleForWriting.close()
    let replies = try output.fileHandleForReading.readToEnd() ?? Data()
    let ids = try replies.split(separator: 10).compactMap { try JSONValue.decode(Data($0))["id"]?.intValue }
    #expect(ids.sorted() == Array(1 ... 15))
  }
}
