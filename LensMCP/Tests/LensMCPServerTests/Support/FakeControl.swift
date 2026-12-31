import Foundation
import LensMCPProtocol
import LensMCPServer
import ProxyEngine

actor FakeControl: LensControlProvider {
  var enabled: Bool
  private(set) var inventory: RuleInventory
  var failure: ControlFailure?
  private(set) var clients: [ClientIdentity?] = []
  private(set) var mapLocalRequests: [(UUID, MapLocalOverrides)] = []
  private(set) var paused: [PausedBreakpoint] = []
  private(set) var decisions: [BreakpointDecision] = []
  private(set) var replays: [ReplayRequest] = []
  var replayOutcome: ReplayOutcome = .init(approval: .once, completed: true)
  var onReplay: (@Sendable (ReplayRequest) async -> Void)?

  var fullToolSet = true
  private(set) var proxyRunning = false
  private(set) var systemProxyOn = false
  private(set) var capturePaused = false
  var inspected: [String] = []
  var sessionList: SessionList = .init(spaceName: "Personal")
  var sessionTraffic: [UUID: [TransactionSnapshot]] = [:]
  private(set) var recordingMetadata: SessionMetadata?
  private(set) var savedSnapshots: [(SessionMetadata, [UUID])] = []
  var library: RequestLibrary = .init(spaceName: "Personal", canEdit: true)
  private(set) var savedCollections: [(id: UUID?, name: String, parentID: UUID?)] = []
  private(set) var collectionMoves: [(item: CollectionItemRef, collectionID: UUID?, index: Int?)] = []
  private(set) var savedRequests: [SavedRequestRecord] = []
  private(set) var deletedIDs: [UUID] = []
  private(set) var createdFolders: [(name: String, parentID: UUID?)] = []
  private(set) var folderUpdates: [(id: UUID, name: String?, enabled: Bool?)] = []
  private(set) var deviceChoices: [(item: RuleTreeRef, devices: [RuleDevice]?)] = []
  private(set) var moves: [(item: RuleTreeRef, folderID: UUID?, index: Int?)] = []
  private(set) var deletedFolders: [UUID] = []
  var exportFile: LensRulesFile = .init(items: [])
  private(set) var exportedFolderIDs: [UUID?] = []
  private(set) var imports: [(file: LensRulesFile, name: String)] = []
  var libraryFailure: ControlFailure?
  var saveRequestFailure: ControlFailure?
  var collectionHeadersFailure: ControlFailure?
  var variables: [String: String] = [:]
  private var environmentVariables: [UUID: [String: String]] = [:]
  private(set) var filledEnvironments: [UUID?] = []

  init(enabled: Bool = true, inventory: RuleInventory = .init(spaceName: "Personal", canEdit: true, breakpointsArmed: false)) {
    self.enabled = enabled
    self.inventory = inventory
  }

  func setFullToolSet(_ enabled: Bool) {
    fullToolSet = enabled
  }

  func addSession(_ session: SessionSummary, transactions: [TransactionSnapshot]) {
    sessionList.sessions.insert(session, at: 0)
    sessionTraffic[session.id] = transactions
  }

  func isFullToolSetEnabled() async -> Bool {
    fullToolSet
  }

  func setLibrary(_ library: RequestLibrary) {
    self.library = library
  }

  func addRequest(_ request: SavedRequestRecord, to collection: UUID) {
    guard let index = library.collections.firstIndex(where: { $0.id == collection }) else { return }
    library.collections[index].requests.append(request)
  }

  func setCollectionHeadersFailure(_ failure: ControlFailure?) {
    collectionHeadersFailure = failure
  }

  func failLibrary(_ failure: ControlFailure?) {
    libraryFailure = failure
  }

  func failSaveRequest(_ failure: ControlFailure?) {
    saveRequestFailure = failure
  }

  func requestLibrary() async throws(ControlFailure) -> RequestLibrary {
    if let libraryFailure {
      throw libraryFailure
    }
    return library
  }

  func saveCollection(
    id: UUID?,
    name: String,
    parentID: UUID?,
    client: ClientIdentity?,
  ) async throws(ControlFailure) -> RequestCollection {
    try record(client)
    savedCollections.append((id, name, parentID))
    if let id, let index = library.collections.firstIndex(where: { $0.id == id }) {
      library.collections[index].name = name
      return library.collections[index]
    }
    let collection = RequestCollection(id: UUID(), parentID: parentID, name: name, requests: [])
    library.collections.append(collection)
    return collection
  }

  func setCollectionHeaders(
    id: UUID,
    headers: [OrderedHeader],
    client: ClientIdentity?,
  ) async throws(ControlFailure) -> RequestCollection {
    try record(client)
    if let collectionHeadersFailure {
      throw collectionHeadersFailure
    }
    guard let index = library.collections.firstIndex(where: { $0.id == id }) else {
      throw ControlFailure("No collection with id \(id.uuidString).")
    }
    library.collections[index].headers = headers
    return library.collections[index]
  }

  func setCollectionAuth(
    id: UUID,
    auth: RequestAuth?,
    client: ClientIdentity?,
  ) async throws(ControlFailure) -> RequestCollection {
    try record(client)
    guard let index = library.collections.firstIndex(where: { $0.id == id }) else {
      throw ControlFailure("No collection with id \(id.uuidString).")
    }
    library.collections[index].auth = auth
    return library.collections[index]
  }

  func setCollectionRefresh(
    id: UUID,
    requestID: UUID?,
    client: ClientIdentity?,
  ) async throws(ControlFailure) -> RequestCollection {
    try record(client)
    guard let index = library.collections.firstIndex(where: { $0.id == id }) else {
      throw ControlFailure("No collection with id \(id.uuidString).")
    }
    library.collections[index].refreshRequestID = requestID
    if requestID == nil {
      library.collections[index].loginRequestID = nil
    }
    return library.collections[index]
  }

  func setCollectionLogin(
    id: UUID,
    requestID: UUID?,
    client: ClientIdentity?,
  ) async throws(ControlFailure) -> RequestCollection {
    try record(client)
    guard let index = library.collections.firstIndex(where: { $0.id == id }) else {
      throw ControlFailure("No collection with id \(id.uuidString).")
    }
    library.collections[index].loginRequestID = requestID
    return library.collections[index]
  }

  func moveCollectionItem(
    _ item: CollectionItemRef,
    toCollection collectionID: UUID?,
    index: Int?,
    client: ClientIdentity?,
  ) async throws(ControlFailure) {
    try record(client)
    collectionMoves.append((item, collectionID, index))
  }

  func saveEnvironment(id: UUID?, name: String, client: ClientIdentity?) async throws(ControlFailure)
    -> RequestEnvironment {
    try record(client)
    if library.environments.contains(where: { $0.id != id && $0.name.lowercased() == name.lowercased() }) {
      throw ControlFailure("This Space already has an environment named “\(name)”.")
    }
    if let id, let index = library.environments.firstIndex(where: { $0.id == id }) {
      library.environments[index].name = name
      return library.environments[index]
    }
    let environment = RequestEnvironment(id: UUID(), name: name)
    library.environments.append(environment)
    return environment
  }

  func deleteEnvironment(id: UUID, client: ClientIdentity?) async throws(ControlFailure) -> DeletedEnvironment {
    try record(client)
    guard let environment = library.environments.first(where: { $0.id == id }) else {
      throw ControlFailure("No environment with id \(id.uuidString).")
    }
    library.environments.removeAll { $0.id == id }
    if library.activeEnvironmentID == id {
      library.activeEnvironmentID = nil
    }
    return DeletedEnvironment(environment: environment, valueCount: environmentVariables[id]?.count ?? 0)
  }

  func deleteCollection(id: UUID, client: ClientIdentity?) async throws(ControlFailure) -> DeletedCollection {
    try record(client)
    guard let collection = library.collection(id: id) else {
      throw ControlFailure("No collection with id \(id.uuidString).")
    }
    var removed: Set<UUID> = [id]
    while let next = library.collections.first(where: { $0.parentID.map(removed.contains) == true && !removed.contains($0.id) }) {
      removed.insert(next.id)
    }
    let requestCount = library.collections.filter { removed.contains($0.id) }.map(\.requests.count).reduce(0, +)
    library.collections.removeAll { removed.contains($0.id) }
    deletedIDs.append(id)
    return DeletedCollection(collection: collection, requestCount: requestCount, collectionCount: removed.count - 1)
  }

  func saveRequest(_ request: SavedRequestRecord, client: ClientIdentity?) async throws(ControlFailure) -> SavedRequestRecord {
    try record(client)
    if let saveRequestFailure {
      throw saveRequestFailure
    }
    savedRequests.append(request)
    return request
  }

  func deleteRequest(id: UUID, client: ClientIdentity?) async throws(ControlFailure) -> SavedRequestRecord {
    try record(client)
    guard let request = library.request(id: id) else { throw ControlFailure("No saved request with id \(id.uuidString).") }
    deletedIDs.append(id)
    return request
  }

  func startProxy(client: ClientIdentity?) async throws(ControlFailure) -> String {
    try record(client)
    proxyRunning = true
    return "127.0.0.1:9090"
  }

  func stopProxy(client: ClientIdentity?) async throws(ControlFailure) {
    try record(client)
    proxyRunning = false
  }

  func setSystemProxy(_ enabled: Bool, client: ClientIdentity?) async throws(ControlFailure) -> Bool {
    try record(client)
    defer { systemProxyOn = enabled }
    return systemProxyOn != enabled
  }

  func setCapturePaused(_ paused: Bool, client: ClientIdentity?) async throws(ControlFailure) {
    try record(client)
    capturePaused = paused
  }

  func inspectedHosts() async -> [String] {
    inspected
  }

  func inspectHost(_ host: String, client: ClientIdentity?) async throws(ControlFailure) -> [String] {
    try record(client)
    inspected.append(host)
    return inspected
  }

  func sessions() async -> SessionList {
    sessionList
  }

  func sessionTransactions(id: UUID) async throws(ControlFailure) -> [TransactionSnapshot] {
    guard let traffic = sessionTraffic[id] else { throw ControlFailure("No session with id \(id.uuidString).") }
    return traffic
  }

  func startRecording(_ metadata: SessionMetadata, client: ClientIdentity?) async throws(ControlFailure)
    -> SessionSummary {
    try record(client)
    recordingMetadata = metadata
    let recording = SessionSummary(
      id: UUID(),
      name: metadata.name ?? "Recording",
      kind: .recording,
      startedAt: Date(timeIntervalSince1970: 1_800_000_000),
      completedAt: nil,
      transactionCount: 0,
      tags: metadata.tags,
    )
    sessionList.recording = recording
    return recording
  }

  func stopRecording(client: ClientIdentity?) async throws(ControlFailure) -> SessionSummary {
    try record(client)
    guard var recording = sessionList.recording else { throw ControlFailure("Nothing is recording.") }
    recording.completedAt = recording.startedAt.addingTimeInterval(60)
    sessionList.recording = nil
    sessionList.sessions.insert(recording, at: 0)
    return recording
  }

  func saveSnapshot(
    _ metadata: SessionMetadata,
    transactionIDs: [UUID],
    client: ClientIdentity?,
  ) async throws(ControlFailure) -> SessionSummary {
    try record(client)
    savedSnapshots.append((metadata, transactionIDs))
    return SessionSummary(
      id: UUID(),
      name: metadata.name ?? "Snapshot",
      kind: .snapshot,
      startedAt: Date(timeIntervalSince1970: 1_800_000_000),
      completedAt: Date(timeIntervalSince1970: 1_800_000_060),
      transactionCount: transactionIDs.count,
    )
  }

  func setEnabled(_ enabled: Bool) {
    self.enabled = enabled
  }

  func setFailure(_ failure: ControlFailure?) {
    self.failure = failure
  }

  func pause(_ breakpoint: PausedBreakpoint) {
    paused.append(breakpoint)
  }

  nonisolated func pauseLater(_ delay: Duration, _ breakpoint: PausedBreakpoint) {
    Task {
      try? await Task.sleep(for: delay)
      await self.pause(breakpoint)
    }
  }

  func pausedBreakpoints() async -> [PausedBreakpoint] {
    paused
  }

  func resolveBreakpoint(_ decision: BreakpointDecision, client: ClientIdentity?) async throws(ControlFailure) {
    try record(client)
    decisions.append(decision)
    paused.removeAll { $0.interception.id == decision.interceptionID }
  }

  func setReplay(outcome: ReplayOutcome, onReplay: (@Sendable (ReplayRequest) async -> Void)? = nil) {
    replayOutcome = outcome
    self.onReplay = onReplay
  }

  func replay(_ request: ReplayRequest, client: ClientIdentity?) async throws(ControlFailure) -> ReplayOutcome {
    try record(client)
    replays.append(request)
    await onReplay?(request)
    return replayOutcome
  }

  func setVariables(_ variables: [String: String]) {
    self.variables = variables
  }

  func setVariables(_ variables: [String: String], inEnvironment id: UUID) {
    environmentVariables[id] = variables
  }

  func fillingVariables(in request: SavedRequestRecord, environmentID: UUID?) async -> SavedRequestRecord {
    filledEnvironments.append(environmentID)
    let values = variables.merging(environmentID.flatMap { environmentVariables[$0] } ?? [:]) { _, own in own }
    func fill(_ text: String) -> String {
      values.reduce(text) { $0.replacingOccurrences(of: "{{\($1.key)}}", with: $1.value) }
    }
    var filled = request
    filled.url = fill(request.url)
    filled.headers = request.headers.map { OrderedHeader(name: $0.name, value: fill($0.value)) }
    return filled
  }

  func isControlEnabled() async -> Bool {
    enabled
  }

  func ruleInventory() async -> RuleInventory {
    inventory
  }

  func createRule(_ rule: AnyRule, devices: [RuleDevice]?, client: ClientIdentity?) async throws(ControlFailure)
    -> AnyRule {
    try record(client)
    inventory.deviceLimits[rule.id] = devices.map { DeviceLimit(devices: $0) }
    switch rule {
    case let .breakpoint(rule): inventory.breakpoints.append(rule)
    case let .mapLocal(rule): inventory.mapLocal.append(rule)
    case let .rewrite(rule): inventory.rewrite.append(rule)
    }
    inventory.agentRuleIDs.insert(rule.id)
    return rule
  }

  func createMapLocalRule(
    fromTransaction id: UUID,
    overrides: MapLocalOverrides,
    client: ClientIdentity?,
  ) async throws(ControlFailure) -> MapLocalRule {
    try record(client)
    mapLocalRequests.append((id, overrides))
    let rule = MapLocalRule(
      name: overrides.name ?? "GET /items",
      matchPattern: "^https://api\\.example\\.com/items$",
      matchMethod: "GET",
      matchMode: .regex,
      responseSource: .inlineBody,
      responseBody: overrides.body ?? "{}",
      responseContentType: overrides.contentType ?? "application/json",
      statusCode: overrides.statusCode ?? 200,
      matchLimit: overrides.matchLimit,
    )
    inventory.mapLocal.append(rule)
    inventory.agentRuleIDs.insert(rule.id)
    inventory.deviceLimits[rule.id] = overrides.devices.map { DeviceLimit(devices: $0) }
    return rule
  }

  func setRuleEnabled(id: UUID, enabled: Bool, client: ClientIdentity?) async throws(ControlFailure) -> AnyRule {
    try record(client)
    if let index = inventory.breakpoints.firstIndex(where: { $0.id == id }) {
      inventory.breakpoints[index].isEnabled = enabled
      return .breakpoint(inventory.breakpoints[index])
    }
    if let index = inventory.mapLocal.firstIndex(where: { $0.id == id }) {
      inventory.mapLocal[index].isEnabled = enabled
      return .mapLocal(inventory.mapLocal[index])
    }
    if let index = inventory.rewrite.firstIndex(where: { $0.id == id }) {
      inventory.rewrite[index].isEnabled = enabled
      return .rewrite(inventory.rewrite[index])
    }
    throw ControlFailure("No rule has id \(id.uuidString).")
  }

  func deleteRule(id: UUID, client: ClientIdentity?) async throws(ControlFailure) -> AnyRule {
    try record(client)
    if let index = inventory.breakpoints.firstIndex(where: { $0.id == id }) {
      return .breakpoint(inventory.breakpoints.remove(at: index))
    }
    if let index = inventory.mapLocal.firstIndex(where: { $0.id == id }) {
      return .mapLocal(inventory.mapLocal.remove(at: index))
    }
    if let index = inventory.rewrite.firstIndex(where: { $0.id == id }) {
      return .rewrite(inventory.rewrite.remove(at: index))
    }
    throw ControlFailure("No rule has id \(id.uuidString).")
  }

  func setExportFile(_ file: LensRulesFile) {
    exportFile = file
  }

  func exportRules(folderID: UUID?) async throws(ControlFailure) -> LensRulesFile {
    if let failure {
      throw failure
    }
    exportedFolderIDs.append(folderID)
    return exportFile
  }

  func importRules(_ file: LensRulesFile, name: String, client: ClientIdentity?) async throws(ControlFailure)
    -> ImportedRules {
    try record(client)
    imports.append((file, name))
    let localFiles = file.rules.compactMap { rule -> String? in
      guard case let .mapLocal(rule) = rule, rule.responseSource == .localFile else { return nil }
      return rule.name
    }
    return ImportedRules(
      folder: RuleFolderInfo(id: UUID(), name: "Imported – \(name)", parentID: nil, isEnabled: false),
      ruleCount: file.ruleCount,
      localFileRules: localFiles,
    )
  }

  func setRuleDevices(_ devices: [RuleDevice]?, for item: RuleTreeRef, client: ClientIdentity?)
    async throws(ControlFailure) {
    try record(client)
    deviceChoices.append((item, devices))
    switch item {
    case let .folder(id), let .rule(id): inventory.deviceLimits[id] = devices.map { DeviceLimit(devices: $0) }
    }
  }

  func createFolder(
    name: String,
    parentID: UUID?,
    devices: [RuleDevice]?,
    client: ClientIdentity?,
  ) async throws(ControlFailure) -> RuleFolderInfo {
    try record(client)
    createdFolders.append((name, parentID))
    let folder = RuleFolderInfo(id: UUID(), name: name, parentID: parentID, isEnabled: true)
    inventory.deviceLimits[folder.id] = devices.map { DeviceLimit(devices: $0) }
    inventory.folders.append(folder)
    return folder
  }

  func updateFolder(
    id: UUID,
    name: String?,
    enabled: Bool?,
    client: ClientIdentity?,
  ) async throws(ControlFailure) -> RuleFolderInfo {
    try record(client)
    guard let index = inventory.folders.firstIndex(where: { $0.id == id }) else {
      throw ControlFailure("No folder with id \(id.uuidString).")
    }
    folderUpdates.append((id, name, enabled))
    if let name {
      inventory.folders[index].name = name
    }
    if let enabled {
      inventory.folders[index].isEnabled = enabled
    }
    return inventory.folders[index]
  }

  func moveItem(_ item: RuleTreeRef, toFolder folderID: UUID?, index: Int?, client: ClientIdentity?)
    async throws(ControlFailure) {
    try record(client)
    moves.append((item, folderID, index))
  }

  func deleteFolder(id: UUID, client: ClientIdentity?) async throws(ControlFailure) -> DeletedFolder {
    try record(client)
    guard let folder = inventory.folders.first(where: { $0.id == id }) else {
      throw ControlFailure("No folder with id \(id.uuidString).")
    }
    deletedFolders.append(id)
    return DeletedFolder(folder: folder, ruleCount: inventory.ruleFolderIDs.values.filter { $0 == id }.count)
  }

  func setBreakpointsArmed(_ armed: Bool, client: ClientIdentity?) async throws(ControlFailure) {
    try record(client)
    inventory.breakpointsArmed = armed
  }

  private func record(_ client: ClientIdentity?) throws(ControlFailure) {
    clients.append(client)
    if let failure {
      throw failure
    }
  }
}

extension PausedBreakpoint {
  static func request(
    id: UUID = UUID(),
    url: String = "https://api.example.com/v1/orders",
    headers: [(String, String)] = [("Content-Type", "application/json"), ("Authorization", "Bearer s3cret")],
    body: String = #"{"qty":1}"#,
    rule: BreakpointRule = BreakpointRule(name: "Pause orders", matchPattern: "*orders*"),
    autoResumeAt: Date? = nil,
  ) -> PausedBreakpoint {
    PausedBreakpoint(
      interception: BreakpointInterception(
        id: id,
        transactionId: UUID(),
        createdAt: Date(timeIntervalSinceNow: -2),
        phase: .request,
        matchedRule: rule,
        method: "POST",
        url: url,
        headers: headers,
        body: Data(body.utf8),
        statusCode: nil,
        statusMessage: nil,
        requestHeaders: nil,
        requestBody: nil,
      ),
      autoResumeAt: autoResumeAt,
    )
  }

  static func response(
    id: UUID = UUID(),
    headers: [(String, String)] = [("Content-Type", "application/json")],
    body: Data = Data(#"{"ok":true}"#.utf8),
  ) -> PausedBreakpoint {
    PausedBreakpoint(
      interception: BreakpointInterception(
        id: id,
        transactionId: UUID(),
        phase: .response,
        matchedRule: BreakpointRule(name: "Pause items", interceptRequest: false, interceptResponse: true),
        method: "GET",
        url: "https://api.example.com/v1/items",
        headers: headers,
        body: body,
        statusCode: 200,
        statusMessage: "OK",
        requestHeaders: [],
        requestBody: nil,
      ),
      autoResumeAt: nil,
    )
  }
}
