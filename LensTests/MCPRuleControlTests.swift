import Foundation
import LensCoreKit
import LensDatabase
import LensFoundation
import LensMCPProtocol
import LensMCPServer
import LensPersistence
import RulesClient
import SpaceAccessClient
import Testing
@testable import Lens
@testable import ProxyEngine

@MainActor
struct MCPRuleControlTests {
  private let client: ClientIdentity = .init(name: "claude-code", version: "2.1.0")

  private struct Harness {
    let appState: AppState
    let persistence: PersistenceManager
    let control: MCPRuleControl
    let activity: MCPActivityLog
  }

  private func makeHarness(
    controlEnabled: Bool = true,
    spaceAccess: SpaceAccessClient = .personal,
  ) throws -> Harness {
    let persistence = try PersistenceManager(database: LensDatabase.makeTemporary())
    persistence.ensureDefaultSpace()
    let appState = AppState(persistence: persistence, spaceAccess: spaceAccess)
    let defaults = try #require(UserDefaults(suiteName: "lens.mcp.tests.\(UUID().uuidString)"))
    let activity = MCPActivityLog()
    let control = MCPRuleControl(
      appState: appState,
      activity: activity,
      networkApproval: MCPNetworkApproval(defaults: defaults) { _ in nil },
      isControlEnabled: { controlEnabled },
    )
    return Harness(
      appState: appState,
      persistence: persistence,
      control: control,
      activity: activity,
    )
  }

  private func capture(in appState: AppState, status: Int = 200, body: String) async throws -> UUID {
    let store = appState.coordinator.trafficStore
    let id = UUID()
    try store.recordNewRequest(
      id: id,
      method: "GET",
      url: #require(URL(string: "https://api.example.com/v1/items?page=2")),
      host: "api.example.com",
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: .now,
    )
    store.recordResponse(
      transactionId: id,
      statusCode: status,
      statusMessage: "OK",
      headers: [("Content-Type", "application/json")],
      body: Data(body.utf8),
    )
    for _ in 0 ..< 50 where store.transaction(byId: id)?.statusCode == nil {
      await Task.yield()
    }
    return id
  }

  @Test
  func `a created rule goes live, persists, and is remembered as the agent's`() async throws {
    let harness = try makeHarness()

    let created = try await harness.control.createRule(
      .breakpoint(BreakpointRule(name: "Pause orders", matchPattern: "*orders*")),
      client: client,
    )

    #expect(harness.appState.coordinator.breakpointEngine.rules.map(\.id) == [created.id])
    #expect(try harness.persistence.reloadBreakpointRules(forSpace: Space.defaultID).map(\.id) == [created.id])
    let tree = harness.appState.ruleTree
    let agentFolder = try #require(tree.agentFolderID)
    #expect(tree.folder(agentFolder)?.name == "Agent changes")
    #expect(tree.items(in: agentFolder) == [.rule(created.id)])
    #expect(await harness.control.ruleInventory().agentRuleIDs == [created.id])
    let entry = try #require(harness.activity.entries.first)
    #expect(entry.client == "claude-code")
    #expect(entry.failure == nil)
    #expect(entry.action.contains("Pause orders"))
  }

  @Test
  func `a captured response becomes a Map Local rule with the agent's overrides`() async throws {
    let harness = try makeHarness()
    let id = try await capture(in: harness.appState, body: #"{"items":[1]}"#)

    let rule = try await harness.control.createMapLocalRule(
      fromTransaction: id,
      overrides: MapLocalOverrides(statusCode: 500, body: #"{"error":"boom"}"#),
      client: client,
    )

    #expect(rule.matchMode == .regex)
    #expect(rule.matchMethod == "GET")
    #expect(rule.matchPattern?.contains("items") == true)
    #expect(rule.statusCode == 500)
    #expect(rule.responseSource == .inlineBody)
    #expect(rule.responseBody == #"{"error":"boom"}"#)
    #expect(rule.responseContentType == "application/json")
    #expect(harness.appState.coordinator.mapLocalEngine.rules.map(\.id) == [rule.id])
    #expect(harness.appState.ruleTree.agentRuleIDs == [rule.id])
  }

  @Test
  func `without the captured body the mock keeps the captured response`() async throws {
    let harness = try makeHarness()
    let id = try await capture(in: harness.appState, status: 201, body: #"{"ok":true}"#)

    let rule = try await harness.control.createMapLocalRule(fromTransaction: id, overrides: .init(), client: client)

    #expect(rule.statusCode == 201)
    #expect(rule.responseBody == #"{"ok":true}"#)
  }

  @Test
  func `an agent's rule for a request that has one leaves the person's on`() async throws {
    let harness = try makeHarness()
    let id = try await capture(in: harness.appState, body: #"{"ok":true}"#)
    let request = try #require(harness.appState.coordinator.trafficStore.transaction(byId: id))
    let mine = MapLocalRule(replaying: request)
    #expect(await harness.appState.saveRule(.mapLocal(mine), isNew: true, inSpace: Space.defaultID) != nil)

    let created = try await harness.control.createMapLocalRule(fromTransaction: id, overrides: .init(), client: client)

    let rules = harness.appState.activeRules.mapLocal
    #expect(rules.map(\.id) == [mine.id, created.id])
    #expect(rules.map(\.isEnabled) == [true, true])
  }

  @Test
  func `an unknown transaction is refused`() async throws {
    let harness = try makeHarness()

    await #expect(throws: ControlFailure.self) {
      try await harness.control.createMapLocalRule(fromTransaction: UUID(), overrides: .init(), client: client)
    }
  }

  @Test
  func `viewers of a shared Space can't change it`() async throws {
    let harness = try makeHarness(spaceAccess: SpaceAccessClient(access: { _ in .viewer }, requestRefresh: { _ in }))

    await #expect(throws: ControlFailure.self) {
      try await harness.control.createRule(.breakpoint(BreakpointRule(name: "Pause")), client: client)
    }
    #expect(harness.appState.coordinator.breakpointEngine.rules.isEmpty)
    #expect(await harness.control.ruleInventory().canEdit == false)
    #expect(harness.activity.entries.first?.failure != nil)
  }

  @Test
  func `rules can be switched, deleted and breakpoints armed`() async throws {
    let harness = try makeHarness()
    let created = try await harness.control.createRule(
      .rewrite(RewriteRule(name: "Header", actions: [RewriteAction(type: .addHeader, headerName: "A", headerValue: "1")])),
      client: client,
    )

    let disabled = try await harness.control.setRuleEnabled(id: created.id, enabled: false, client: client)
    #expect(!disabled.isEnabled)
    #expect(harness.appState.coordinator.rewriteEngine.rules.first?.isEnabled == false)

    try await harness.control.setBreakpointsArmed(true, client: client)
    #expect(harness.appState.coordinator.breakpointEngine.isArmed)

    _ = try await harness.control.deleteRule(id: created.id, client: client)
    #expect(harness.appState.coordinator.rewriteEngine.rules.isEmpty)
    #expect(harness.appState.ruleTree.agentRuleIDs.isEmpty)
  }

  @Test
  func `turning off agent rules leaves people's rules alone`() async throws {
    let harness = try makeHarness()
    let mine = BreakpointRule(name: "Mine")
    await harness.appState.replaceBreakpointRules([mine], forSpace: Space.defaultID)
    let agents = try await harness.control.createRule(.breakpoint(BreakpointRule(name: "Agent's")), client: client)

    let count = await harness.appState.turnOffAgentFolders()

    #expect(count == 1)
    let engine = harness.appState.coordinator.breakpointEngine
    #expect(engine.inactiveRuleIDs == [agents.id])
    let allOwnSwitchesOn = engine.rules.allSatisfy(\.isEnabled)
    #expect(allOwnSwitchesOn)
  }

  @Test
  func `every rule an agent creates goes into one Agent changes folder`() async throws {
    let harness = try makeHarness()

    let first = try await harness.control.createRule(.breakpoint(BreakpointRule(name: "One")), client: client)
    let second = try await harness.control.createRule(.breakpoint(BreakpointRule(name: "Two")), client: client)

    let tree = harness.appState.ruleTree
    #expect(tree.folderIDs.count == 1)
    #expect(tree.items(in: tree.agentFolderID) == [.rule(first.id), .rule(second.id)])
  }

  @Test
  func `the Agent changes folder stays where it is and keeps its name`() async throws {
    let harness = try makeHarness()
    _ = try await harness.control.createRule(.breakpoint(BreakpointRule(name: "One")), client: client)
    let agentFolder = try #require(harness.appState.ruleTree.agentFolderID)
    #expect(await harness.appState.createRuleFolder(id: UUID(), name: "Mine", parentFolderID: nil))

    #expect(await harness.appState.renameRuleFolder(id: agentFolder, name: "Renamed") == false)
    #expect(await harness.appState.moveRuleTreeItem(.folder(agentFolder), toFolder: nil, at: 1) == false)
    #expect(harness.appState.ruleTree.folder(agentFolder)?.name == "Agent changes")
    #expect(harness.appState.ruleTree.items(in: nil).first == .folder(agentFolder))
  }

  @Test
  func `rules recorded before folders move into the Agent changes folder once`() async throws {
    let harness = try makeHarness()
    let mine = BreakpointRule(name: "Mine")
    let agents = BreakpointRule(name: "Agent's")
    await harness.appState.replaceBreakpointRules([mine, agents], forSpace: Space.defaultID)
    let defaults = try #require(UserDefaults(suiteName: "lens.mcp.migration.\(UUID().uuidString)"))
    let legacy = MCPAgentRules(defaults: defaults)
    legacy.record(agents.id, kind: .breakpoint, spaceID: Space.defaultID, client: "claude-code")

    await harness.appState.migrateAgentRules(legacy)

    #expect(harness.appState.ruleTree.agentRuleIDs == [agents.id])
    #expect(legacy.entries.isEmpty)
  }

  @Test
  func `Control can be switched off from Settings`() async throws {
    let harness = try makeHarness(controlEnabled: false)

    #expect(await harness.control.isControlEnabled() == false)
  }

  @Test
  func `agents organize rules into folders through the same commands as the Rules page`() async throws {
    let harness = try makeHarness()
    let mine = RewriteRule(name: "Mine")
    await harness.appState.replaceRewriteRules([mine], forSpace: Space.defaultID)

    let folder = try await harness.control.createFolder(name: "Retries", parentID: nil, client: client)
    try await harness.control.moveItem(.rule(mine.id), toFolder: folder.id, index: nil, client: client)
    let off = try await harness.control.updateFolder(id: folder.id, name: nil, enabled: false, client: client)

    #expect(!off.isEnabled)
    #expect(harness.appState.coordinator.rewriteEngine.inactiveRuleIDs == [mine.id])
    let inventory = await harness.control.ruleInventory()
    #expect(inventory.folders.map(\.name) == ["Retries"])
    #expect(inventory.ruleFolderIDs[mine.id] == folder.id)

    let deleted = try await harness.control.deleteFolder(id: folder.id, client: client)
    #expect(deleted.ruleCount == 1)
    #expect(harness.appState.coordinator.rewriteEngine.rules.isEmpty)
  }

  @Test
  func `viewers can't change folders`() async throws {
    let harness = try makeHarness(spaceAccess: SpaceAccessClient(access: { _ in .viewer }, requestRefresh: { _ in }))

    await #expect(throws: ControlFailure.self) {
      try await harness.control.createFolder(name: "Nope", parentID: nil, client: client)
    }
  }

  private let pro: RuleDevice = .init(simulator: TrafficSimulator(udid: "AAAA", name: "iPhone 17 Pro"))
  private let phone: RuleDevice = .init(address: "192.168.0.24")

  @Test
  func `a rule an agent makes for one simulator is only ever there for it`() async throws {
    let harness = try makeHarness()
    defer { ClientProcessResolver.shared.answersEveryLookup = false }
    let appState = harness.appState

    let created = try await harness.control.createRule(
      .breakpoint(BreakpointRule(name: "Pause orders", matchPattern: "*orders*")),
      devices: [pro],
      client: client,
    )
    let id = try await capture(in: appState, body: "{}")
    let mock = try await harness.control.createMapLocalRule(
      fromTransaction: id,
      overrides: MapLocalOverrides(statusCode: 500, devices: [phone]),
      client: client,
    )

    #expect(appState.coordinator.breakpointEngine.deviceTargets == RuleDeviceTargets([created.id: [pro.id], mock.id: [phone.id]]))
    #expect(await harness.control.ruleInventory().deviceLimits == [
      created.id: DeviceLimit(devices: [pro]),
      mock.id: DeviceLimit(devices: [phone]),
    ])
  }

  @Test
  func `an agent chooses the devices of a rule or a folder, and opens it to every one again`() async throws {
    let harness = try makeHarness()
    defer { ClientProcessResolver.shared.answersEveryLookup = false }
    let mine = RewriteRule(name: "Mine")
    await harness.appState.replaceRewriteRules([mine], forSpace: Space.defaultID)
    let folder = try await harness.control.createFolder(name: "Checkout", parentID: nil, devices: [pro], client: client)
    try await harness.control.moveItem(.rule(mine.id), toFolder: folder.id, index: nil, client: client)
    try await harness.control.setRuleDevices([phone], for: .rule(mine.id), client: client)

    #expect(await harness.control.ruleInventory().deviceLimits == [
      folder.id: DeviceLimit(devices: [pro]),
      mine.id: DeviceLimit(devices: [pro], folderID: folder.id),
    ])

    try await harness.control.setRuleDevices(nil, for: .folder(folder.id), client: client)
    #expect(await harness.control.ruleInventory().deviceLimits == [mine.id: DeviceLimit(devices: [phone])])
    try await harness.control.setRuleDevices(nil, for: .rule(mine.id), client: client)
    #expect(await harness.control.ruleInventory().deviceLimits.isEmpty)
    #expect(harness.activity.entries.first?.action == "Choose the devices of rule \(mine.id.uuidString)")

    await #expect(throws: ControlFailure.self) {
      try await harness.control.setRuleDevices([pro], for: .rule(UUID()), client: client)
    }
  }

  @Test
  func `viewers can't choose devices, and a rule that wasn't saved leaves none behind`() async throws {
    let harness = try makeHarness(spaceAccess: SpaceAccessClient(access: { _ in .viewer }, requestRefresh: { _ in }))

    await #expect(throws: ControlFailure.self) {
      try await harness.control.createRule(.breakpoint(BreakpointRule(name: "Pause")), devices: [pro], client: client)
    }
    await #expect(throws: ControlFailure.self) {
      try await harness.control.createFolder(name: "Nope", parentID: nil, devices: [pro], client: client)
    }
    #expect(await harness.control.ruleInventory().deviceLimits.isEmpty)
  }

  @Test
  func `viewers choose the devices of a rule that is limited already, and nothing else`() async throws {
    let harness = try makeHarness(spaceAccess: SpaceAccessClient(access: { _ in .viewer }, requestRefresh: { _ in }))
    let limited = BreakpointRule(name: "Limited")
    let open = BreakpointRule(name: "Open")
    _ = try harness.persistence.replaceBreakpointRules([limited, open], forSpace: Space.defaultID)
    try harness.persistence.setRuleDevices([], for: .rule(limited.id), inSpace: Space.defaultID)
    harness.appState.reloadWorkspaceAfterSync()

    try await harness.control.setRuleDevices([pro], for: .rule(limited.id), client: client)

    #expect(await harness.control.ruleInventory().deviceLimits == [limited.id: DeviceLimit(devices: [pro])])
    await #expect(throws: ControlFailure.self) {
      try await harness.control.setRuleDevices(nil, for: .rule(limited.id), client: client)
    }
    await #expect(throws: ControlFailure.self) {
      try await harness.control.setRuleDevices([pro], for: .rule(open.id), client: client)
    }
    #expect(await harness.control.ruleInventory().deviceLimits == [limited.id: DeviceLimit(devices: [pro])])
  }

  @MainActor
  private final class DuringSync {
    var action: (() async -> Void)?

    func run() async {
      let action = action
      self.action = nil
      await action?()
    }
  }

  private func makeSharedHarness(_ duringSync: DuringSync) throws -> Harness {
    try makeHarness(spaceAccess: SpaceAccessClient(
      access: { _ in .editor },
      requestRefresh: { _ in },
      workspaceMutationSettlement: { _ in
        await duringSync.run()
        return .synchronized(.editor)
      },
    ))
  }

  @Test
  func `a rule that comes while an agent's rule gets its devices stays`() async throws {
    let duringSync = DuringSync()
    let harness = try makeSharedHarness(duringSync)
    let theirs = BreakpointRule(name: "Theirs")
    duringSync.action = {
      await harness.appState.replaceBreakpointRules([theirs], forSpace: Space.defaultID)
    }

    let created = try await harness.control.createRule(
      .breakpoint(BreakpointRule(name: "Agent's")),
      devices: [pro],
      client: client,
    )

    #expect(Set(harness.persistence.loadBreakpointRules(forSpace: Space.defaultID).map(\.id)) == [theirs.id, created.id])
  }

  @Test
  func `switching Spaces while an agent's rule gets its devices leaves both Spaces' rules alone`() async throws {
    let duringSync = DuringSync()
    let harness = try makeSharedHarness(duringSync)
    let mine = BreakpointRule(name: "Mine")
    let theirs = BreakpointRule(name: "Theirs")
    let other = UUID()
    harness.persistence.saveSpace(Space(id: other, name: "Other", sortOrder: 1))
    _ = try harness.persistence.replaceBreakpointRules([mine], forSpace: Space.defaultID)
    _ = try harness.persistence.replaceBreakpointRules([theirs], forSpace: other)
    harness.appState.reloadWorkspaceAfterSync()
    duringSync.action = { harness.appState.switchSpace(to: other) }

    await #expect(throws: ControlFailure.self) {
      try await harness.control.createRule(
        .breakpoint(BreakpointRule(name: "Agent's")),
        devices: [pro],
        client: client,
      )
    }

    try #require(harness.appState.activeSpaceId == other)
    #expect(harness.persistence.loadBreakpointRules(forSpace: Space.defaultID).map(\.id) == [mine.id])
    #expect(harness.persistence.loadBreakpointRules(forSpace: other).map(\.id) == [theirs.id])
  }

  @Test
  func `agents creating rules at the same time share one Agent changes folder`() async throws {
    let harness = try makeHarness()

    async let first = harness.control.createRule(.breakpoint(BreakpointRule(name: "One")), client: client)
    async let second = harness.control.createRule(.rewrite(RewriteRule(name: "Two")), client: client)
    let created = try await [first.id, second.id]

    let tree = harness.appState.ruleTree
    #expect(tree.folderIDs.count == 1)
    #expect(tree.agentRuleIDs == Set(created))
  }

  @Test
  func `records whose rules couldn't move stay for the next launch`() async throws {
    let harness = try makeHarness()
    let agents = BreakpointRule(name: "Agent's")
    await harness.appState.replaceBreakpointRules([agents], forSpace: Space.defaultID)
    let defaults = try #require(UserDefaults(suiteName: "lens.mcp.migration.\(UUID().uuidString)"))
    let legacy = MCPAgentRules(defaults: defaults)
    let gone = UUID()
    legacy.record(gone, kind: .breakpoint, spaceID: Space.defaultID, client: "claude-code")
    legacy.record(agents.id, kind: .breakpoint, spaceID: Space.defaultID, client: "claude-code")
    let elsewhere = UUID()
    legacy.record(UUID(), kind: .rewrite, spaceID: elsewhere, client: "claude-code")

    await harness.appState.migrateAgentRules(legacy)

    #expect(harness.appState.ruleTree.agentRuleIDs == [agents.id])
    #expect(legacy.entries.isEmpty)
  }

  @Test
  func `an agent's breakpoint stays the agent's after switching Spaces`() async throws {
    let harness = try makeHarness()
    let agents = try await harness.control.createRule(.breakpoint(BreakpointRule(name: "Agent's")), client: client)
    let other = UUID()
    harness.persistence.saveSpace(Space(id: other, name: "Other", sortOrder: 1))
    harness.appState.reloadWorkspaceAfterSync()
    harness.appState.switchSpace(to: other)

    try #require(harness.appState.activeSpaceId == other)
    #expect(harness.appState.isAgentRule(agents.id))
  }
}
