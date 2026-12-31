import Dependencies
import Foundation
import LensCoreKit
import LensDatabase
import LensFoundation
import LensMCPProtocol
import LensMCPServer
import LensPersistence
import ProxyEngine
import RulesClient
import SpaceAccessClient
import SpacesFeature
import SQLiteData
import TrafficFeature
import WorkspaceStoreClient

@MainActor
final class MCPRuleControl: LensControlProvider {
  private(set) weak var appState: AppState?
  private let activity: MCPActivityLog
  let networkApproval: MCPNetworkApproval
  private let controlEnabled: @MainActor () -> Bool
  private let fullToolSetEnabled: @MainActor () -> Bool
  private let send: (@MainActor (ReplayRequest) async -> String?)?
  private let injectedDatabase: (any DatabaseWriter)?

  init(
    appState: AppState,
    activity: MCPActivityLog,
    networkApproval: MCPNetworkApproval,
    isControlEnabled: @escaping @MainActor () -> Bool,
    isFullToolSetEnabled: @escaping @MainActor () -> Bool = { false },
    send: (@MainActor (ReplayRequest) async -> String?)? = nil,
    database: (any DatabaseWriter)? = nil,
  ) {
    self.appState = appState
    self.activity = activity
    self.networkApproval = networkApproval
    controlEnabled = isControlEnabled
    fullToolSetEnabled = isFullToolSetEnabled
    self.send = send
    injectedDatabase = database
  }

  var database: any DatabaseWriter {
    if let injectedDatabase {
      return injectedDatabase
    }
    @Dependency(\.defaultDatabase) var database
    return database
  }

  var workspaceStore: WorkspaceStoreClient {
    if injectedDatabase == nil, let persistence = appState?.persistence {
      return .routed(database: persistence.database, route: persistence.route)
    }
    return .writing(to: database)
  }

  func isControlEnabled() async -> Bool {
    controlEnabled()
  }

  func isFullToolSetEnabled() async -> Bool {
    fullToolSetEnabled()
  }

  func ruleInventory() async -> RuleInventory {
    guard let appState else {
      return RuleInventory(spaceName: "", canEdit: false, breakpointsArmed: false)
    }
    let isArmed = await appState.core.currentBreakpointQueue().isArmed
    let matchCounts = await appState.core.currentMapLocalMatchCounts()
    let spaceID = appState.activeSpaceId
    let rules = appState.activeRules
    let folders = appState.ruleTree.folderInventory
    return RuleInventory(
      spaceName: appState.activeSpace?.name ?? "Space",
      canEdit: appState.spaceAccess(for: spaceID).canPersistWorkspaceChanges,
      breakpointsArmed: isArmed,
      breakpoints: rules.breakpoints,
      mapLocal: rules.mapLocal,
      rewrite: rules.rewrite,
      agentRuleIDs: appState.ruleTree.agentRuleIDs,
      inactiveRuleIDs: rules.inactiveIDs,
      folders: folders.folders,
      ruleFolderIDs: folders.ruleFolderIDs,
      mapLocalMatchCounts: matchCounts,
      deviceLimits: appState.ruleTree.deviceLimits,
    )
  }

  func createRule(_ rule: AnyRule, devices: [RuleDevice]?, client: ClientIdentity?) async throws(ControlFailure)
    -> AnyRule {
    try await perform("Create \(Self.label(rule)) rule “\(rule.name)”", client: client) { appState throws(ControlFailure) in
      try self.requireEditable(appState)
      let space = appState.activeSpaceId
      try await self.chooseDevices(devices, ahead: rule.id, inSpace: space, in: appState)
      do throws(ControlFailure) {
        guard appState.activeSpaceId == space else { throw ControlFailure("The active Space changed. Try again.") }
        var lists = RuleLists(appState)
        lists.append(rule)
        try await self.save(lists, kind: rule, in: appState)
      } catch {
        await self.forgetDevices(devices, of: rule.id, inSpace: space, in: appState)
        throw error
      }
      guard await appState.moveIntoAgentFolder(rule.id) else { throw Self.agentFolderFailure(rule.name, appState) }
      return rule
    }
  }

  func createMapLocalRule(
    fromTransaction id: UUID,
    overrides: MapLocalOverrides,
    client: ClientIdentity?,
  ) async throws(ControlFailure) -> MapLocalRule {
    try await createMapLocalRule(fromTransaction: id, overrides: overrides, client: client, approvedByPerson: false)
  }

  func createApprovedMapLocalRule(
    fromTransaction id: UUID,
    overrides: MapLocalOverrides,
    client: ClientIdentity?,
  ) async throws(ControlFailure) -> MapLocalRule {
    try await createMapLocalRule(fromTransaction: id, overrides: overrides, client: client, approvedByPerson: true)
  }

  private func createMapLocalRule(
    fromTransaction id: UUID,
    overrides: MapLocalOverrides,
    client: ClientIdentity?,
    approvedByPerson: Bool,
  ) async throws(ControlFailure) -> MapLocalRule {
    try await perform("Create Map Local rule from a captured response", client: client) { appState throws(ControlFailure) in
      try self.requireEditable(appState)
      let space = appState.activeSpaceId
      guard let bodies = await appState.core.bodies(for: id) else {
        throw ControlFailure(
          "No captured transaction has id \(id.uuidString). It may have been cleared; call list_transactions again."
        )
      }
      guard appState.activeSpaceId == space else { throw ControlFailure("The active Space changed. Try again.") }
      try self.requireEditable(appState)
      let rule = try MapLocalRule(replaying: HttpTransaction(copying: bodies), with: overrides)
      try await self.chooseDevices(overrides.devices, ahead: rule.id, inSpace: space, in: appState)
      let saved = await appState.saveRule(.mapLocal(rule), isNew: true, inSpace: space, switchesRivalsOff: false)
      guard saved != nil else {
        let failure = Self.saveFailure(appState)
        await self.forgetDevices(overrides.devices, of: rule.id, inSpace: space, in: appState)
        throw failure
      }
      guard await appState.moveIntoAgentFolder(rule.id, inSpace: space, approvedByPerson: approvedByPerson)
      else { throw Self.agentFolderFailure(rule.name, appState) }
      return rule
    }
  }

  func setRuleEnabled(id: UUID, enabled: Bool, client: ClientIdentity?) async throws(ControlFailure) -> AnyRule {
    try await perform(
      "\(enabled ? "Turn on" : "Turn off") rule \(ruleLabel(id))",
      client: client,
    ) { appState throws(ControlFailure) in
      var lists = RuleLists(appState)
      guard let rule = lists.rule(id: id) else { throw Self.unknownRule(id) }
      try self.requireEditable(appState)
      let updated = lists.setEnabled(enabled, id: id)
      try await self.save(lists, kind: rule, in: appState)
      return updated ?? rule
    }
  }

  func deleteRule(id: UUID, client: ClientIdentity?) async throws(ControlFailure) -> AnyRule {
    try await perform("Delete rule \(ruleLabel(id))", client: client) { appState throws(ControlFailure) in
      var lists = RuleLists(appState)
      guard let rule = lists.remove(id: id) else { throw Self.unknownRule(id) }
      try self.requireEditable(appState)
      try await self.save(lists, kind: rule, in: appState)
      return rule
    }
  }

  func setBreakpointsArmed(_ armed: Bool, client: ClientIdentity?) async throws(ControlFailure) {
    try await perform(armed ? "Arm breakpoints" : "Disarm breakpoints", client: client) { appState throws(ControlFailure) in
      appState.core.setBreakpointsArmed(armed)
    }
  }

  private func ruleLabel(_ id: UUID) -> String {
    appState.flatMap { RuleLists($0).rule(id: id) }.map { "“\($0.name)”" } ?? id.uuidString
  }

  func pausedBreakpoints() async -> [PausedBreakpoint] {
    guard let appState else { return [] }
    return await appState.core.currentBreakpointQueue().interceptions
      .sorted { $0.createdAt < $1.createdAt }
      .map { interception in
        PausedBreakpoint(
          interception: interception,
          autoResumeAt: appState.isAgentRule(interception.matchedRule.id)
            ? interception.createdAt.addingTimeInterval(MCPBreakpointWatchdog.agentBreakpointTimeout)
            : nil,
        )
      }
  }

  func resolveBreakpoint(_ decision: BreakpointDecision, client: ClientIdentity?) async throws(ControlFailure) {
    let paused = await appState?.core.currentBreakpointQueue().interceptions
      .first { $0.id == decision.interceptionID }
    let target = paused.map { "\($0.phase == .response ? "response" : "request") \($0.method) \($0.url)" }
      ?? "breakpoint \(decision.interceptionID.uuidString)"
    let verb =
      switch decision {
      case .resumeOriginal: "Forward"
      case .resume: "Forward edited"
      case .drop: "Drop"
      }
    try await perform("\(verb) paused \(target)", client: client) { appState throws(ControlFailure) in
      let core = appState.core
      guard paused != nil else {
        throw ControlFailure(
          "No breakpoint with id \(decision.interceptionID.uuidString) is paused anymore. Call list_paused."
        )
      }
      switch decision {
      case let .resumeOriginal(id):
        core.resumeInterceptionUnchanged(id)
      case let .resume(edited):
        core.resumeInterception(edited.id, with: edited)
      case let .drop(id):
        core.dropInterception(id)
      }
    }
  }

  func replay(_ request: ReplayRequest, client: ClientIdentity?) async throws(ControlFailure) -> ReplayOutcome {
    let host = request.url.host() ?? ""
    var components = URLComponents(url: request.url, resolvingAgainstBaseURL: false)
    components?.query = nil
    let target = "\(request.method) \(components?.string ?? request.url.absoluteString)"
    let verb = request.sourceTransactionID == nil ? "Send" : "Replay"
    return try await perform("\(verb) \(target)", client: client) { appState throws(ControlFailure) in
      guard appState.isProxyRunning else {
        throw ControlFailure("Lens's proxy isn't running. Ask the user to start it in Lens, then try again.")
      }
      let approval = try await self.networkApproval.authorize(.init(
        client: Self.name(client),
        host: host,
        request: target,
        appliesRules: request.appliesRules,
        environment: WorkspaceStoreClient.askingEnvironment(
          request.environmentID,
          method: request.method,
          database: self.database,
        ),
      ))
      let base = self.send ?? ReplaySend.sender(through: appState.core)
      let refreshed = SavedRequestRefresh.Result()
      var sender = base
      if let plan = await SavedRequestRefresh.plan(for: request, database: self.database) {
        sender = SavedRequestRefresh.sender(
          plan: plan,
          inSpace: appState.activeSpaceId,
          core: appState.core,
          database: self.database,
          store: self.workspaceStore,
          result: refreshed,
          base: base,
          approve: { host, target in
            let answer = try? await self.networkApproval.authorize(.init(
              client: Self.name(client),
              host: host,
              request: target,
              appliesRules: request.appliesRules,
            ))
            return answer != nil
          },
        )
      }
      let completed = try await ReplaySend.run(request, sender: sender)
      let savedVariables = await SavedRequestVariables.capture(
        after: refreshed.resent ?? request,
        completed: completed,
        inSpace: appState.activeSpaceId,
        core: appState.core,
        database: self.database,
        store: self.workspaceStore,
      )
      return ReplayOutcome(
        approval: approval,
        completed: completed,
        savedVariables: savedVariables,
        refresh: refreshed.refresh,
      )
    }
  }

  func fillingVariables(in request: SavedRequestRecord, environmentID: UUID?) async -> SavedRequestRecord {
    guard let appState else { return request }
    return await SavedRequestVariables.fill(
      request,
      inSpace: appState.activeSpaceId,
      environment: environmentID,
      database: database,
    )
  }

  func perform<T>(
    _ action: String,
    client: ClientIdentity?,
    _ change: (AppState) async throws(ControlFailure) -> T,
  ) async throws(ControlFailure) -> T {
    guard let appState else { throw ControlFailure("Lens is not ready. Try again in a moment.") }
    do {
      let value = try await change(appState)
      activity.record(client: Self.name(client), action: action)
      return value
    } catch {
      activity.record(client: Self.name(client), action: action, failure: error.message)
      throw error
    }
  }

  private func requireEditable(_ appState: AppState) throws(ControlFailure) {
    guard appState.spaceAccess(for: appState.activeSpaceId).canPersistWorkspaceChanges else {
      throw ControlFailure(
        "The Space “\(appState.activeSpace?.name ?? "Space")” is read-only for you, so Lens can't change its rules."
      )
    }
  }

  private func save(_ lists: RuleLists, kind rule: AnyRule, in appState: AppState) async throws(ControlFailure) {
    let spaceID = appState.activeSpaceId
    let saved =
      switch rule {
      case .breakpoint: await appState.replaceBreakpointRules(lists.breakpoints, forSpace: spaceID)
      case .mapLocal: await appState.replaceMapLocalRules(lists.mapLocal, forSpace: spaceID)
      case .rewrite: await appState.replaceRewriteRules(lists.rewrite, forSpace: spaceID)
      }
    guard saved else { throw Self.saveFailure(appState) }
  }

  private func chooseDevices(
    _ devices: [RuleDevice]?,
    ahead ruleID: UUID,
    inSpace space: UUID,
    in appState: AppState,
  ) async throws(ControlFailure) {
    guard let devices else { return }
    guard await appState.changeRuleTree(.setDevices(devices, for: .rule(ruleID)), inSpace: space) else {
      throw Self.saveFailure(appState)
    }
  }

  private func forgetDevices(
    _ devices: [RuleDevice]?,
    of ruleID: UUID,
    inSpace space: UUID,
    in appState: AppState,
  ) async {
    guard devices != nil else { return }
    _ = await appState.changeRuleTree(.setDevices(nil, for: .rule(ruleID)), inSpace: space)
  }

  private static func agentFolderFailure(_ name: String, _ appState: AppState) -> ControlFailure {
    let reason = appState.workspaceMutationNotice?.englishMessage ?? "Lens couldn't change the Rules folders."
    return ControlFailure(
      "Lens saved “\(name)” but couldn't put it in the Agent changes folder (\(reason)). It is live at the top of "
        + "the Rules list and isn't marked as yours; delete it with delete_rule if you don't want it."
    )
  }

  private static func saveFailure(_ appState: AppState) -> ControlFailure {
    ControlFailure(
      appState.workspaceMutationNotice?.englishMessage ?? "Lens couldn't save the change. Check Lens for details."
    )
  }

  private static func unknownRule(_ id: UUID) -> ControlFailure {
    ControlFailure("No rule in the active Space has id \(id.uuidString). Call list_rules for current ids.")
  }

  static func name(_ client: ClientIdentity?) -> String {
    client?.displayName ?? "AI client"
  }

  private static func label(_ rule: AnyRule) -> String {
    rule.kindLabel
  }
}

extension RuleLists {
  @MainActor
  init(_ appState: AppState) {
    self.init(
      breakpoints: appState.activeRules.breakpoints,
      mapLocal: appState.activeRules.mapLocal,
      rewrite: appState.activeRules.rewrite,
    )
  }
}
