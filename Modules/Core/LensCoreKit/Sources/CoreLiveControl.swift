import Foundation
import LensDatabase
import LensFoundation
import LensMCPProtocol
import LensMCPServer
import LensPersistence
import ProxyEngine
import SpaceAccessClient
import SQLiteData
import WorkspaceStoreClient

public struct MCPSwitches: Sendable {
  public var isEnabled: @Sendable () -> Bool
  public var allowsControl: @Sendable () -> Bool
  public var offersFullTools: @Sendable () -> Bool

  public init(
    isEnabled: @escaping @Sendable () -> Bool,
    allowsControl: @escaping @Sendable () -> Bool,
    offersFullTools: @escaping @Sendable () -> Bool,
  ) {
    self.isEnabled = isEnabled
    self.allowsControl = allowsControl
    self.offersFullTools = offersFullTools
  }

  public static let live: MCPSwitches = .init(
    isEnabled: { LensPreferences.isMCPEnabled() },
    allowsControl: { LensPreferences.bool(LensPreferences.mcpAllowControlKey, default: false) },
    offersFullTools: { LensPreferences.bool(LensPreferences.mcpFullToolsKey, default: false) },
  )
}

@MainActor
final class CoreLiveControl: LensControlProvider {
  private let coordinator: ProxyCoordinator
  private let activity: MCPActivityLog
  private let switches: MCPSwitches
  private let approval: MCPNetworkApproval
  private let configuration: @MainActor () -> ProxyConfiguration
  private let database: @MainActor () -> (any DatabaseWriter)?
  private let writes: @MainActor () async -> PersistenceManager?
  private let spaceAccess: CoreSpaceAccess?
  private var recorder: CaptureRecorder?

  init(
    coordinator: ProxyCoordinator,
    activity: MCPActivityLog,
    switches: MCPSwitches,
    approval: MCPNetworkApproval,
    configuration: @escaping @MainActor () -> ProxyConfiguration,
    database: @escaping @MainActor () -> (any DatabaseWriter)? = { nil },
    writes: @escaping @MainActor () async -> PersistenceManager? = { nil },
    spaceAccess: CoreSpaceAccess? = nil,
  ) {
    self.database = database
    self.writes = writes
    self.spaceAccess = spaceAccess
    self.coordinator = coordinator
    self.activity = activity
    self.switches = switches
    self.approval = approval
    self.configuration = configuration
  }

  func isControlEnabled() async -> Bool {
    switches.allowsControl()
  }

  func isFullToolSetEnabled() async -> Bool {
    switches.offersFullTools()
  }

  func startProxy(client: ClientIdentity?) async throws(ControlFailure) -> String {
    try await perform("Start the proxy", client: client) { () async throws(ControlFailure) in
      do {
        return try await self.coordinator.startProxy(with: self.configuration()).displayAddress
      } catch {
        throw ControlFailure("Lens couldn't start the proxy: \(englishDescription(of: error))")
      }
    }
  }

  func stopProxy(client: ClientIdentity?) async throws(ControlFailure) {
    try await perform("Stop the proxy", client: client) { () async throws(ControlFailure) in
      do {
        try await self.coordinator.stopProxy()
      } catch {
        throw ControlFailure("Lens couldn't stop the proxy: \(englishDescription(of: error))")
      }
    }
  }

  func setSystemProxy(_: Bool, client _: ClientIdentity?) async throws(ControlFailure) -> Bool {
    throw Self.needsApp
  }

  func setCapturePaused(_ paused: Bool, client: ClientIdentity?) async throws(ControlFailure) {
    try await perform(paused ? "Pause capture" : "Resume capture", client: client) { () async throws(ControlFailure) in
      self.coordinator.setCapturePaused(paused)
    }
  }

  func inspectedHosts() async -> [String] {
    coordinator.activeConfiguration?.inspectedHosts ?? configuration().inspectedHosts
  }

  func inspectHost(_: String, client _: ClientIdentity?) async throws(ControlFailure) -> [String] {
    throw Self.needsApp
  }

  func setBreakpointsArmed(_ armed: Bool, client: ClientIdentity?) async throws(ControlFailure) {
    try await perform(armed ? "Arm breakpoints" : "Disarm breakpoints", client: client) { () async throws(ControlFailure) in
      self.coordinator.setBreakpointsArmed(armed)
    }
  }

  func pausedBreakpoints() async -> [PausedBreakpoint] {
    coordinator.breakpointEngine.activeInterceptions
      .sorted { $0.createdAt < $1.createdAt }
      .map { interception in
        PausedBreakpoint(
          interception: interception,
          autoResumeAt: coordinator.agentRuleIDs.contains(interception.matchedRule.id)
            ? interception.createdAt.addingTimeInterval(MCPBreakpointWatchdog.agentBreakpointTimeout)
            : nil,
        )
      }
  }

  func resolveBreakpoint(_ decision: BreakpointDecision, client: ClientIdentity?) async throws(ControlFailure) {
    let paused = coordinator.breakpointEngine.activeInterceptions.first { $0.id == decision.interceptionID }
    let target = paused.map { "\($0.phase == .response ? "response" : "request") \($0.method) \($0.url)" }
      ?? "breakpoint \(decision.interceptionID.uuidString)"
    let verb =
      switch decision {
      case .resumeOriginal: "Forward"
      case .resume: "Forward edited"
      case .drop: "Drop"
      }
    try await perform("\(verb) paused \(target)", client: client) { () async throws(ControlFailure) in
      guard paused != nil else {
        throw ControlFailure(
          "No breakpoint with id \(decision.interceptionID.uuidString) is paused anymore. Call list_paused."
        )
      }
      switch decision {
      case let .resumeOriginal(id):
        self.coordinator.resumeInterceptionUnchanged(id)
      case let .resume(edited):
        self.coordinator.resumeInterception(edited.id, with: edited)
      case let .drop(id):
        self.coordinator.dropInterception(id)
      }
    }
  }

  func replay(_ request: ReplayRequest, client: ClientIdentity?) async throws(ControlFailure) -> ReplayOutcome {
    let host = request.url.host() ?? ""
    var components = URLComponents(url: request.url, resolvingAgainstBaseURL: false)
    components?.query = nil
    let target = "\(request.method) \(components?.string ?? request.url.absoluteString)"
    let verb = request.sourceTransactionID == nil ? "Send" : "Replay"
    return try await perform("\(verb) \(target)", client: client) { () async throws(ControlFailure) in
      guard self.coordinator.boundEndpoint != nil else {
        throw ControlFailure("Lens's proxy isn't running. Call start_proxy, then try again.")
      }
      var environment: String?
      if let database = self.database() {
        environment = await WorkspaceStoreClient.askingEnvironment(
          request.environmentID,
          method: request.method,
          database: database,
        )
      }
      let approval = try await self.approval.authorize(.init(
        client: client?.displayName ?? "AI client",
        host: host,
        request: target,
        appliesRules: request.appliesRules,
        environment: environment,
      ))
      let base = ReplaySend.sender(through: self.coordinator)
      let refreshed = SavedRequestRefresh.Result()
      var sender = base
      if
        let database = self.database(),
        let plan = await SavedRequestRefresh.plan(for: request, database: database),
        let stores = await self.writes() {
        sender = SavedRequestRefresh.sender(
          plan: plan,
          inSpace: stores.loadActiveSpaceId(),
          core: self.coordinator,
          database: stores.database,
          store: .writing(to: stores.database),
          result: refreshed,
          base: base,
          approve: { host, target in
            let answer = try? await self.approval.authorize(.init(
              client: client?.displayName ?? "AI client",
              host: host,
              request: target,
              appliesRules: request.appliesRules,
            ))
            return answer != nil
          },
        )
      }
      let completed = try await ReplaySend.run(request, sender: sender)
      let sent = refreshed.resent ?? request
      var savedVariables = [String]()
      if
        completed,
        let database = self.database(),
        await SavedRequestVariables.hasRules(sent, database: database),
        let stores = await self.writes() {
        savedVariables = await SavedRequestVariables.capture(
          after: sent,
          completed: completed,
          inSpace: stores.loadActiveSpaceId(),
          core: self.coordinator,
          database: stores.database,
          store: .writing(to: stores.database),
        )
      }
      return ReplayOutcome(
        approval: approval,
        completed: completed,
        savedVariables: savedVariables,
        refresh: refreshed.refresh,
      )
    }
  }

  func fillingVariables(in request: SavedRequestRecord, environmentID: UUID?) async -> SavedRequestRecord {
    guard
      let database = database(),
      let spaceID = try? await database.read({ db in try Self.activeSpace(db).id })
    else { return request }
    return await SavedRequestVariables.fill(request, inSpace: spaceID, environment: environmentID, database: database)
  }

  private func perform<T>(
    _ action: String,
    client: ClientIdentity?,
    _ change: () async throws(ControlFailure) -> T,
  ) async throws(ControlFailure) -> T {
    let name = client?.displayName ?? "AI client"
    do {
      let value = try await change()
      activity.record(client: name, action: action)
      return value
    } catch {
      activity.record(client: name, action: action, failure: error.message)
      throw error
    }
  }

  private static let needsApp: ControlFailure = .init("This needs the Lens app, which isn't open. Open Lens, then try again.")

  private func access(to spaceID: UUID) async -> SpaceAccess {
    await spaceAccess?.access(spaceID) ?? .personal
  }

  private func requireEditable(
    _ spaceID: UUID,
    named spaceName: String,
    changing what: String,
  ) async throws(ControlFailure) -> SpaceAccess {
    let access = await access(to: spaceID)
    guard access.canPersistWorkspaceChanges else {
      throw ControlFailure("The Space “\(spaceName)” is read-only for you, so Lens can't change its \(what).")
    }
    return access
  }

  private func settleSharedChange(in spaceID: UUID, access: SpaceAccess) async throws(ControlFailure) {
    guard access.isShared, let spaceAccess else { return }
    guard case let .synchronized(now) = await spaceAccess.settle(spaceID), !now.canPersistWorkspaceChanges else { return }
    coordinator.rulesChanged(inSpace: spaceID)
    throw ControlFailure(
      now == .viewer
        ? "The shared Space became read-only for you, so the change wasn't kept."
        : "The shared Space is unavailable, so the change wasn't kept."
    )
  }

  private func spaceName(_ spaceID: UUID, in stores: PersistenceManager) -> String {
    stores.loadSpaces().first { $0.id == spaceID }?.name ?? "Space"
  }

  private nonisolated static func activeSpace(_ db: Database) throws -> (id: UUID, name: String) {
    let id = try ConfigurationRecord.find(1).fetchOne(db)?.activeSpaceId ?? Space.defaultID
    return try (id, SpaceRecord.find(id).fetchOne(db)?.name ?? "Space")
  }

  func ruleInventory() async -> RuleInventory {
    let isArmed = coordinator.breakpointEngine.isArmed
    let read = try? await database()?.read { db in
      let space = try Self.activeSpace(db)
      return try (space.name, RuleReads.activeRules(forSpace: space.id, db: db))
    }
    guard let (spaceName, rules) = read else {
      return RuleInventory(spaceName: "", canEdit: false, breakpointsArmed: isArmed)
    }
    let folders = rules.tree.folderInventory
    return await RuleInventory(
      spaceName: spaceName,
      canEdit: access(to: rules.spaceID).canPersistWorkspaceChanges,
      breakpointsArmed: isArmed,
      breakpoints: rules.breakpoints,
      mapLocal: rules.mapLocal,
      rewrite: rules.rewrite,
      agentRuleIDs: rules.tree.agentRuleIDs,
      inactiveRuleIDs: rules.tree.inactiveRuleIDs,
      folders: folders.folders,
      ruleFolderIDs: folders.ruleFolderIDs,
      mapLocalMatchCounts: coordinator.mapLocalEngine.matchCounts,
      deviceLimits: rules.tree.deviceLimits,
    )
  }

  func sessions() async -> SessionList {
    guard let database = database() else { return SessionList(spaceName: "") }
    let read = try? await database.read { db in try Self.activeSpace(db) }
    guard let space = read else { return SessionList(spaceName: "") }
    let runs = (try? CaptureStore(database: database).loadRuns(forSpace: space.id)) ?? []
    return SessionList(
      spaceName: space.name,
      recording: recording,
      sessions: runs.filter { $0.completedAt != nil }.map { SessionSummary($0) },
    )
  }

  private var recording: SessionSummary? {
    guard let recorder, let id = recorder.activeRunId else { return nil }
    return SessionSummary(
      id: id,
      name: recorder.activeMetadata.resolvedName,
      kind: .recording,
      startedAt: recorder.startedAt ?? .now,
      completedAt: nil,
      transactionCount: recorder.recordedTransactions.count,
      tags: recorder.activeMetadata.normalizedTags,
      environment: recorder.activeMetadata.normalizedEnvironment,
      device: recorder.activeMetadata.normalizedDeviceLabel,
      notes: recorder.activeMetadata.normalizedNotes,
    )
  }

  func endRecordingForApp() async {
    guard let recorder, recorder.isRecording else { return }
    let name = recorder.activeMetadata.resolvedName
    _ = await recorder.stop()
    activity.record(client: "Lens", action: "End the recording “\(name)”, saved as a session: Lens opened")
  }

  private func changeRules<T>(
    _ action: String,
    client: ClientIdentity?,
    devices: [RuleDevice]? = nil,
    _ change: (inout RuleLists) throws(ControlFailure) -> (T, AnyRule),
    then finish: (PersistenceManager, UUID) throws(ControlFailure) -> Void = { _, _ in },
  ) async throws(ControlFailure) -> T {
    try await perform(action, client: client) { () async throws(ControlFailure) in
      guard let stores = await self.writes() else { throw Self.needsApp }
      let spaceID = stores.loadActiveSpaceId()
      let access = try await self.requireEditable(spaceID, named: self.spaceName(spaceID, in: stores), changing: "rules")
      var lists = RuleLists(
        breakpoints: stores.loadBreakpointRules(forSpace: spaceID),
        mapLocal: stores.loadMapLocalRules(forSpace: spaceID),
        rewrite: stores.loadRewriteRules(forSpace: spaceID),
      )
      let (value, kind) = try change(&lists)
      do {
        if let devices {
          try stores.setRuleDevices(devices, for: .rule(kind.id), inSpace: spaceID)
        }
        switch kind {
        case .breakpoint: _ = try stores.replaceBreakpointRules(lists.breakpoints, forSpace: spaceID)
        case .mapLocal: _ = try stores.replaceMapLocalRules(lists.mapLocal, forSpace: spaceID)
        case .rewrite: _ = try stores.replaceRewriteRules(lists.rewrite, forSpace: spaceID)
        }
      } catch {
        if devices != nil {
          try? stores.setRuleDevices(nil, for: .rule(kind.id), inSpace: spaceID)
        }
        throw ControlFailure("Lens couldn't save the change: \(englishDescription(of: error))")
      }
      self.coordinator.rulesChanged(inSpace: spaceID)
      do throws(ControlFailure) {
        try finish(stores, spaceID)
      } catch {
        self.coordinator.rulesChanged(inSpace: spaceID)
        throw error
      }
      self.coordinator.rulesChanged(inSpace: spaceID)
      try await self.settleSharedChange(in: spaceID, access: access)
      return value
    }
  }

  private func ruleLabel(_ id: UUID) async -> String {
    let rules = try? await database()?.read { db in
      try RuleReads.activeRules(forSpace: Self.activeSpace(db).id, db: db)
    }
    let lists = rules.map { RuleLists(breakpoints: $0.breakpoints, mapLocal: $0.mapLocal, rewrite: $0.rewrite) }
    return lists?.rule(id: id).map { "“\($0.name)”" } ?? id.uuidString
  }

  private static func unknownRule(_ id: UUID) -> ControlFailure {
    ControlFailure("No rule in the active Space has id \(id.uuidString). Call list_rules for current ids.")
  }

  func createRule(_ rule: AnyRule, devices: [RuleDevice]?, client: ClientIdentity?) async throws(ControlFailure)
    -> AnyRule {
    try await add(rule, devices: devices, as: "Create \(rule.kindLabel) rule “\(rule.name)”", client: client)
    return rule
  }

  private func add(
    _ rule: AnyRule,
    devices: [RuleDevice]?,
    as action: String,
    client: ClientIdentity?,
  ) async throws(ControlFailure) {
    try await changeRules(action, client: client, devices: devices) { lists throws(ControlFailure) in
      lists.append(rule)
      return ((), rule)
    } then: { stores, spaceID throws(ControlFailure) in
      do {
        var tree = try stores.loadRuleTree(forSpace: spaceID)
        if tree.agentFolderID == nil {
          try stores.createRuleFolder(
            id: UUID(),
            name: RuleTree.agentFolderName,
            parentFolderID: nil,
            isAgentFolder: true,
            inSpace: spaceID,
          )
          tree = try stores.loadRuleTree(forSpace: spaceID)
        }
        guard let folderID = tree.agentFolderID else { throw CoreUnavailable() }
        let end = tree.items(in: folderID).count(where: { $0 != .rule(rule.id) })
        try stores.moveRuleTreeItem(.rule(rule.id), toFolder: folderID, at: end, inSpace: spaceID)
      } catch {
        throw ControlFailure(
          "Lens saved “\(rule.name)” but couldn't put it in the Agent changes folder (\(englishDescription(of: error))). "
            + "It is live at the top of the Rules list and isn't marked as yours; delete it with delete_rule if you "
            + "don't want it."
        )
      }
    }
  }

  func createMapLocalRule(
    fromTransaction id: UUID,
    overrides: MapLocalOverrides,
    client: ClientIdentity?,
  ) async throws(ControlFailure) -> MapLocalRule {
    let action = "Create Map Local rule from a captured response"
    let rule: MapLocalRule
    do throws(ControlFailure) {
      guard let bodies = await coordinator.bodies(for: id) else {
        throw ControlFailure(
          "No captured transaction has id \(id.uuidString). It may have been cleared; call list_transactions again."
        )
      }
      rule = try MapLocalRule(replaying: HttpTransaction(copying: bodies), with: overrides)
    } catch {
      activity.record(client: client?.displayName ?? "AI client", action: action, failure: error.message)
      throw error
    }
    try await add(.mapLocal(rule), devices: overrides.devices, as: action, client: client)
    return rule
  }

  func setRuleEnabled(id: UUID, enabled: Bool, client: ClientIdentity?) async throws(ControlFailure) -> AnyRule {
    try await changeRules(
      "\(enabled ? "Turn on" : "Turn off") rule \(ruleLabel(id))",
      client: client,
    ) { lists throws(ControlFailure) in
      guard let rule = lists.rule(id: id) else { throw Self.unknownRule(id) }
      let updated = lists.setEnabled(enabled, id: id) ?? rule
      return (updated, rule)
    }
  }

  func deleteRule(id: UUID, client: ClientIdentity?) async throws(ControlFailure) -> AnyRule {
    try await changeRules("Delete rule \(ruleLabel(id))", client: client) { lists throws(ControlFailure) in
      guard let rule = lists.remove(id: id) else { throw Self.unknownRule(id) }
      return (rule, rule)
    }
  }

  private func changeTree<T>(
    _ action: String,
    client: ClientIdentity?,
    rechosen: RuleTree.Item? = nil,
    _ change: (PersistenceManager, UUID, RuleTree) async throws -> T,
  ) async throws(ControlFailure) -> T {
    try await perform(action, client: client) { () async throws(ControlFailure) in
      guard let stores = await self.writes() else { throw Self.needsApp }
      let spaceID = stores.loadActiveSpaceId()
      let staysOnThisMac = rechosen.flatMap { try? stores.loadRuleTree(forSpace: spaceID).ownDevices(of: $0) } != nil
      var access: SpaceAccess?
      if !staysOnThisMac {
        access = try await self.requireEditable(spaceID, named: self.spaceName(spaceID, in: stores), changing: "folders")
      }
      let value: T
      do {
        value = try await change(stores, spaceID, stores.loadRuleTree(forSpace: spaceID))
      } catch let failure as ControlFailure {
        self.coordinator.rulesChanged(inSpace: spaceID)
        throw failure
      } catch {
        self.coordinator.rulesChanged(inSpace: spaceID)
        throw ControlFailure("Lens couldn't change the Rules folders: \(englishDescription(of: error))")
      }
      self.coordinator.rulesChanged(inSpace: spaceID)
      if let access {
        try await self.settleSharedChange(in: spaceID, access: access)
      }
      return value
    }
  }

  private func folderLabel(_ id: UUID) async -> String {
    let tree = try? await database()?.read { db in
      try RuleReads.activeRules(forSpace: Self.activeSpace(db).id, db: db).tree
    }
    return tree?.folder(id).map { "“\($0.name)”" } ?? id.uuidString
  }

  func setRuleDevices(_ devices: [RuleDevice]?, for item: RuleTreeRef, client: ClientIdentity?)
    async throws(ControlFailure) {
    let label =
      switch item {
      case let .folder(id): await "folder \(folderLabel(id))"
      case let .rule(id): await "rule \(ruleLabel(id))"
      }
    let treeItem: RuleTree.Item =
      switch item {
      case let .folder(id): .folder(id)
      case let .rule(id): .rule(id)
      }
    try await changeTree(
      "Choose the devices of \(label)",
      client: client,
      rechosen: devices == nil ? nil : treeItem,
    ) { stores, spaceID, tree in
      switch item {
      case let .folder(id): _ = try tree.folderInfo(id)
      case let .rule(id): guard tree.contains(treeItem) else { throw Self.unknownRule(id) }
      }
      try stores.setRuleDevices(devices, for: treeItem, inSpace: spaceID)
    }
  }

  func createFolder(
    name: String,
    parentID: UUID?,
    devices: [RuleDevice]?,
    client: ClientIdentity?,
  ) async throws(ControlFailure) -> RuleFolderInfo {
    try await changeTree("Create folder “\(name)”", client: client) { stores, spaceID, _ in
      let id = UUID()
      try stores.createRuleFolder(id: id, name: name, parentFolderID: parentID, isAgentFolder: false, inSpace: spaceID)
      if let devices {
        try stores.setRuleDevices(devices, for: .folder(id), inSpace: spaceID)
      }
      return try stores.loadRuleTree(forSpace: spaceID).folderInfo(id)
    }
  }

  func updateFolder(
    id: UUID,
    name: String?,
    enabled: Bool?,
    client: ClientIdentity?,
  ) async throws(ControlFailure) -> RuleFolderInfo {
    try await changeTree("Update folder \(folderLabel(id))", client: client) { stores, spaceID, tree in
      let folder = try tree.folderInfo(id)
      if let name, name != folder.name {
        try stores.renameRuleFolder(id: id, name: name, inSpace: spaceID)
      }
      if let enabled, enabled != folder.isEnabled {
        try stores.setRuleFolderEnabled(id: id, isEnabled: enabled, inSpace: spaceID)
      }
      return try stores.loadRuleTree(forSpace: spaceID).folderInfo(id)
    }
  }

  func moveItem(_ item: RuleTreeRef, toFolder folderID: UUID?, index: Int?, client: ClientIdentity?)
    async throws(ControlFailure) {
    let label =
      switch item {
      case let .rule(id): "rule \(id.uuidString)"
      case let .folder(id): "folder \(id.uuidString)"
      }
    try await changeTree("Move \(label)", client: client) { stores, spaceID, tree in
      let treeItem: RuleTree.Item =
        switch item {
        case let .rule(id): .rule(id)
        case let .folder(id): .folder(id)
        }
      let siblings = tree.items(in: folderID).count(where: { $0 != treeItem })
      try stores.moveRuleTreeItem(treeItem, toFolder: folderID, at: min(index ?? siblings, siblings), inSpace: spaceID)
    }
  }

  func deleteFolder(id: UUID, client: ClientIdentity?) async throws(ControlFailure) -> DeletedFolder {
    try await changeTree("Delete folder \(folderLabel(id))", client: client) { stores, spaceID, tree in
      let folder = try tree.folderInfo(id)
      let ruleCount = tree.ruleIDs(inFolder: id).count
      try stores.deleteRuleTreeItem(.folder(id), inSpace: spaceID)
      return DeletedFolder(folder: folder, ruleCount: ruleCount)
    }
  }

  func exportRules(folderID: UUID?) async throws(ControlFailure) -> LensRulesFile {
    let rules = try? await database()?.read { db in
      try RuleReads.activeRules(forSpace: Self.activeSpace(db).id, db: db)
    }
    guard let rules else { throw Self.needsApp }
    let file = LensRulesFile(
      tree: rules.tree,
      breakpoints: rules.breakpoints,
      mapLocal: rules.mapLocal,
      rewrite: rules.rewrite,
      folderID: folderID,
    )
    guard let file else {
      throw ControlFailure("No folder in the active Space has id \(folderID?.uuidString ?? ""). Call list_rules for current ids.")
    }
    return file
  }

  func importRules(_ file: LensRulesFile, name: String, client: ClientIdentity?) async throws(ControlFailure)
    -> ImportedRules {
    try await changeTree("Import \(file.ruleCount) rules from “\(name)”", client: client) { stores, spaceID, tree in
      var failure: (any Error)?
      func attempt(_ write: () throws -> Void) -> Bool {
        do {
          try write()
          return true
        } catch {
          failure = failure ?? error
          return false
        }
      }
      var agentFolder = tree.agentFolderID
      if agentFolder == nil {
        try stores.createRuleFolder(
          id: UUID(),
          name: RuleTree.agentFolderName,
          parentFolderID: nil,
          isAgentFolder: true,
          inSpace: spaceID,
        )
        agentFolder = try stores.loadRuleTree(forSpace: spaceID).agentFolderID
      }
      let steps = RuleImport(
        createFolder: { id, name, parent in
          attempt {
            try stores.createRuleFolder(id: id, name: name, parentFolderID: parent, isAgentFolder: false, inSpace: spaceID)
          }
        },
        setFolderEnabled: { id, isEnabled in
          attempt { try stores.setRuleFolderEnabled(id: id, isEnabled: isEnabled, inSpace: spaceID) }
        },
        rules: {
          RuleLists(
            breakpoints: stores.loadBreakpointRules(forSpace: spaceID),
            mapLocal: stores.loadMapLocalRules(forSpace: spaceID),
            rewrite: stores.loadRewriteRules(forSpace: spaceID),
          )
        },
        save: { lists, kinds in
          attempt {
            for kind in kinds {
              switch kind {
              case .breakpoint: _ = try stores.replaceBreakpointRules(lists.breakpoints, forSpace: spaceID)
              case .mapLocal: _ = try stores.replaceMapLocalRules(lists.mapLocal, forSpace: spaceID)
              case .rewrite: _ = try stores.replaceRewriteRules(lists.rewrite, forSpace: spaceID)
              }
            }
          }
        },
        itemCount: { (try? stores.loadRuleTree(forSpace: spaceID))?.items(in: $0).count ?? 0 },
        moveRule: { ruleID, folderID, index in
          attempt { try stores.moveRuleTreeItem(.rule(ruleID), toFolder: folderID, at: index, inSpace: spaceID) }
        },
        limitToDevices: { item in
          attempt { try stores.setRuleDevices([], for: item, inSpace: spaceID) }
        },
        placeRules: { placements in
          attempt { try stores.placeRules(placements, inSpace: spaceID) }
        },
      )
      guard let folderID = await steps.run(file, named: name, inFolder: agentFolder) else {
        throw failure ?? CoreUnavailable()
      }
      let localFiles = file.rules.compactMap { rule -> String? in
        guard case let .mapLocal(rule) = rule, rule.responseSource == .localFile else { return nil }
        return rule.name
      }
      return try ImportedRules(
        folder: stores.loadRuleTree(forSpace: spaceID).folderInfo(folderID),
        ruleCount: file.ruleCount,
        localFileRules: localFiles,
      )
    }
  }

  func sessionTransactions(id: UUID) async throws(ControlFailure) -> [TransactionSnapshot] {
    guard let database = database() else { throw Self.needsApp }
    let list = await sessions()
    guard list.sessions.contains(where: { $0.id == id }) else {
      throw ControlFailure(
        "No saved session with id \(id.uuidString) in the Space “\(list.spaceName)”. "
          + "Call list_sessions; a recording in progress is read from the live capture."
      )
    }
    do {
      return try CaptureStore(database: database).rebuiltTransactions(runId: id).map(TransactionSnapshot.init(copying:))
    } catch {
      throw ControlFailure("Lens couldn't read the session: \(englishDescription(of: error))")
    }
  }

  func startRecording(_ metadata: SessionMetadata, client: ClientIdentity?) async throws(ControlFailure)
    -> SessionSummary {
    try await perform("Start recording “\(metadata.name ?? "untitled")”", client: client) { () async throws(ControlFailure) in
      guard let stores = await self.writes() else { throw Self.needsApp }
      guard self.coordinator.boundEndpoint != nil else {
        throw ControlFailure("Lens's proxy isn't running, so nothing would be recorded. Call start_proxy first.")
      }
      let recorder = self.recorder ?? {
        let made = CaptureRecorder(captureStore: stores.captureStore)
        made.onRecordingChange = { [coordinator = self.coordinator] in coordinator.recordingStateChanged($0) }
        made.recoverDanglingRuns()
        self.recorder = made
        return made
      }()
      guard !recorder.isRecording else {
        throw ControlFailure("Lens is already recording. Call stop_recording first.")
      }
      let spaceID = stores.loadActiveSpaceId()
      let tree = try? stores.loadRuleTree(forSpace: spaceID)
      recorder.start(
        metadata: CaptureMetadata(metadata),
        spaceId: spaceID,
        ruleSnapshot: .applied(
          breakpoints: stores.loadBreakpointRules(forSpace: spaceID),
          mapLocal: stores.loadMapLocalRules(forSpace: spaceID),
          rewrite: stores.loadRewriteRules(forSpace: spaceID),
          inactiveIDs: tree?.inactiveRuleIDs ?? [],
          tree: tree,
          breakpointsArmed: self.coordinator.breakpointEngine.isArmed,
        ),
        events: self.coordinator.recordingEvents(),
      )
      guard let recording = self.recording else {
        throw ControlFailure("Lens couldn't start the recording.")
      }
      return recording
    }
  }

  func stopRecording(client: ClientIdentity?) async throws(ControlFailure) -> SessionSummary {
    try await perform("Stop recording", client: client) { () async throws(ControlFailure) in
      guard let recorder = self.recorder, let id = await recorder.stop() else {
        throw ControlFailure("Lens isn't recording.")
      }
      guard
        let database = self.database(),
        let run = try? CaptureStore(database: database).loadRuns().first(where: { $0.id == id })
      else {
        throw ControlFailure("The recording stopped, but Lens couldn't find the saved session.")
      }
      return SessionSummary(run)
    }
  }

  func saveSnapshot(
    _ metadata: SessionMetadata,
    transactionIDs: [UUID],
    client: ClientIdentity?,
  ) async throws(ControlFailure) -> SessionSummary {
    try await perform(
      "Save \(transactionIDs.count) transactions as “\(metadata.name ?? "untitled")”",
      client: client,
    ) { () async throws(ControlFailure) in
      guard let stores = await self.writes() else { throw Self.needsApp }
      var captured = [TrafficBodies]()
      for id in Set(transactionIDs) {
        if let bodies = await self.coordinator.bodies(for: id) {
          captured.append(bodies)
        }
      }
      let transactions = captured
        .sorted { $0.row.sequenceNumber < $1.row.sequenceNumber }
        .map(HttpTransaction.init(copying:))
      guard !transactions.isEmpty else {
        throw ControlFailure("Those transactions are no longer in the live capture.")
      }
      let spaceID = stores.loadActiveSpaceId()
      let tree = try? stores.loadRuleTree(forSpace: spaceID)
      let ruleSnapshot = CapturedRuleSet.applied(
        breakpoints: stores.loadBreakpointRules(forSpace: spaceID),
        mapLocal: stores.loadMapLocalRules(forSpace: spaceID),
        rewrite: stores.loadRewriteRules(forSpace: spaceID),
        inactiveIDs: tree?.inactiveRuleIDs ?? [],
        tree: tree,
        breakpointsArmed: self.coordinator.breakpointEngine.isArmed,
      )
      do {
        let saved = try stores.captureStore.saveCapture(
          metadata: CaptureMetadata(metadata),
          transactions: transactions,
          spaceId: spaceID,
          ruleSnapshot: ruleSnapshot,
        )
        guard let saved else { throw CoreUnavailable() }
        return SessionSummary(saved)
      } catch {
        throw ControlFailure("Lens couldn't save the session: \(englishDescription(of: error))")
      }
    }
  }

  func requestLibrary() async throws(ControlFailure) -> RequestLibrary {
    guard let database = database() else { throw Self.needsApp }
    do {
      var (spaceID, library) = try await database.read { db in
        let space = try Self.activeSpace(db)
        return try (
          space.id,
          RequestLibrary(
            spaceName: space.name,
            canEdit: false,
            collections: RequestLibraryReads.collections(inSpace: space.id, db: db),
            environments: RequestLibraryReads.environments(inSpace: space.id, db: db),
            activeEnvironmentID: RequestEnvironmentStore.selected(inSpace: space.id, db: db),
          ),
        )
      }
      library.canEdit = await access(to: spaceID).canPersistWorkspaceChanges
      return library
    } catch {
      throw ControlFailure("Lens couldn't read Collections: \(englishDescription(of: error))")
    }
  }

  private func changeCollections<T: Sendable>(
    _ action: String,
    client: ClientIdentity?,
    changing what: String = "Collections",
    _ write: @escaping @MainActor (CollectionWrites) async throws -> T,
  ) async throws(ControlFailure) -> T {
    try await perform(action, client: client) { () async throws(ControlFailure) in
      guard let stores = await self.writes() else { throw Self.needsApp }
      let spaceID = stores.loadActiveSpaceId()
      let access = try await self.requireEditable(
        spaceID,
        named: self.spaceName(spaceID, in: stores),
        changing: what,
      )
      let value: T
      do {
        value = try await write(CollectionWrites(
          spaceID: spaceID,
          store: .writing(to: stores.database),
          database: stores.database,
        ))
      } catch {
        throw CollectionWrites.failure(error)
      }
      try await self.settleSharedChange(in: spaceID, access: access)
      return value
    }
  }

  func saveCollection(id: UUID?, name: String, parentID: UUID?, client: ClientIdentity?)
    async throws(ControlFailure) -> RequestCollection {
    let action = id == nil ? "Create collection “\(name)”" : "Rename collection to “\(name)”"
    return try await changeCollections(action, client: client) { writes in
      try await writes.saveCollection(id: id, name: name, parentID: parentID)
    }
  }

  func setCollectionHeaders(id: UUID, headers: [OrderedHeader], client: ClientIdentity?) async throws(ControlFailure)
    -> RequestCollection {
    let name = await (try? requestLibrary())?.collection(id: id)?.name
    let action = headers.isEmpty ? "Remove shared headers from" : "Set shared headers of"
    return try await changeCollections("\(action) collection “\(name ?? id.uuidString)”", client: client) { writes in
      try await writes.setHeaders(headers, forCollection: id)
    }
  }

  func setCollectionAuth(id: UUID, auth: RequestAuth?, client: ClientIdentity?) async throws(ControlFailure)
    -> RequestCollection {
    let name = await (try? requestLibrary())?.collection(id: id)?.name
    let action = auth == nil ? "Remove the auth setting from" : "Set the auth of"
    return try await changeCollections("\(action) collection “\(name ?? id.uuidString)”", client: client) { writes in
      try await writes.setAuth(auth, forCollection: id)
    }
  }

  func setCollectionRefresh(id: UUID, requestID: UUID?, client: ClientIdentity?) async throws(ControlFailure)
    -> RequestCollection {
    let name = await (try? requestLibrary())?.collection(id: id)?.name
    let action = requestID == nil ? "Remove the refresh request from" : "Set the refresh request of"
    return try await changeCollections("\(action) collection “\(name ?? id.uuidString)”", client: client) { writes in
      try await writes.setRefresh(requestID, forCollection: id)
    }
  }

  func setCollectionLogin(id: UUID, requestID: UUID?, client: ClientIdentity?) async throws(ControlFailure)
    -> RequestCollection {
    let name = await (try? requestLibrary())?.collection(id: id)?.name
    let action = requestID == nil ? "Remove the login request from" : "Set the login request of"
    return try await changeCollections("\(action) collection “\(name ?? id.uuidString)”", client: client) { writes in
      try await writes.setLogin(requestID, forCollection: id)
    }
  }

  func moveCollectionItem(
    _ item: CollectionItemRef,
    toCollection collectionID: UUID?,
    index: Int?,
    client: ClientIdentity?,
  ) async throws(ControlFailure) {
    let library = try? await requestLibrary()
    let name: String? =
      switch item {
      case let .collection(id): library?.collection(id: id)?.name
      case let .request(id): library?.request(id: id)?.name
      }
    let target = collectionID.flatMap { library?.collection(id: $0)?.name }.map { "“\($0)”" } ?? "the top level"
    try await changeCollections("Move “\(name ?? "item")” to \(target)", client: client) { writes in
      try await writes.moveItem(item, toCollection: collectionID, index: index)
    }
  }

  func deleteCollection(id: UUID, client: ClientIdentity?) async throws(ControlFailure) -> DeletedCollection {
    let name = await (try? requestLibrary())?.collection(id: id)?.name
    return try await changeCollections("Delete collection “\(name ?? id.uuidString)”", client: client) { writes in
      try await writes.deleteCollection(id: id)
    }
  }

  func saveEnvironment(id: UUID?, name: String, client: ClientIdentity?) async throws(ControlFailure)
    -> RequestEnvironment {
    let action = id == nil ? "Create environment “\(name)”" : "Rename environment to “\(name)”"
    return try await changeCollections(action, client: client, changing: "environments") { writes in
      try await writes.saveEnvironment(id: id, name: name)
    }
  }

  func deleteEnvironment(id: UUID, client: ClientIdentity?) async throws(ControlFailure) -> DeletedEnvironment {
    let name = await (try? requestLibrary())?.environments.first { $0.id == id }?.name
    return try await changeCollections(
      "Delete environment “\(name ?? id.uuidString)”",
      client: client,
      changing: "environments",
    ) { writes in
      try await writes.deleteEnvironment(id: id)
    }
  }

  func saveRequest(_ request: SavedRequestRecord, client: ClientIdentity?) async throws(ControlFailure)
    -> SavedRequestRecord {
    _ = try CollectionWrites.headersData(of: request)
    return try await changeCollections("Save request “\(request.name)”", client: client) { writes in
      try await writes.saveRequest(request)
    }
  }

  func deleteRequest(id: UUID, client: ClientIdentity?) async throws(ControlFailure) -> SavedRequestRecord {
    let name = await (try? requestLibrary())?.request(id: id)?.name
    return try await changeCollections("Delete saved request “\(name ?? id.uuidString)”", client: client) { writes in
      try await writes.deleteRequest(id: id)
    }
  }
}
