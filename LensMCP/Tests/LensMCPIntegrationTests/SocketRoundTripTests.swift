import Foundation
import LensMCPBridge
import LensMCPProtocol
import LensMCPServer
import ProxyEngine
import Synchronization
import Testing

struct SocketRoundTripTests {
  private struct EmptyCapture: TrafficSnapshotProvider {
    func version() async -> Int {
      0
    }

    func snapshot() async -> TrafficSnapshot {
      TrafficSnapshot(
        status: LensStatus(
          appVersion: "9.9 (1)",
          isProxyRunning: true,
          proxyEndpoint: "127.0.0.1:9090",
          isCapturePaused: false,
          isRecording: false,
          captureLimitBytes: 1024,
        ),
        redaction: RedactionPolicy(isEnabled: true, extraHeaderNames: []),
        transactions: [],
      )
    }
  }

  private actor ArrivingCapture: TrafficSnapshotProvider {
    private var transactions: [TransactionSnapshot] = []

    func arrive() {
      let url = URL(string: "https://api.example.com/items")!
      transactions.append(TransactionSnapshot(
        id: UUID(),
        sequenceNumber: transactions.count + 1,
        startTime: Date(),
        method: "GET",
        url: url,
        host: "api.example.com",
        requestHeaders: [],
        requestBody: nil,
        requestSize: 0,
        statusCode: 200,
        completionTime: Date(),
        isHTTPS: true,
        connectionState: .completed,
      ))
    }

    func snapshot() async -> TrafficSnapshot {
      TrafficSnapshot(
        status: LensStatus(
          appVersion: "9.9 (1)",
          isProxyRunning: true,
          proxyEndpoint: "127.0.0.1:9090",
          isCapturePaused: false,
          isRecording: false,
          captureLimitBytes: 1024,
        ),
        redaction: RedactionPolicy(isEnabled: true, extraHeaderNames: []),
        transactions: transactions,
      )
    }

    func version() async -> Int {
      transactions.count
    }
  }

  private actor RecordingControl: LensControlProvider {
    private(set) var armedBy: [ClientIdentity?] = []
    private let allowsControl: Bool
    private let offersFullTools: Bool

    init(allowsControl: Bool = true, offersFullTools: Bool = false) {
      self.allowsControl = allowsControl
      self.offersFullTools = offersFullTools
    }

    func isControlEnabled() async -> Bool {
      allowsControl
    }

    func ruleInventory() async -> RuleInventory {
      RuleInventory(spaceName: "Personal", canEdit: true, breakpointsArmed: false)
    }

    func createRule(_: AnyRule, devices _: [RuleDevice]?, client _: ClientIdentity?) async throws(ControlFailure)
      -> AnyRule {
      throw ControlFailure("unused")
    }

    func createMapLocalRule(
      fromTransaction _: UUID,
      overrides _: MapLocalOverrides,
      client _: ClientIdentity?,
    ) async throws(ControlFailure) -> MapLocalRule {
      throw ControlFailure("unused")
    }

    func setRuleEnabled(id _: UUID, enabled _: Bool, client _: ClientIdentity?) async throws(ControlFailure) -> AnyRule {
      throw ControlFailure("unused")
    }

    func deleteRule(id _: UUID, client _: ClientIdentity?) async throws(ControlFailure) -> AnyRule {
      throw ControlFailure("unused")
    }

    func setBreakpointsArmed(_: Bool, client: ClientIdentity?) async throws(ControlFailure) {
      armedBy.append(client)
    }

    func pausedBreakpoints() async -> [PausedBreakpoint] {
      []
    }

    func resolveBreakpoint(_: BreakpointDecision, client _: ClientIdentity?) async throws(ControlFailure) {
      throw ControlFailure("unused")
    }

    func replay(_: ReplayRequest, client _: ClientIdentity?) async throws(ControlFailure) -> ReplayOutcome {
      throw ControlFailure("unused")
    }

    func isFullToolSetEnabled() async -> Bool {
      offersFullTools
    }

    func startProxy(client _: ClientIdentity?) async throws(ControlFailure) -> String {
      throw ControlFailure("unused")
    }

    func stopProxy(client _: ClientIdentity?) async throws(ControlFailure) {
      throw ControlFailure("unused")
    }

    func setSystemProxy(_: Bool, client _: ClientIdentity?) async throws(ControlFailure) -> Bool {
      throw ControlFailure("unused")
    }

    func setCapturePaused(_: Bool, client _: ClientIdentity?) async throws(ControlFailure) {
      throw ControlFailure("unused")
    }

    func inspectedHosts() async -> [String] {
      []
    }

    func inspectHost(_: String, client _: ClientIdentity?) async throws(ControlFailure) -> [String] {
      throw ControlFailure("unused")
    }

    func sessions() async -> SessionList {
      SessionList(spaceName: "Personal")
    }

    func sessionTransactions(id _: UUID) async throws(ControlFailure) -> [TransactionSnapshot] {
      throw ControlFailure("unused")
    }

    func startRecording(_: SessionMetadata, client _: ClientIdentity?) async throws(ControlFailure) -> SessionSummary {
      throw ControlFailure("unused")
    }

    func stopRecording(client _: ClientIdentity?) async throws(ControlFailure) -> SessionSummary {
      throw ControlFailure("unused")
    }

    func saveSnapshot(
      _: SessionMetadata,
      transactionIDs _: [UUID],
      client _: ClientIdentity?,
    ) async throws(ControlFailure) -> SessionSummary {
      throw ControlFailure("unused")
    }

    func setRuleDevices(_: [RuleDevice]?, for _: RuleTreeRef, client _: ClientIdentity?)
      async throws(ControlFailure) {
      throw ControlFailure("unused")
    }

    func createFolder(name _: String, parentID _: UUID?, devices _: [RuleDevice]?, client _: ClientIdentity?)
      async throws(ControlFailure)
      -> RuleFolderInfo {
      throw ControlFailure("unused")
    }

    func updateFolder(id _: UUID, name _: String?, enabled _: Bool?, client _: ClientIdentity?)
      async throws(ControlFailure) -> RuleFolderInfo {
      throw ControlFailure("unused")
    }

    func moveItem(_: RuleTreeRef, toFolder _: UUID?, index _: Int?, client _: ClientIdentity?)
      async throws(ControlFailure) {
      throw ControlFailure("unused")
    }

    func deleteFolder(id _: UUID, client _: ClientIdentity?) async throws(ControlFailure) -> DeletedFolder {
      throw ControlFailure("unused")
    }

    func exportRules(folderID _: UUID?) async throws(ControlFailure) -> LensRulesFile {
      throw ControlFailure("unused")
    }

    func importRules(_: LensRulesFile, name _: String, client _: ClientIdentity?) async throws(ControlFailure)
      -> ImportedRules {
      throw ControlFailure("unused")
    }

    func requestLibrary() async -> RequestLibrary {
      RequestLibrary(spaceName: "Personal", canEdit: true)
    }

    func saveCollection(id _: UUID?, name _: String, parentID _: UUID?, client _: ClientIdentity?)
      async throws(ControlFailure) -> RequestCollection {
      throw ControlFailure("unused")
    }

    func setCollectionHeaders(id _: UUID, headers _: [OrderedHeader], client _: ClientIdentity?)
      async throws(ControlFailure) -> RequestCollection {
      throw ControlFailure("unused")
    }

    func setCollectionAuth(id _: UUID, auth _: RequestAuth?, client _: ClientIdentity?)
      async throws(ControlFailure) -> RequestCollection {
      throw ControlFailure("unused")
    }

    func setCollectionRefresh(id _: UUID, requestID _: UUID?, client _: ClientIdentity?)
      async throws(ControlFailure) -> RequestCollection {
      throw ControlFailure("unused")
    }

    func setCollectionLogin(id _: UUID, requestID _: UUID?, client _: ClientIdentity?)
      async throws(ControlFailure) -> RequestCollection {
      throw ControlFailure("unused")
    }

    func moveCollectionItem(_: CollectionItemRef, toCollection _: UUID?, index _: Int?, client _: ClientIdentity?)
      async throws(ControlFailure) {
      throw ControlFailure("unused")
    }

    func deleteCollection(id _: UUID, client _: ClientIdentity?) async throws(ControlFailure) -> DeletedCollection {
      throw ControlFailure("unused")
    }

    func saveEnvironment(id _: UUID?, name _: String, client _: ClientIdentity?) async throws(ControlFailure)
      -> RequestEnvironment {
      throw ControlFailure("unused")
    }

    func deleteEnvironment(id _: UUID, client _: ClientIdentity?) async throws(ControlFailure) -> DeletedEnvironment {
      throw ControlFailure("unused")
    }

    func saveRequest(_: SavedRequestRecord, client _: ClientIdentity?) async throws(ControlFailure)
      -> SavedRequestRecord {
      throw ControlFailure("unused")
    }

    func deleteRequest(id _: UUID, client _: ClientIdentity?) async throws(ControlFailure) -> SavedRequestRecord {
      throw ControlFailure("unused")
    }
  }

  private let path = NSTemporaryDirectory() + "lm-\(UUID().uuidString.prefix(8)).sock"
  private let client: ClientIdentity = .init(name: "claude-code", version: "2.1.0")

  private func makeServer(
    wireVersion: Int = MCPWire.version,
    acceptsAgents: Bool = true,
    appSignature: PeerSignature? = nil,
  ) -> MCPSocketServer {
    MCPSocketServer(
      path: path,
      appVersion: "9.9 (1)",
      toolbox: MCPToolbox(snapshots: EmptyCapture()),
      wireVersion: wireVersion,
      acceptsAgents: acceptsAgents,
      appSignature: appSignature,
    )
  }

  private func makeConnection(timeout: Duration = .seconds(30)) -> LensAppConnection {
    LensAppConnection(socketPath: path, bridgeVersion: "9.9 (1)", client: client, timeout: timeout)
  }

  @Test
  func `a tool call reaches the app's toolbox and comes back`() async throws {
    let server = makeServer()
    try server.start()
    defer { server.stop() }

    let result = await makeConnection().call("get_status", arguments: [:])

    #expect(!result.isError)
    #expect(try JSONValue.decode(result.texts[0])["lens_version"] == "9.9 (1)")
  }

  @Test
  func `a call only the app answers opens Lens and goes through once it connects`() async throws {
    let appOpen = Mutex(false)
    let server = MCPSocketServer(
      path: path,
      appVersion: "9.9 (1)",
      toolbox: MCPToolbox(snapshots: EmptyCapture(), app: AppForwarding { tool, _, _ in
        appOpen.withLock { $0 } ? ToolResult(texts: ["the app ran \(tool)"]) : nil
      }),
    )
    try server.start()
    defer { server.stop() }
    let opened = Mutex(0)
    let connection = LensAppConnection(
      socketPath: path,
      bridgeVersion: "9.9 (1)",
      client: client,
      openApp: {
        opened.withLock { $0 += 1 }
        appOpen.withLock { $0 = true }
        return true
      },
      launchWait: .seconds(5),
    )

    #expect(try await JSONValue.decode(connection.call("get_status", arguments: [:]).texts[0])["lens_version"] != nil)
    #expect(opened.withLock { $0 } == 0)

    let result = await connection.call("list_rules", arguments: [:])
    #expect(result.texts == ["the app ran list_rules"])
    #expect(opened.withLock { $0 } == 1)
  }

  @Test
  func `when Lens can't be opened, app calls fail at once`() async throws {
    let server = MCPSocketServer(
      path: path,
      appVersion: "9.9 (1)",
      toolbox: MCPToolbox(snapshots: EmptyCapture(), app: AppForwarding { _, _, _ in nil }),
    )
    try server.start()
    defer { server.stop() }
    let connection = LensAppConnection(
      socketPath: path,
      bridgeVersion: "9.9 (1)",
      client: client,
      openApp: { false },
      launchWait: .seconds(5),
    )

    let started = ContinuousClock.now
    let first = await connection.call("list_rules", arguments: [:])
    let second = await connection.call("list_rules", arguments: [:])
    #expect(first.isError && second.isError)
    #expect(ContinuousClock.now - started < .seconds(2))
  }

  @Test
  func `a saved session's read needs the app too`() {
    #expect(LensToolCatalog.needsApp("list_transactions", arguments: ["session_id": "8E6C"]))
    #expect(!LensToolCatalog.needsApp("list_transactions", arguments: [:]))
    #expect(LensToolCatalog.needsApp("create_rule", arguments: [:]))
  }

  @Test
  func `needing the app crosses the wire but not into MCP`() throws {
    let frame = MCPWire.Message.result(id: 7, result: .appRequired("list_rules")).frame
    guard case let .result(_, result) = try #require(MCPWire.Message(frame: frame)) else {
      Issue.record("Expected a result")
      return
    }
    #expect(result.requiresApp)
    #expect(result.jsonValue["requiresApp"] == nil)
  }

  @Test
  func `without a running app the call explains how to turn Lens on`() async {
    let result = await makeConnection().call("get_status", arguments: [:])

    #expect(result.isError)
    #expect(result.texts[0].contains("Settings"))
  }

  @Test
  func `a call starts Lens when it isn't running and goes through`() async {
    let server = makeServer()
    defer { server.stop() }
    nonisolated(unsafe) let started = server
    let launches = Counter()
    let connection = LensAppConnection(
      socketPath: path,
      bridgeVersion: "9.9 (1)",
      client: client,
      launchApp: {
        await launches.increment()
        try? started.start()
        return true
      },
    )

    await connection.connect()
    #expect(await launches.value == 0)

    let result = await connection.call("get_status", arguments: [:])
    #expect(!result.isError)
    #expect(await launches.value == 1)
  }

  @Test
  func `calls made while Lens is opening wait for it instead of failing`() async {
    let server = makeServer()
    defer { server.stop() }
    nonisolated(unsafe) let started = server
    let launches = Counter()
    let connection = LensAppConnection(
      socketPath: path,
      bridgeVersion: "9.9 (1)",
      client: client,
      launchApp: {
        await launches.increment()
        try? await Task.sleep(for: .milliseconds(300))
        try? started.start()
        return true
      },
    )

    async let first = connection.call("get_status", arguments: [:])
    async let second = connection.call("get_status", arguments: [:])
    let results = await [first, second]

    #expect(results.allSatisfy { !$0.isError })
    #expect(await launches.value == 1)
  }

  @Test
  func `a Lens that can't be opened is tried once, then the call explains what to do`() async {
    let launches = Counter()
    let connection = LensAppConnection(
      socketPath: path,
      bridgeVersion: "9.9 (1)",
      client: client,
      launchApp: {
        await launches.increment()
        return false
      },
    )

    let first = await connection.call("get_status", arguments: [:])
    let second = await connection.call("get_status", arguments: [:])

    #expect(first.isError && first.texts[0].contains("Settings"))
    #expect(second.isError)
    #expect(await launches.value == 1)
  }

  private actor Counter {
    private(set) var value = 0

    func increment() {
      value += 1
    }
  }

  @Test
  func `a wire mismatch asks the user to reconnect`() async {
    let server = makeServer(wireVersion: MCPWire.version + 1)
    try? server.start()
    defer { server.stop() }

    let result = await makeConnection().call("get_status", arguments: [:])

    #expect(result.isError)
    #expect(result.texts[0].lowercased().contains("reconnect"))
  }

  @Test
  func `concurrent calls on one connection each get their own answer`() async throws {
    let server = makeServer()
    try server.start()
    defer { server.stop() }
    let connection = makeConnection()

    async let status = connection.call("get_status", arguments: [:])
    async let list = connection.call("list_transactions", arguments: [:])
    let (statusResult, listResult) = await (status, list)

    #expect(try JSONValue.decode(statusResult.texts[0])["lens_version"] != nil)
    #expect(try JSONValue.decode(listResult.texts[0])["transactions"] == [])
  }

  @Test
  func `a waiting call wakes on new traffic without blocking other calls`() async throws {
    let capture = ArrivingCapture()
    let server = MCPSocketServer(
      path: path,
      appVersion: "9.9 (1)",
      toolbox: MCPToolbox(snapshots: capture, pollInterval: .milliseconds(10)),
    )
    try server.start()
    defer { server.stop() }
    let connection = makeConnection()

    async let waited = connection.call("wait_for_transactions", arguments: ["timeout_seconds": 10])
    let status = await connection.call("get_status", arguments: [:])
    #expect(!status.isError)
    await capture.arrive()
    let result = await waited

    #expect(try JSONValue.decode(result.texts[0])["transactions"]?.arrayValue?.count == 1)
  }

  @Test
  func `the bridge waits as long as the tool was asked to`() async throws {
    let server = MCPSocketServer(
      path: path,
      appVersion: "9.9 (1)",
      toolbox: MCPToolbox(snapshots: ArrivingCapture(), pollInterval: .milliseconds(10)),
    )
    try server.start()
    defer { server.stop() }

    let result = await makeConnection(timeout: .milliseconds(500))
      .call("wait_for_transactions", arguments: ["timeout_seconds": 1])

    #expect(!result.isError, "\(result.texts)")
    #expect(try JSONValue.decode(result.texts[0])["timed_out"] == true)
  }

  @Test
  func `the bridge learns whether Control is on and hears when it changes`() async throws {
    let server = makeServer()
    try server.start()
    defer { server.stop() }
    let connection = makeConnection()
    var changes = await connection.accessChanges().makeAsyncIterator()

    await connection.connect()
    #expect(await changes.next() == .coreReadOnly)

    let everything = ToolAccess(control: true, fullTools: true)
    await server.setAccess(everything)
    #expect(await changes.next() == everything)
    #expect(await connection.access == everything)
  }

  @Test
  func `a change is attributed to the client that asked for it`() async throws {
    let control = RecordingControl()
    let server = MCPSocketServer(
      path: path,
      appVersion: "9.9 (1)",
      toolbox: MCPToolbox(snapshots: EmptyCapture(), control: control),
    )
    try server.start()
    defer { server.stop() }

    let result = await makeConnection().call("set_breakpoints_armed", arguments: ["armed": true])

    #expect(!result.isError, "\(result.texts)")
    #expect(await control.armedBy == [client])
  }

  @Test
  func `a client that calls itself Lens Chat is refused while it may only read`() async throws {
    let control = RecordingControl(allowsControl: false, offersFullTools: true)
    let server = MCPSocketServer(
      path: path,
      appVersion: "9.9 (1)",
      toolbox: MCPToolbox(snapshots: EmptyCapture(), control: control),
    )
    try server.start()
    defer { server.stop() }
    let connection = LensAppConnection(
      socketPath: path,
      bridgeVersion: "9.9 (1)",
      client: ClientIdentity(name: "Lens Chat", version: "1"),
    )

    let calls: [(tool: String, arguments: JSONValue)] = [
      ("set_capture_paused", ["paused": true]),
      ("set_breakpoints_armed", ["armed": true]),
      ("create_map_local_from_transaction", ["id": .string(UUID().uuidString), "match_limit": 1]),
    ]
    for call in calls {
      let result = await connection.call(call.tool, arguments: call.arguments)
      #expect(result.isError)
      #expect(result.texts.first?.contains("Read and change") == true)
    }
    #expect(await control.armedBy.isEmpty)
  }

  @Test
  func `the lens command reaches Lens as lens-cli and prints text`() async throws {
    let control = RecordingControl()
    let server = MCPSocketServer(
      path: path,
      appVersion: "9.9 (1)",
      toolbox: MCPToolbox(snapshots: EmptyCapture(), control: control),
    )
    try server.start()
    defer { server.stop() }
    let environment = CLIEnvironment.live(version: "9.9 (1)", socketPath: path)

    let status = await LensCLI.run(["status"], environment: environment)
    let armed = await LensCLI.run(["tool", "set_breakpoints_armed", #"{"armed": true}"#], environment: environment)

    #expect(status.exitCode == 0, "\(status.stderr)")
    #expect(status.stdout.hasPrefix("Lens 9.9 (1)\nProxy: running at 127.0.0.1:9090\n"))
    #expect(armed.exitCode == 0, "\(armed.stderr)")
    #expect(await control.armedBy == [.lensCLI(version: "9.9 (1)")])
  }

  @Test
  func `the server lists connected clients and the socket is owner-only`() async throws {
    let server = makeServer()
    try server.start()
    defer { server.stop() }
    let connection = makeConnection()

    await connection.connect()

    #expect(await server.connectedClients().map(\.client) == [client])
    let permissions = try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int
    #expect(permissions == 0o600)
  }

  @Test
  func `with MCP off the bridge and the lens command are turned away until it's on`() async throws {
    let server = makeServer(acceptsAgents: false)
    try server.start()
    defer { server.stop() }

    for role in [MCPWire.Role.mcp, .cli] {
      let connection = LensAppConnection(socketPath: path, role: role, bridgeVersion: "9.9 (1)", client: client)
      let refused = await connection.call("get_status", arguments: [:])
      #expect(refused.isError)
      #expect(refused.texts.first?.contains("Settings > MCP") == true)
    }

    await server.setAcceptsAgents(true)
    let connection = makeConnection()
    let result = await connection.call("get_status", arguments: [:])
    #expect(!result.isError)
  }

  @Test
  func `turning MCP off closes connected agents`() async throws {
    let server = makeServer()
    try server.start()
    defer { server.stop() }
    let connection = makeConnection()
    #expect(await !connection.call("get_status", arguments: [:]).isError)
    #expect(await server.connectedClients().count == 1)

    await server.setAcceptsAgents(false)
    #expect(await server.connectedClients().isEmpty)
    let first = await connection.call("get_status", arguments: [:])
    #expect(first.isError)
    let retry = await connection.call("get_status", arguments: [:])
    #expect(retry.texts.first?.contains("Settings > MCP") == true)
  }

  @Test
  func `only a process signed as Lens can connect as the app`() async throws {
    let server = makeServer(appSignature: .lens(bundleID: "com.whitehyun.Lens", teamID: "2ZQR76M3UH"))
    try server.start()
    defer { server.stop() }

    let impostor = LensAppConnection(socketPath: path, role: .app, bridgeVersion: "9.9 (1)", client: nil)
    let result = await impostor.call("get_status", arguments: [:])
    #expect(result.isError)
    #expect(result.texts.first?.contains("Only Lens") == true)
    #expect(await server.connectedClients().isEmpty)
  }

  @Test
  func `a signed app connection gets every tool and isn't listed`() async throws {
    let server = makeServer(acceptsAgents: false, appSignature: PeerSignature(requirement: "always"))
    try server.start()
    defer { server.stop() }

    let app = LensAppConnection(socketPath: path, role: .app, bridgeVersion: "9.9 (1)", client: nil)
    #expect(await !app.call("get_status", arguments: [:]).isError)
    #expect(await app.access == ToolAccess(control: true, fullTools: true))
    #expect(await server.connectedClients().isEmpty)
  }
}
