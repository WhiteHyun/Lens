import CloudKit
import Foundation
import LensDatabase
import LensFoundation
import LensMCPProtocol
import LensMCPServer
import LensPersistence
import LensSync
import ProxyEngine
import SpaceAccessClient
import SQLiteData
import SyncClient
import Synchronization
import Testing
import WorkspaceStoreClient
@testable import LensCoreKit

@MainActor
struct StoreChannelTests {
  private let path = NSTemporaryDirectory() + "store-\(UUID().uuidString.prefix(8)).sock"

  private func makeApp() throws -> (app: PersistenceManager, core: PersistenceManager, host: CoreHost) {
    let database = try LensDatabase.makeTemporary()
    let core = PersistenceManager(database: database)
    core.ensureDefaultSpace()
    let host = CoreHost(
      socketPath: path,
      databasePath: nil,
      appVersion: "test",
      appSignature: PeerSignature(requirement: "always"),
      store: StoreService { database },
    )
    try host.start()
    let channel = try StoreChannel.connect(socketPath: path, appVersion: "test")
    let app = PersistenceManager(database: database)
    app.remote = { channel.send($0) }
    return (app, core, host)
  }

  @Test
  func `a write the app makes is run by the core and gives back what it committed`() throws {
    let (app, core, host) = try makeApp()
    defer { host.stop() }
    let rule = BreakpointRule(name: "Pause orders", matchPattern: "*/orders")

    let committed = try app.replaceBreakpointRules([rule], forSpace: Space.defaultID)

    #expect(committed.map(\.id) == [rule.id])
    #expect(core.loadBreakpointRules(forSpace: Space.defaultID).map(\.name) == ["Pause orders"])

    app.saveMutedHosts(["cdn.example.com"], forSpace: Space.defaultID)
    #expect(core.loadMutedHosts(forSpace: Space.defaultID) == ["cdn.example.com"])
    let space = Space(name: "Staging", sortOrder: 1)
    let created = try app.createPersonalSpace(space, themeData: Data("{}".utf8))
    #expect(created.name == "Staging")
    #expect(core.loadSpaces().contains { $0.id == space.id })
  }

  @Test
  func `a recording's writes and a snapshot reach the core's database with their bodies`() throws {
    let (app, core, host) = try makeApp()
    defer { host.stop() }
    let store = app.captureStore
    let runID = UUID()
    let body = Data([0x00, 0x0A, 0x7B, 0xFF])
    let transaction = try HttpTransaction(
      id: UUID(),
      sequenceNumber: 1,
      method: "POST",
      url: #require(URL(string: "https://api.example.com/upload")),
      host: "api.example.com",
      requestHeaders: [("Content-Type", "application/octet-stream")],
      requestBody: body,
      requestSize: 4,
      isHTTPS: true,
    )

    try store.saveRun(CaptureRunRecord(id: runID, name: "Recorded", completedAt: nil, sessionType: .recorded))
    try store.saveTransaction(HttpTransactionRecord(from: transaction, captureRunId: runID))
    try store.saveBody(
      transactionId: transaction.id,
      captureRunId: runID,
      phase: .request,
      payloadData: body,
      limit: nil,
    )
    try store.markRunCompleted(id: runID, completedAt: Date(), clientSummary: nil)

    let saved = core.captureStore
    #expect(try saved.loadTransactions(runId: runID).map(\.id) == [transaction.id])
    #expect(try saved.loadBody(transactionId: transaction.id, phase: .request)?.payloadData == body)

    let snapshotID = UUID()
    try store.saveSnapshot(
      run: CaptureRunRecord(id: snapshotID, name: "Snapshot", completedAt: Date(), sessionType: .snapshot),
      transactions: [transaction],
    )
    let copied = try saved.loadTransactions(runId: snapshotID)
    #expect(copied.count == 1)
    #expect(try #require(copied.first.flatMap { try saved.loadBody(transactionId: $0.id, phase: .request) }).payloadData == body)
  }

  @Test
  func `a capture too large for one frame crosses in pages and is saved as one run`() throws {
    let (app, core, host) = try makeApp()
    defer { host.stop() }
    let crossed = Mutex([String]())
    let forward = try #require(app.remote)
    app.remote = { command in
      switch command {
      case let .captureStageSnapshot(_, transactions):
        crossed.withLock { $0.append("stage \(transactions.count)") }
      case let .captureSaveSnapshot(_, transactions, _, staged):
        crossed.withLock { $0.append("save \(transactions.count) after \(staged)") }
      default:
        break
      }
      return forward(command)
    }
    let count = StoreCommand.snapshotPageCount + 1
    let url = try #require(URL(string: "https://api.example.com/orders"))
    let transactions = (1 ... count).map { number in
      HttpTransaction(
        id: UUID(),
        sequenceNumber: number,
        method: "POST",
        url: url,
        host: "api.example.com",
        requestHeaders: [],
        requestBody: Data([UInt8(number % 256)]),
        requestSize: 1,
        isHTTPS: true,
      )
    }
    let runID = UUID()

    try app.captureStore.saveSnapshot(
      run: CaptureRunRecord(id: runID, name: "Large", completedAt: Date(), sessionType: .snapshot),
      transactions: transactions,
    )

    #expect(crossed.withLock { $0 } == [
      "stage \(StoreCommand.snapshotPageCount)",
      "save 1 after \(StoreCommand.snapshotPageCount)",
    ])
    let saved = try core.captureStore.loadTransactions(runId: runID, limit: count + 1)
    #expect(saved.map(\.sequenceNumber) == Array(1 ... count))
    let last = try #require(saved.last)
    #expect(try core.captureStore.loadBody(transactionId: last.id, phase: .request)?.payloadData == Data([UInt8(count % 256)]))
    #expect(try core.captureStore.loadRuns().first { $0.id == runID }?.transactionCount == count)
  }

  private func page(_ number: Int) throws -> [TrafficBodies] {
    try [
      TrafficBodies(
        version: 0,
        row: TrafficRow(HttpTransaction(
          id: UUID(),
          sequenceNumber: number,
          method: "GET",
          url: #require(URL(string: "https://api.example.com/orders")),
          host: "api.example.com",
          requestHeaders: [],
          requestBody: nil,
          requestSize: 0,
          isHTTPS: true,
        )),
        requestBody: nil,
        responseBody: nil,
        modifiedResponseBody: nil,
        webSocketMessages: [],
      )
    ]
  }

  private func snapshot(_ id: UUID) -> CaptureRunRecord {
    CaptureRunRecord(id: id, name: "Snapshot", completedAt: Date(), sessionType: .snapshot)
  }

  @Test
  func `pages whose save never comes are dropped, and a late save saves nothing rather than a part`() async throws {
    let database = try LensDatabase.makeTemporary()
    let executor = StoreExecutor(database: database, snapshotPageLifetime: .milliseconds(20))
    let runID = UUID()

    _ = try executor.execute(.captureStageSnapshot(run: runID, transactions: page(1)))
    try await Task.sleep(for: .milliseconds(200))

    #expect(throws: StoreUnavailable.self) {
      try executor.execute(.captureSaveSnapshot(
        run: snapshot(runID),
        transactions: page(2),
        bodyLimit: nil,
        staged: 1,
      ))
    }
    #expect(try CaptureStore(database: database).loadTransactions(runId: runID).isEmpty)
    _ = try executor.execute(.captureSaveSnapshot(run: snapshot(runID), transactions: page(3), bodyLimit: nil, staged: 0))
    #expect(try CaptureStore(database: database).loadTransactions(runId: runID).map(\.sequenceNumber) == [3])
  }

  @Test
  func `two snapshots sent at once keep their own pages`() throws {
    let database = try LensDatabase.makeTemporary()
    let executor = StoreExecutor(database: database)
    let first = UUID()
    let second = UUID()

    _ = try executor.execute(.captureStageSnapshot(run: first, transactions: page(1)))
    _ = try executor.execute(.captureStageSnapshot(run: second, transactions: page(10)))
    _ = try executor.execute(.captureStageSnapshot(run: first, transactions: page(2)))
    _ = try executor.execute(.captureSaveSnapshot(run: snapshot(second), transactions: page(11), bodyLimit: nil, staged: 1))
    _ = try executor.execute(.captureSaveSnapshot(run: snapshot(first), transactions: page(3), bodyLimit: nil, staged: 2))

    let store = CaptureStore(database: database)
    #expect(try store.loadTransactions(runId: first).map(\.sequenceNumber) == [1, 2, 3])
    #expect(try store.loadTransactions(runId: second).map(\.sequenceNumber) == [10, 11])
  }

  @Test
  func `pages hold a bounded number of bytes, and a body larger than a page gets its own`() {
    let bodies = [3, 3, 10, 1, 1].enumerated().map { index, size in
      TrafficBodies(
        version: 0,
        row: TrafficRow(HttpTransaction(
          id: UUID(),
          sequenceNumber: index + 1,
          method: "GET",
          url: URL(filePath: "/"),
          host: "example.com",
          requestHeaders: [],
          requestBody: nil,
          requestSize: 0,
          isHTTPS: false,
        )),
        requestBody: Data(count: size),
        responseBody: nil,
        modifiedResponseBody: nil,
        webSocketMessages: [],
      )
    }

    let pages = StoreCommand.snapshotPages(bodies, byteLimit: 6, countLimit: 10)

    #expect(pages.map { $0.map(\.byteCount) } == [[3, 3], [10], [1, 1]])
    #expect(StoreCommand.snapshotPages(bodies, byteLimit: 100, countLimit: 2).map(\.count) == [2, 2, 1])
    #expect(StoreCommand.snapshotPages([], byteLimit: 6, countLimit: 10).isEmpty)
  }

  @Test
  func `Collections writes follow the same route and keep their errors`() async throws {
    let (app, _, host) = try makeApp()
    defer { host.stop() }
    let workspace = WorkspaceStoreClient.routed(database: app.database, route: app.route)
    let collectionID = UUID()

    let created = try await workspace.write(.createCollection(
      id: collectionID,
      name: "Orders",
      parentID: nil,
      spaceID: Space.defaultID,
      createdAt: 1,
    ))
    #expect(created == .done)
    try await workspace.write(.renameCollection(id: collectionID, name: "Checkout", spaceID: Space.defaultID))

    let missing = UUID()
    await #expect(throws: WorkspaceWriteError.unknownCollection(missing)) {
      try await workspace.write(.renameCollection(id: missing, name: "Nowhere", spaceID: Space.defaultID))
    }
  }

  @Test
  func `a deleted session comes back through the core with its body, until it is dropped`() async throws {
    let (app, core, host) = try makeApp()
    defer { host.stop() }
    let runID = UUID()
    let body = Data([0x00, 0xFF, 0x7B])
    let transaction = try HttpTransaction(
      id: UUID(),
      sequenceNumber: 1,
      method: "POST",
      url: #require(URL(string: "https://api.example.com/upload")),
      host: "api.example.com",
      requestHeaders: [],
      requestBody: body,
      requestSize: 3,
      isHTTPS: true,
    )
    try core.captureStore.saveRun(CaptureRunRecord(id: runID, name: "Upload", completedAt: Date()))
    try core.captureStore.saveTransaction(HttpTransactionRecord(from: transaction, captureRunId: runID))
    try core.captureStore.saveBody(
      transactionId: transaction.id,
      captureRunId: runID,
      phase: .request,
      payloadData: body,
      limit: nil,
    )
    let workspace = WorkspaceStoreClient.routed(database: app.database, route: app.route)

    #expect(try await workspace.write(.removeCaptureRun(id: runID)) == .captureRun(found: true))
    #expect(try core.captureStore.loadRuns().isEmpty)
    #expect(try await workspace.write(.removeCaptureRun(id: runID)) == .captureRun(found: false))
    #expect(try await workspace.write(.restoreCaptureRun(id: runID)) == .captureRun(found: true))
    #expect(try core.captureStore.loadRuns().map(\.id) == [runID])
    #expect(try core.captureStore.loadBody(transactionId: transaction.id, phase: .request)?.payloadData == body)

    _ = try await workspace.write(.removeCaptureRun(id: runID))
    #expect(try app.captureStore.deletedRunIDs() == [runID])
    try app.captureStore.purgeDeletedRuns([runID])
    #expect(try core.captureStore.deletedRunIDs().isEmpty)
    #expect(try await workspace.write(.restoreCaptureRun(id: runID)) == .captureRun(found: false))
  }

  @Test
  func `a burst of the core's writes tells the app's observers once`() async throws {
    let told = Mutex(0)
    let notifier = StoreNotifier(coalescing: .milliseconds(20)) {
      told.withLock { $0 += 1 }
    }

    notifier.noteWrite()
    notifier.noteWrite()
    notifier.noteWrite()
    for _ in 0 ..< 200 where told.withLock({ $0 }) == 0 {
      try await Task.sleep(for: .milliseconds(5))
    }
    try await Task.sleep(for: .milliseconds(60))
    #expect(told.withLock { $0 } == 1)

    notifier.noteWrite()
    for _ in 0 ..< 200 where told.withLock({ $0 }) == 1 {
      try await Task.sleep(for: .milliseconds(5))
    }
    #expect(told.withLock { $0 } == 2)
  }

  @Test
  func `with no app the core answers rule and session lists from the database`() async throws {
    let database = try LensDatabase.makeTemporary()
    let databasePath = database.path
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    _ = try persistence.replaceBreakpointRules(
      [BreakpointRule(name: "Pause orders", matchPattern: "*/orders")],
      forSpace: Space.defaultID,
    )
    let folderID = UUID()
    try persistence.createRuleFolder(id: folderID, name: "Checkout", parentFolderID: nil, inSpace: Space.defaultID)
    try persistence.captureStore.saveRun(
      CaptureRunRecord(id: UUID(), name: "Login flow", completedAt: Date(), sessionType: .snapshot)
    )
    let host = CoreHost(
      socketPath: path,
      databasePath: databasePath,
      appVersion: "test",
      appSignature: PeerSignature(requirement: "always"),
      switches: MCPSwitches(isEnabled: { true }, allowsControl: { true }, offersFullTools: { true }),
    )
    try host.start()
    defer { host.stop() }

    let rules = await host.toolbox.call("list_rules", arguments: [:])
    #expect(!rules.requiresApp && !rules.isError)
    #expect(rules.texts.joined().contains("Pause orders"))
    #expect(rules.texts.joined().contains("Checkout"))
    let sessions = await host.toolbox.call("list_sessions", arguments: [:])
    #expect(!sessions.requiresApp && !sessions.isError)
    #expect(sessions.texts.joined().contains("Login flow"))

    #expect(await host.toolbox.call("delete_folder", arguments: ["id": .string(folderID.uuidString)]).requiresApp)
  }

  @Test
  func `with no app the core changes the rules of the person's own Space itself`() async throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    _ = try persistence.replaceBreakpointRules(
      [BreakpointRule(name: "Mine", matchPattern: "*/mine")],
      forSpace: Space.defaultID,
    )
    let asked = Mutex(0)
    let host = CoreHost(
      socketPath: path,
      databasePath: database.path,
      appVersion: "test",
      appSignature: PeerSignature(requirement: "always"),
      switches: MCPSwitches(isEnabled: { true }, allowsControl: { true }, offersFullTools: { true }),
      writes: {
        asked.withLock { $0 += 1 }
        return persistence
      },
    )
    try host.start()
    defer { host.stop() }
    let agent = ClientIdentity(name: "claude-code", version: "2")

    let created = await host.toolbox.call(
      "create_rule",
      arguments: ["kind": "breakpoint", "name": "Pause checkout", "match_pattern": "*checkout*"],
      client: agent,
    )
    #expect(!created.requiresApp && !created.isError)
    let tree = try persistence.loadRuleTree(forSpace: Space.defaultID)
    let rules = try persistence.loadBreakpointRules(forSpace: Space.defaultID)
    let rule = try #require(rules.first { $0.name == "Pause checkout" })
    #expect(tree.agentRuleIDs == [rule.id])
    #expect(host.coordinator.agentRuleIDs == [rule.id])
    #expect(host.coordinator.breakpointEngine.rules.map(\.name).sorted() == ["Mine", "Pause checkout"])

    let off = await host.toolbox.call(
      "set_rule_enabled",
      arguments: ["id": .string(rule.id.uuidString), "enabled": false],
      client: agent,
    )
    #expect(!off.requiresApp && !off.isError)
    #expect(try persistence.loadBreakpointRules(forSpace: Space.defaultID).first { $0.id == rule.id }?.isEnabled == false)
    let deleted = await host.toolbox.call("delete_rule", arguments: ["id": .string(rule.id.uuidString)], client: agent)
    #expect(!deleted.requiresApp && !deleted.isError)
    #expect(try persistence.loadBreakpointRules(forSpace: Space.defaultID).map(\.name) == ["Mine"])
    let unknown = await host.toolbox.call("delete_rule", arguments: ["id": .string(UUID().uuidString)], client: agent)
    #expect(unknown.isError && !unknown.requiresApp)
    #expect(asked.withLock { $0 } >= 3)

    #expect(host.activity.entries.map(\.action).contains("Create Breakpoint rule “Pause checkout”"))

    #expect(await host.toolbox.call("send_request", arguments: ["request_id": .string(UUID().uuidString)], client: agent)
      .requiresApp)
  }

  @Test
  func `with no app an agent's match limit counts in the core and outlives it`() async throws {
    @MainActor
    final class Written {
      var counts: [UUID: MapLocalMatchCount] = [:]
    }
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    let written = Written()
    let agent = ClientIdentity(name: "claude-code", version: "2")
    let url = "https://api.example.com/login"
    func makeHost() -> CoreHost {
      CoreHost(
        socketPath: path,
        databasePath: database.path,
        appVersion: "test",
        appSignature: PeerSignature(requirement: "always"),
        switches: MCPSwitches(isEnabled: { true }, allowsControl: { true }, offersFullTools: { true }),
        writes: { persistence },
        matchCounts: MapLocalMatchCountStore(load: { written.counts }, save: { written.counts = $0 }),
      )
    }
    func listed(_ host: CoreHost) async throws -> [String: Any] {
      let result = await host.toolbox.call("list_rules", arguments: [:], client: agent)
      let output = try JSONSerialization.jsonObject(with: Data(result.texts.joined().utf8)) as? [String: Any]
      return try #require((output?["rules"] as? [[String: Any]])?.first)
    }

    let host = makeHost()
    try host.start()
    defer { host.stop() }
    let created = await host.toolbox.call(
      "create_rule",
      arguments: [
        "kind": "map_local",
        "name": "Fail once",
        "match_pattern": "*api.example.com/login",
        "method": "POST",
        "status": 500,
        "match_limit": 1,
      ],
      client: agent,
    )
    #expect(!created.requiresApp && !created.isError)
    let rule = try #require(persistence.loadMapLocalRules(forSpace: Space.defaultID).first)
    #expect(rule.matchLimit == 1)
    #expect(try await listed(host)["matches_left"] as? Int == 1)

    #expect(host.coordinator.mapLocalEngine.claimMatchingRule(fullURL: url, method: "POST")?.id == rule.id)
    #expect(host.coordinator.mapLocalEngine.claimMatchingRule(fullURL: url, method: "POST") == nil)
    var used = try await listed(host)
    #expect(used["matches_left"] as? Int == 0)
    #expect(used["applies"] as? Bool == false)
    #expect(used["enabled"] as? Bool == true)
    for _ in 0 ..< 400 where written.counts[rule.id] == nil {
      try await Task.sleep(for: .milliseconds(5))
    }
    #expect(written.counts == [rule.id: MapLocalMatchCount(used: 1, limit: 1)])
    host.stop()

    let next = makeHost()
    try next.start()
    defer { next.stop() }
    #expect(next.coordinator.mapLocalEngine.claimMatchingRule(fullURL: url, method: "POST") == nil)
    used = try await listed(next)
    #expect(used["matches_left"] as? Int == 0)

    for enabled in [false, true] {
      let switched = await next.toolbox.call(
        "set_rule_enabled",
        arguments: ["id": .string(rule.id.uuidString), "enabled": .bool(enabled)],
        client: agent,
      )
      #expect(!switched.requiresApp && !switched.isError)
    }
    let refilled = try await listed(next)
    #expect(refilled["matches_left"] as? Int == 1)
    #expect(refilled["applies"] as? Bool == true)
    #expect(next.coordinator.mapLocalEngine.claimMatchingRule(fullURL: url, method: "POST")?.id == rule.id)
  }

  @Test
  func `with no app the core limits rules and folders to devices`() async throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    let host = CoreHost(
      socketPath: path,
      databasePath: database.path,
      appVersion: "test",
      appSignature: PeerSignature(requirement: "always"),
      switches: MCPSwitches(isEnabled: { true }, allowsControl: { true }, offersFullTools: { true }),
      writes: { persistence },
    )
    try host.start()
    defer {
      host.stop()
      ClientProcessResolver.shared.answersEveryLookup = false
    }
    func answer(_ tool: String, _ arguments: JSONValue) async throws -> JSONValue {
      let result = await host.toolbox.call(tool, arguments: arguments)
      #expect(!result.requiresApp && !result.isError)
      return try JSONValue.decode(#require(result.texts.first))
    }

    let created = try await answer("create_rule", [
      "kind": "breakpoint",
      "name": "Pause orders",
      "match_pattern": "*/orders",
      "devices": ["192.168.0.24"],
    ])
    let ruleID = try #require(created["rule"]?["id"]?.stringValue.flatMap { UUID(uuidString: $0) })
    #expect(created["rule"]?["devices"]?.arrayValue?.compactMap { $0["device"]?.stringValue } == ["192.168.0.24"])
    #expect(host.coordinator.breakpointEngine.deviceTargets == RuleDeviceTargets([ruleID: [.device("192.168.0.24")]]))

    _ = try await answer("set_rule_devices", ["id": .string(ruleID.uuidString), "devices": []])
    #expect(host.coordinator.breakpointEngine.deviceTargets.isEmpty)

    let made = try await answer("create_folder", ["name": "Checkout", "devices": ["192.168.0.25"]])
    let folderID = try #require(made["folder"]?["id"]?.stringValue.flatMap { UUID(uuidString: $0) })
    _ = try await answer("move_item", ["id": .string(ruleID.uuidString), "folder_id": .string(folderID.uuidString)])
    #expect(host.coordinator.breakpointEngine.deviceTargets == RuleDeviceTargets([ruleID: [.device("192.168.0.25")]]))

    let unknown = await host.toolbox.call(
      "set_rule_devices",
      arguments: ["id": .string(UUID().uuidString), "devices": ["192.168.0.24"]],
    )
    #expect(unknown.isError && !unknown.requiresApp)
  }

  @Test
  func `with no app the core makes, renames, switches, fills and deletes Rules folders`() async throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    let rule = BreakpointRule(name: "Pause orders", matchPattern: "*/orders")
    _ = try persistence.replaceBreakpointRules([rule], forSpace: Space.defaultID)
    let host = CoreHost(
      socketPath: path,
      databasePath: database.path,
      appVersion: "test",
      appSignature: PeerSignature(requirement: "always"),
      switches: MCPSwitches(isEnabled: { true }, allowsControl: { true }, offersFullTools: { true }),
      writes: { persistence },
    )
    try host.start()
    defer { host.stop() }
    func tree() throws -> RuleTree {
      try persistence.loadRuleTree(forSpace: Space.defaultID)
    }

    let created = await host.toolbox.call("create_folder", arguments: ["name": "Checkout"])
    #expect(!created.requiresApp && !created.isError)
    let folderID = try #require(tree().items(in: nil).compactMap { item -> UUID? in
      guard case let .folder(id) = item else { return nil }
      return id
    }.first)
    #expect(try tree().folder(folderID)?.name == "Checkout")

    let moved = await host.toolbox.call(
      "move_item",
      arguments: ["id": .string(rule.id.uuidString), "folder_id": .string(folderID.uuidString)],
    )
    #expect(!moved.requiresApp && !moved.isError)
    #expect(try tree().items(in: folderID) == [.rule(rule.id)])
    let updated = await host.toolbox.call(
      "update_folder",
      arguments: ["id": .string(folderID.uuidString), "name": "Payments", "enabled": false],
    )
    #expect(!updated.requiresApp && !updated.isError)
    #expect(try tree().folder(folderID)?.name == "Payments")
    #expect(try tree().folder(folderID)?.isEnabled == false)
    #expect(host.coordinator.breakpointEngine.inactiveRuleIDs == [rule.id])

    let deleted = await host.toolbox.call(
      "delete_folder",
      arguments: ["id": .string(folderID.uuidString), "delete_contents": true],
    )
    #expect(!deleted.requiresApp && !deleted.isError)
    #expect(try tree().folder(folderID) == nil)
    #expect(persistence.loadBreakpointRules(forSpace: Space.defaultID).isEmpty)
    let unknown = await host.toolbox.call("update_folder", arguments: ["id": .string(UUID().uuidString), "name": "X"])
    #expect(unknown.isError && !unknown.requiresApp)
    #expect(host.activity.entries.map(\.action).contains("Create folder “Checkout”"))
  }

  @Test
  func `with no app the core changes Collections itself`() async throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    let host = CoreHost(
      socketPath: path,
      databasePath: database.path,
      appVersion: "test",
      appSignature: PeerSignature(requirement: "always"),
      switches: MCPSwitches(isEnabled: { true }, allowsControl: { true }, offersFullTools: { true }),
      writes: { persistence },
    )
    try host.start()
    defer { host.stop() }
    func collections() async throws -> [RequestCollection] {
      try await database.read { db in try RequestLibraryReads.collections(inSpace: Space.defaultID, db: db) }
    }

    let created = await host.toolbox.call("save_collection", arguments: ["name": "Smoke tests"])
    #expect(!created.requiresApp && !created.isError)
    let collection = try #require(await collections().first)
    #expect(collection.name == "Smoke tests")

    let renamed = await host.toolbox.call(
      "save_collection",
      arguments: ["id": .string(collection.id.uuidString), "name": "Checkout"],
    )
    #expect(!renamed.requiresApp && !renamed.isError)
    #expect(try await collections().map(\.name) == ["Checkout"])

    let unknown = await host.toolbox.call("delete_collection", arguments: ["id": .string(UUID().uuidString)])
    #expect(unknown.isError && !unknown.requiresApp)
    #expect(unknown.texts.joined().contains("No collection in the active Space"))

    let deleted = await host.toolbox.call("delete_collection", arguments: ["id": .string(collection.id.uuidString)])
    #expect(!deleted.requiresApp && !deleted.isError)
    #expect(try await collections().isEmpty)
    #expect(host.activity.entries.map(\.action).contains("Create collection “Smoke tests”"))
  }

  @Test
  func `with no app the core keeps auth settings and sends a saved request with them`() async throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    let host = CoreHost(
      socketPath: path,
      databasePath: database.path,
      appVersion: "test",
      appSignature: PeerSignature(requirement: "always"),
      switches: MCPSwitches(isEnabled: { true }, allowsControl: { true }, offersFullTools: { true }),
      writes: { persistence },
    )
    try host.start()
    defer { host.stop() }
    func collections() async throws -> [RequestCollection] {
      try await database.read { db in try RequestLibraryReads.collections(inSpace: Space.defaultID, db: db) }
    }
    try await database.write { db in
      try RequestVariableStore.set(
        id: UUID(),
        name: "token",
        value: "abc123",
        isSecret: true,
        inSpace: Space.defaultID,
        environment: nil,
        at: 0,
        db: db,
      )
    }

    let created = await host.toolbox.call(
      "save_collection",
      arguments: ["name": "Backoffice", "auth": ["type": "bearer", "token": "{{token}}"]],
    )
    #expect(!created.requiresApp && !created.isError)
    let collection = try #require(await collections().first)
    #expect(collection.auth == .bearer(token: "{{token}}"))
    #expect(collection.inheritedAuth == InheritedRequestAuth(auth: .bearer(token: "{{token}}"), collectionID: collection.id))

    let saved = await host.toolbox.call(
      "save_request",
      arguments: [
        "collection_id": .string(collection.id.uuidString),
        "url": "https://backoffice.example.com/activities",
      ],
    )
    #expect(!saved.requiresApp && !saved.isError)
    let request = try #require(await collections().first?.requests.first)
    #expect(request.auth == nil)

    let inherited = await SavedRequestVariables.fill(request, inSpace: Space.defaultID, environment: nil, database: database)
    #expect(inherited.headers == [OrderedHeader(name: "Authorization", value: "Bearer abc123")])
    #expect(inherited.auth == nil)

    let own = await host.toolbox.call(
      "save_request",
      arguments: [
        "id": .string(request.id.uuidString),
        "auth": ["type": "api_key", "name": "api_key", "value": "{{token}}", "add_to": "query"],
      ],
    )
    #expect(!own.requiresApp && !own.isError)
    let changed = try #require(await collections().first?.requests.first)
    #expect(changed.auth == .apiKey(name: "api_key", value: "{{token}}", placement: .query))
    let keyed = await SavedRequestVariables.fill(changed, inSpace: Space.defaultID, environment: nil, database: database)
    #expect(keyed.url == "https://backoffice.example.com/activities?api_key=abc123")
    #expect(keyed.headers.isEmpty)

    let removed = await host.toolbox.call(
      "save_collection",
      arguments: ["id": .string(collection.id.uuidString), "auth": ["type": "inherit"]],
    )
    #expect(!removed.requiresApp && !removed.isError)
    #expect(try await collections().first?.auth == nil)
    #expect(host.activity.entries.map(\.action).contains("Set the auth of collection “Backoffice”"))
    #expect(host.activity.entries.map(\.action).contains("Remove the auth setting from collection “Backoffice”"))
  }

  @Test
  func `the core keeps a Space's environments and lists the one that is picked`() async throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    let host = CoreHost(
      socketPath: path,
      databasePath: database.path,
      appVersion: "test",
      appSignature: PeerSignature(requirement: "always"),
      switches: MCPSwitches(isEnabled: { true }, allowsControl: { true }, offersFullTools: { true }),
      writes: { persistence },
    )
    try host.start()
    defer { host.stop() }
    func environments() async throws -> [RequestEnvironment] {
      try await database.read { db in try RequestLibraryReads.environments(inSpace: Space.defaultID, db: db) }
    }

    let created = await host.toolbox.call("save_environment", arguments: ["name": " Dev "])
    #expect(!created.requiresApp && !created.isError)
    let dev = try #require(await environments().first)
    #expect(dev.name == "Dev")

    let duplicate = await host.toolbox.call("save_environment", arguments: ["name": "dev"])
    #expect(duplicate.isError && !duplicate.requiresApp)
    #expect(duplicate.texts.joined().contains("already has an environment named"))

    let renamed = await host.toolbox.call(
      "save_environment",
      arguments: ["id": .string(dev.id.uuidString), "name": "Staging"],
    )
    #expect(!renamed.requiresApp && !renamed.isError)
    #expect(try await environments().map(\.name) == ["Staging"])

    try await database.write { db in
      try RequestEnvironmentStore.select(dev.id, inSpace: Space.defaultID, db: db)
      try RequestVariableStore.set(
        id: UUID(),
        name: "token",
        value: "staging-secret",
        isSecret: true,
        inSpace: Space.defaultID,
        environment: dev.id,
        at: 0,
        db: db,
      )
    }
    let listed = await host.toolbox.call("list_requests", arguments: [:])
    #expect(listed.texts.joined().contains(#""active_environment":"Staging""#))
    #expect(!listed.texts.joined().contains("staging-secret"))

    let deleted = await host.toolbox.call("delete_environment", arguments: ["id": .string(dev.id.uuidString)])
    #expect(!deleted.requiresApp && !deleted.isError)
    #expect(deleted.texts.joined().contains(#""values":1"#))
    #expect(try await environments().isEmpty)
    #expect(try await database.read { db in try RequestVariableRecord.fetchAll(db) }.isEmpty)
    #expect(host.activity.entries.map(\.action).contains("Create environment “Dev”"))
  }

  @Test
  func `with no app the core saves its capture as a session, with the rules that applied`() async throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    let applied = MapLocalRule(name: "Mock orders", matchPattern: "*/orders")
    var off = MapLocalRule(name: "Mock users", matchPattern: "*/users")
    off.isEnabled = false
    _ = try persistence.replaceMapLocalRules([applied, off], forSpace: Space.defaultID)
    let host = CoreHost(
      socketPath: path,
      databasePath: database.path,
      appVersion: "test",
      appSignature: PeerSignature(requirement: "always"),
      switches: MCPSwitches(isEnabled: { true }, allowsControl: { true }, offersFullTools: { true }),
      writes: { persistence },
    )
    try host.start()
    defer { host.stop() }
    let transactionID = UUID()
    try host.coordinator.trafficStore.recordNewRequest(
      id: transactionID,
      method: "POST",
      url: #require(URL(string: "https://api.example.com/orders")),
      host: "api.example.com",
      headers: [("Content-Type", "application/json")],
      body: Data(#"{"sku":"lens"}"#.utf8),
      isHTTPS: true,
      requestSentTime: .now,
    )
    for _ in 0 ..< 200 where host.coordinator.trafficStore.transaction(byId: transactionID) == nil {
      try await Task.sleep(for: .milliseconds(5))
    }

    let saved = await host.toolbox.call(
      "save_snapshot",
      arguments: ["name": "Checkout bug", "tags": ["checkout", " Checkout ", ""], "filter": "host~api.example.com"],
    )
    #expect(!saved.requiresApp && !saved.isError)
    let run = try #require(try persistence.captureStore.loadRuns(forSpace: Space.defaultID).first)
    #expect(run.name == "Checkout bug")
    #expect(run.tags == ["checkout"])
    #expect(run.transactionCount == 1)
    #expect(run.ruleCount == 1)
    let rebuilt = try persistence.captureStore.rebuiltTransactions(runId: run.id)
    #expect(rebuilt.first?.requestBody == Data(#"{"sku":"lens"}"#.utf8))

    let gone = await host.toolbox.call(
      "save_snapshot",
      arguments: ["name": "Nothing", "filter": "host~nowhere.example.com"],
    )
    #expect(gone.isError && !gone.requiresApp)
  }

  @Test
  func `with no app the core mocks a captured response and imports exported rules`() async throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    let folderID = UUID()
    try persistence.createRuleFolder(
      id: folderID,
      name: "Checkout",
      parentFolderID: nil,
      isAgentFolder: false,
      inSpace: Space.defaultID,
    )
    var inFolder = BreakpointRule(name: "Pause orders", matchPattern: "*/orders")
    inFolder.isEnabled = false
    _ = try persistence.replaceBreakpointRules([inFolder], forSpace: Space.defaultID)
    try persistence.moveRuleTreeItem(.rule(inFolder.id), toFolder: folderID, at: 0, inSpace: Space.defaultID)
    _ = try persistence.replaceRewriteRules(
      [RewriteRule(name: "Add header", matchPattern: "*")],
      forSpace: Space.defaultID,
    )
    let host = CoreHost(
      socketPath: path,
      databasePath: database.path,
      appVersion: "test",
      appSignature: PeerSignature(requirement: "always"),
      switches: MCPSwitches(isEnabled: { true }, allowsControl: { true }, offersFullTools: { true }),
      writes: { persistence },
    )
    try host.start()
    defer { host.stop() }
    func tree() throws -> RuleTree {
      try persistence.loadRuleTree(forSpace: Space.defaultID)
    }

    let transactionID = UUID()
    let store = host.coordinator.trafficStore
    try store.recordNewRequest(
      id: transactionID,
      method: "GET",
      url: #require(URL(string: "https://api.example.com/orders?page=1")),
      host: "api.example.com",
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: .now,
    )
    for _ in 0 ..< 200 where store.transaction(byId: transactionID) == nil {
      try await Task.sleep(for: .milliseconds(5))
    }
    let mocked = await host.toolbox.call(
      "create_map_local_from_transaction",
      arguments: ["id": .string(transactionID.uuidString), "body": #"{"orders":[]}"#, "status": 503],
    )
    #expect(!mocked.requiresApp && !mocked.isError)
    let mock = try #require(persistence.loadMapLocalRules(forSpace: Space.defaultID).first)
    #expect(mock.name == "GET /orders")
    #expect(mock.statusCode == 503)
    #expect(mock.responseBody == #"{"orders":[]}"#)
    #expect(mock.matchPattern == #"^api\.example\.com\/orders\?page=1$"#)
    #expect(try tree().agentRuleIDs.contains(mock.id))
    let unknown = await host.toolbox.call(
      "create_map_local_from_transaction",
      arguments: ["id": .string(UUID().uuidString), "body": "{}"],
    )
    #expect(unknown.isError && !unknown.requiresApp)

    let exported = await host.toolbox.call("export_rules", arguments: [:])
    let file = try #require(exported.texts.first { $0.contains("formatVersion") })
    let imported = await host.toolbox.call("import_rules", arguments: ["file": .string(file), "name": "team.lensrules"])
    #expect(!imported.requiresApp && !imported.isError)
    let after = try tree()
    let agentFolder = try #require(after.agentFolderID)
    let importFolders = after.items(in: agentFolder).compactMap { item -> UUID? in
      guard case let .folder(id) = item, after.folder(id)?.name == "Imported – team.lensrules" else { return nil }
      return id
    }
    let importFolder = try #require(importFolders.first)
    #expect(after.folder(importFolder)?.isEnabled == false)
    let breakpoints = persistence.loadBreakpointRules(forSpace: Space.defaultID)
    #expect(breakpoints.count == 2)
    let copy = try #require(breakpoints.first { $0.id != inFolder.id })
    #expect(copy.name == "Pause orders" && !copy.isEnabled)
    #expect(after.ruleIDs(inFolder: importFolder).contains(copy.id))
    let rewrites = persistence.loadRewriteRules(forSpace: Space.defaultID)
    #expect(rewrites.count == 2 && rewrites.allSatisfy(\.isEnabled))
    #expect(host.coordinator.rewriteEngine.inactiveRuleIDs.count == 1)
  }

  @Test
  func `with no app the core sends a saved request once it can ask the person`() async throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    let workspace = WorkspaceStoreClient.routed(database: database, route: persistence.route)
    let collectionID = UUID()
    let requestID = UUID()
    _ = try await workspace.write(.createCollection(
      id: collectionID,
      name: "Checkout calls",
      parentID: nil,
      spaceID: Space.defaultID,
      createdAt: 1,
    ))
    _ = try await workspace.write(.putSavedRequest(SavedRequestPut(
      id: requestID,
      collectionID: collectionID,
      name: "List orders",
      method: "GET",
      url: "https://api.example.com/orders",
      headersData: Data("[]".utf8),
      body: nil,
      spaceID: Space.defaultID,
    )))
    let suite = "lens.coresend.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let canAsk = Mutex(false)
    var asked = [MCPNetworkApproval.Prompt]()
    let host = CoreHost(
      socketPath: path,
      databasePath: database.path,
      appVersion: "test",
      appSignature: PeerSignature(requirement: "always"),
      switches: MCPSwitches(isEnabled: { true }, allowsControl: { true }, offersFullTools: { true }),
      approvalDefaults: defaults,
      approvalPresenter: MCPNetworkApproval.Presenter(
        present: { prompt, respond in
          asked.append(prompt)
          respond(.deny)
        },
        dismiss: {
        },
      ),
      canAskForApproval: { canAsk.withLock { $0 } },
      coordinator: ProxyCoordinator(proxyServerFactory: { configuration, _, _, _, _ in
        FakeListener(port: configuration.port, failure: nil)
      }),
    )
    try host.start()
    defer { host.stop() }
    _ = await host.toolbox.call("start_proxy", arguments: [:])
    let arguments: JSONValue = ["id": .string(requestID.uuidString)]

    #expect(await host.toolbox.call("send_request", arguments: arguments).requiresApp)
    #expect(asked.isEmpty)

    canAsk.withLock { $0 = true }
    let refused = await host.toolbox.call("send_request", arguments: arguments)
    #expect(refused.isError && !refused.requiresApp)
    #expect(refused.texts.first?.contains("denied") == true)
    #expect(asked.map(\.request?.host) == ["api.example.com"])
    #expect(host.activity.entries.contains { $0.action.hasPrefix("Send GET https://api.example.com/orders") })
    #expect(asked.first?.request?.environment == nil)

    let prod = UUID()
    let changeID = UUID()
    _ = try await workspace.write(.saveEnvironment(id: prod, name: "Prod", spaceID: Space.defaultID))
    _ = try await workspace.write(.putSavedRequest(SavedRequestPut(
      id: changeID,
      collectionID: collectionID,
      name: "Create order",
      method: "POST",
      url: "https://api.example.com/orders",
      headersData: Data("[]".utf8),
      body: nil,
      spaceID: Space.defaultID,
    )))
    for id in [requestID, changeID] {
      _ = await host.toolbox.call(
        "send_request",
        arguments: ["id": .string(id.uuidString), "environment": "Prod"],
      )
    }
    #expect(asked.map(\.request?.environment) == [nil, nil, "Prod"])

    let unknown = await host.toolbox.call("send_request", arguments: ["id": .string(UUID().uuidString)])
    #expect(unknown.isError && !unknown.requiresApp)
  }

  @Test
  func `with no app the core records its traffic into a session, and an app that opens ends it saved`() async throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    let host = CoreHost(
      socketPath: path,
      databasePath: database.path,
      appVersion: "test",
      appSignature: PeerSignature(requirement: "always"),
      switches: MCPSwitches(isEnabled: { true }, allowsControl: { true }, offersFullTools: { true }),
      writes: { persistence },
      coordinator: ProxyCoordinator(proxyServerFactory: { configuration, _, _, _, _ in
        FakeListener(port: configuration.port, failure: nil)
      }),
    )
    try host.start()
    defer { host.stop() }
    let store = host.coordinator.trafficStore
    func request(_ path: String) async throws {
      let id = UUID()
      try store.recordNewRequest(
        id: id,
        method: "GET",
        url: #require(URL(string: "https://api.example.com/\(path)")),
        host: "api.example.com",
        headers: [],
        body: nil,
        isHTTPS: true,
        requestSentTime: .now,
      )
      for _ in 0 ..< 200 where store.transaction(byId: id) == nil {
        try await Task.sleep(for: .milliseconds(5))
      }
    }
    func sessions() throws -> [CaptureRunSummary] {
      try persistence.captureStore.loadRuns(forSpace: Space.defaultID)
    }

    let early = await host.toolbox.call("start_recording", arguments: ["name": "Checkout run"])
    #expect(early.isError && !early.requiresApp)
    _ = await host.toolbox.call("start_proxy", arguments: [:])

    let started = await host.toolbox.call("start_recording", arguments: ["name": "Checkout run"])
    #expect(!started.requiresApp && !started.isError)
    #expect(host.coordinator.isRecordingSession)
    let twice = await host.toolbox.call("start_recording", arguments: ["name": "Again"])
    #expect(twice.isError && !twice.requiresApp)
    try await request("orders")
    let listed = await host.toolbox.call("list_sessions", arguments: [:])
    #expect(listed.texts.joined().contains("Checkout run"))

    let stopped = await host.toolbox.call("stop_recording", arguments: [:])
    #expect(!stopped.requiresApp && !stopped.isError)
    #expect(!host.coordinator.isRecordingSession)
    let run = try #require(try sessions().first)
    #expect(run.name == "Checkout run" && run.completedAt != nil)
    #expect(run.transactionCount == 1)
    #expect(try persistence.captureStore.rebuiltTransactions(runId: run.id).map(\.url.path) == ["/orders"])
    let idle = await host.toolbox.call("stop_recording", arguments: [:])
    #expect(idle.isError && !idle.requiresApp)

    _ = await host.toolbox.call("start_recording", arguments: ["name": "Interrupted"])
    try await request("users")
    let remote = try await RemoteCoreClient.connect(socketPath: path, appVersion: "test")
    defer { remote.disconnect() }
    _ = await remote.currentBreakpointQueue()
    let interrupted = try #require(try sessions().first { $0.name == "Interrupted" })
    #expect(interrupted.completedAt != nil)
    #expect(interrupted.transactionCount == 1)
    #expect(!host.coordinator.isRecordingSession)
    #expect(host.activity.entries.contains { $0.action.contains("End the recording “Interrupted”") })
  }

  @Test
  func `in a shared Space the core answers and changes only what this person may`() async throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    let team = Space(id: UUID(), name: "Team")
    try persistence.saveSpace(team)
    persistence.saveActiveSpaceId(team.id)
    _ = try persistence.replaceBreakpointRules(
      [BreakpointRule(name: "Team rule", matchPattern: "*/team")],
      forSpace: team.id,
    )
    var role = SpaceAccess.viewer
    var afterSync = SpaceAccess.editor
    var settled = [UUID]()
    let host = CoreHost(
      socketPath: path,
      databasePath: database.path,
      appVersion: "test",
      appSignature: PeerSignature(requirement: "always"),
      switches: MCPSwitches(isEnabled: { true }, allowsControl: { true }, offersFullTools: { true }),
      writes: { persistence },
      spaceAccess: CoreSpaceAccess(
        access: { _ in role },
        settle: { spaceID in
          settled.append(spaceID)
          return .synchronized(afterSync)
        },
      ),
    )
    try host.start()
    defer { host.stop() }
    let newRule: JSONValue = ["kind": "breakpoint", "name": "Pause checkout", "match_pattern": "*checkout*"]
    func ruleNames() -> [String] {
      persistence.loadBreakpointRules(forSpace: team.id).map(\.name)
    }

    let listed = await host.toolbox.call("list_rules", arguments: [:])
    #expect(!listed.requiresApp && !listed.isError)
    #expect(listed.texts.joined().contains("Team rule"))
    #expect(listed.texts.joined().contains(#""can_edit":false"#))
    let refused = await host.toolbox.call("create_rule", arguments: newRule)
    #expect(refused.isError && !refused.requiresApp)
    #expect(refused.texts.joined().contains("read-only for you"))
    #expect(ruleNames() == ["Team rule"])
    let noCollection = await host.toolbox.call("save_collection", arguments: ["name": "Mocks"])
    #expect(noCollection.isError && noCollection.texts.joined().contains("read-only for you"))

    let teamRule = try #require(persistence.loadBreakpointRules(forSpace: team.id).first)
    func chooseDevices(_ devices: JSONValue) async -> ToolResult {
      await host.toolbox.call("set_rule_devices", arguments: ["id": .string(teamRule.id.uuidString), "devices": devices])
    }
    func chosen() throws -> [String]? {
      try persistence.loadRuleTree(forSpace: team.id).ownDevices(of: .rule(teamRule.id))?.map(\.id.rawValue)
    }
    #expect(await chooseDevices(["192.168.0.24"]).texts.joined().contains("read-only for you"))
    try persistence.setRuleDevices([], for: .rule(teamRule.id), inSpace: team.id)
    #expect(await !chooseDevices(["192.168.0.24"]).isError)
    #expect(try chosen() == ["192.168.0.24"])
    #expect(await chooseDevices([]).texts.joined().contains("read-only for you"))
    #expect(try chosen() == ["192.168.0.24"])
    #expect(settled.isEmpty)

    role = .editor
    let created = await host.toolbox.call("create_rule", arguments: newRule)
    #expect(!created.requiresApp && !created.isError)
    #expect(settled == [team.id])
    #expect(ruleNames().sorted() == ["Pause checkout", "Team rule"])

    afterSync = .viewer
    let lost = await host.toolbox.call("create_folder", arguments: ["name": "Mocks"])
    #expect(lost.isError && !lost.requiresApp)
    #expect(lost.texts.joined().contains("became read-only for you"))

    role = .unavailable
    #expect(await host.toolbox.call("list_rules", arguments: [:]).requiresApp)
    #expect(await host.toolbox.call("create_rule", arguments: newRule).requiresApp)
  }

  @Test
  func `a Space's sharing is read from the sync metadata, not from its row`() async throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    let own = Space(id: UUID(), name: "Mine")
    try persistence.saveSpace(own)
    let access = CoreSpaceAccess.live(database: CoreDatabase { database }, sync: nil)

    #expect(await access.access(Space.defaultID) == .personal)
    #expect(await access.access(own.id) == .personal)
    #expect(await access.access(UUID()) == .unavailable)
    #expect(await access.settle(own.id) == .synchronized(.unavailable))
  }

  @Test
  func `a core that may not write the database leaves rule changes to the app`() async throws {
    let database = try LensDatabase.makeTemporary()
    PersistenceManager(database: database).ensureDefaultSpace()
    let host = CoreHost(
      socketPath: path,
      databasePath: database.path,
      appVersion: "test",
      appSignature: PeerSignature(requirement: "always"),
      switches: MCPSwitches(isEnabled: { true }, allowsControl: { true }, offersFullTools: { true }),
      writes: { nil },
    )
    try host.start()
    defer { host.stop() }

    let created = await host.toolbox.call(
      "create_rule",
      arguments: ["kind": "breakpoint", "name": "Pause checkout", "match_pattern": "*checkout*"],
    )
    #expect(created.requiresApp)
  }

  @Test
  func `with no app the core reads a saved session, exports the rules and lists Collections`() async throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    _ = try persistence.replaceBreakpointRules(
      [BreakpointRule(name: "Pause orders", matchPattern: "*/orders")],
      forSpace: Space.defaultID,
    )
    let sessionID = UUID()
    let transaction = try HttpTransaction(
      id: UUID(),
      sequenceNumber: 1,
      method: "POST",
      url: #require(URL(string: "https://api.example.com/login")),
      host: "api.example.com",
      requestHeaders: [("Content-Type", "application/json")],
      requestBody: Data(#"{"user":"lens"}"#.utf8),
      requestSize: 15,
      isHTTPS: true,
    )
    try persistence.captureStore.saveSnapshot(
      run: CaptureRunRecord(id: sessionID, name: "Login flow", completedAt: Date(), sessionType: .snapshot),
      transactions: [transaction],
    )
    let workspace = WorkspaceStoreClient.routed(database: database, route: persistence.route)
    _ = try await workspace.write(.createCollection(
      id: UUID(),
      name: "Checkout calls",
      parentID: nil,
      spaceID: Space.defaultID,
      createdAt: 1,
    ))
    let host = CoreHost(
      socketPath: path,
      databasePath: database.path,
      appVersion: "test",
      appSignature: PeerSignature(requirement: "always"),
      switches: MCPSwitches(isEnabled: { true }, allowsControl: { true }, offersFullTools: { true }),
    )
    try host.start()
    defer { host.stop() }
    let session: JSONValue = ["session_id": .string(sessionID.uuidString)]

    let listed = await host.toolbox.call("list_transactions", arguments: session)
    #expect(!listed.requiresApp && !listed.isError)
    #expect(listed.texts.joined().contains("api.example.com/login"))
    let searched = await host.toolbox.call(
      "list_transactions",
      arguments: ["session_id": .string(sessionID.uuidString), "contains": "lens"],
    )
    #expect(searched.texts.joined().contains("api.example.com/login"))
    let missing = await host.toolbox.call("list_transactions", arguments: ["session_id": .string(UUID().uuidString)])
    #expect(missing.isError && !missing.requiresApp)

    let exported = await host.toolbox.call("export_rules", arguments: [:])
    #expect(!exported.requiresApp && !exported.isError)
    #expect(exported.texts.joined().contains("Pause orders"))

    let requests = await host.toolbox.call("list_requests", arguments: [:])
    #expect(!requests.requiresApp && !requests.isError)
    #expect(requests.texts.joined().contains("Checkout calls"))
  }

  @Test
  func `the core's sync starts on the database its store writes, with the first ask`() async throws {
    let opened = Mutex(0)
    let temporary = try LensDatabase.makeTemporary()
    let database = CoreDatabase {
      opened.withLock { $0 += 1 }
      return temporary
    }
    let suite = "lens.coresync.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    var engineDatabases = [ObjectIdentifier]()
    let sync = CoreSync(
      database: database,
      makeManager: {
        PersonalSyncManager(userDefaults: defaults, accountStatusProvider: { .noAccount })
      },
      makeEngine: { writer, _ in
        engineDatabases.append(ObjectIdentifier(writer as AnyObject))
        return nil
      },
    )
    let client = sync.client
    #expect(opened.withLock { $0 } == 0)

    var states = await client.states().makeAsyncIterator()
    let waiting = try #require(await states.next())
    #expect(waiting.accountStatus == .checking)
    #expect(!waiting.isConfigured)
    #expect(waiting.lastError == "This build is not signed for the Lens CloudKit container.")
    #expect(await !client.syncNow())

    await sync.setFollowed(true)
    var prepared = waiting
    while prepared.accountStatus != .noAccount {
      prepared = try #require(await states.next())
    }
    await sync.setFollowed(false)

    let store = StoreService { try database.writer() }
    try store.run(.ensureDefaultSpace).checked()
    _ = try await sync.sharing.spaceIDs()
    #expect(opened.withLock { $0 } == 1)
    #expect(engineDatabases == [ObjectIdentifier(temporary as AnyObject)])
  }

  @Test
  func `an error the core's store throws keeps its type in the app`() throws {
    let (app, _, host) = try makeApp()
    defer { host.stop() }

    #expect(throws: SpacePersistenceError.defaultSpaceCannotBeDeleted) {
      try app.deletePersonalSpace(Space.defaultID)
    }
    #expect(throws: RulePersistenceError.ruleFolderUnavailable) {
      try app.renameRuleFolder(id: UUID(), name: "Nowhere", inSpace: Space.defaultID)
    }
  }

  @Test
  func `a core that goes away answers a write as a failure`() throws {
    let (app, _, host) = try makeApp()
    host.stop()

    #expect(throws: StoreUnavailable.self) {
      try app.persistMutedHosts(["a.example.com"], forSpace: Space.defaultID)
    }
  }

  @Test
  func `a core that doesn't own the database turns the store connection's writes away`() throws {
    let host = CoreHost(
      socketPath: path,
      databasePath: nil,
      appVersion: "test",
      appSignature: PeerSignature(requirement: "always"),
    )
    try host.start()
    defer { host.stop() }

    #expect(throws: StoreChannel.ConnectError.incompatible) {
      _ = try StoreChannel.connect(socketPath: path, appVersion: "test", timeout: 1)
    }
  }
}
