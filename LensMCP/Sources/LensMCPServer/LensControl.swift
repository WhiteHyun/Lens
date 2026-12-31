import Foundation
import LensMCPProtocol
import ProxyEngine

public protocol LensControlProvider: Sendable {
  func isControlEnabled() async -> Bool
  func ruleInventory() async -> RuleInventory
  func createRule(_ rule: AnyRule, devices: [RuleDevice]?, client: ClientIdentity?) async throws(ControlFailure)
    -> AnyRule
  func createMapLocalRule(
    fromTransaction id: UUID,
    overrides: MapLocalOverrides,
    client: ClientIdentity?,
  ) async throws(ControlFailure) -> MapLocalRule
  func createApprovedMapLocalRule(
    fromTransaction id: UUID,
    overrides: MapLocalOverrides,
    client: ClientIdentity?,
  ) async throws(ControlFailure) -> MapLocalRule
  func setRuleEnabled(id: UUID, enabled: Bool, client: ClientIdentity?) async throws(ControlFailure) -> AnyRule
  func deleteRule(id: UUID, client: ClientIdentity?) async throws(ControlFailure) -> AnyRule
  func setRuleDevices(_ devices: [RuleDevice]?, for item: RuleTreeRef, client: ClientIdentity?)
    async throws(ControlFailure)
  func createFolder(
    name: String,
    parentID: UUID?,
    devices: [RuleDevice]?,
    client: ClientIdentity?,
  ) async throws(ControlFailure) -> RuleFolderInfo
  func updateFolder(
    id: UUID,
    name: String?,
    enabled: Bool?,
    client: ClientIdentity?,
  ) async throws(ControlFailure) -> RuleFolderInfo
  func moveItem(_ item: RuleTreeRef, toFolder folderID: UUID?, index: Int?, client: ClientIdentity?)
    async throws(ControlFailure)
  func deleteFolder(id: UUID, client: ClientIdentity?) async throws(ControlFailure) -> DeletedFolder
  func exportRules(folderID: UUID?) async throws(ControlFailure) -> LensRulesFile
  func importRules(_ file: LensRulesFile, name: String, client: ClientIdentity?) async throws(ControlFailure)
    -> ImportedRules
  func setBreakpointsArmed(_ armed: Bool, client: ClientIdentity?) async throws(ControlFailure)
  func pausedBreakpoints() async -> [PausedBreakpoint]
  func resolveBreakpoint(_ decision: BreakpointDecision, client: ClientIdentity?) async throws(ControlFailure)
  func replay(_ request: ReplayRequest, client: ClientIdentity?) async throws(ControlFailure) -> ReplayOutcome

  func isFullToolSetEnabled() async -> Bool
  func startProxy(client: ClientIdentity?) async throws(ControlFailure) -> String
  func stopProxy(client: ClientIdentity?) async throws(ControlFailure)
  func setSystemProxy(_ enabled: Bool, client: ClientIdentity?) async throws(ControlFailure) -> Bool
  func setCapturePaused(_ paused: Bool, client: ClientIdentity?) async throws(ControlFailure)
  func inspectedHosts() async -> [String]
  func inspectHost(_ host: String, client: ClientIdentity?) async throws(ControlFailure) -> [String]

  func sessions() async -> SessionList
  func sessionTransactions(id: UUID) async throws(ControlFailure) -> [TransactionSnapshot]
  func startRecording(_ metadata: SessionMetadata, client: ClientIdentity?) async throws(ControlFailure)
    -> SessionSummary
  func stopRecording(client: ClientIdentity?) async throws(ControlFailure) -> SessionSummary
  func saveSnapshot(
    _ metadata: SessionMetadata,
    transactionIDs: [UUID],
    client: ClientIdentity?,
  ) async throws(ControlFailure) -> SessionSummary

  func requestLibrary() async throws(ControlFailure) -> RequestLibrary
  func fillingVariables(in request: SavedRequestRecord, environmentID: UUID?) async -> SavedRequestRecord
  func saveEnvironment(id: UUID?, name: String, client: ClientIdentity?) async throws(ControlFailure)
    -> RequestEnvironment
  func deleteEnvironment(id: UUID, client: ClientIdentity?) async throws(ControlFailure) -> DeletedEnvironment
  func saveCollection(id: UUID?, name: String, parentID: UUID?, client: ClientIdentity?) async throws(ControlFailure)
    -> RequestCollection
  func setCollectionHeaders(id: UUID, headers: [OrderedHeader], client: ClientIdentity?) async throws(ControlFailure)
    -> RequestCollection
  func setCollectionRefresh(id: UUID, requestID: UUID?, client: ClientIdentity?) async throws(ControlFailure)
    -> RequestCollection
  func setCollectionLogin(id: UUID, requestID: UUID?, client: ClientIdentity?) async throws(ControlFailure)
    -> RequestCollection
  func setCollectionAuth(id: UUID, auth: RequestAuth?, client: ClientIdentity?) async throws(ControlFailure)
    -> RequestCollection
  func moveCollectionItem(
    _ item: CollectionItemRef,
    toCollection collectionID: UUID?,
    index: Int?,
    client: ClientIdentity?,
  ) async throws(ControlFailure)
  func deleteCollection(id: UUID, client: ClientIdentity?) async throws(ControlFailure) -> DeletedCollection
  func saveRequest(_ request: SavedRequestRecord, client: ClientIdentity?) async throws(ControlFailure)
    -> SavedRequestRecord
  func deleteRequest(id: UUID, client: ClientIdentity?) async throws(ControlFailure) -> SavedRequestRecord
}

extension LensControlProvider {
  public func createRule(_ rule: AnyRule, client: ClientIdentity?) async throws(ControlFailure) -> AnyRule {
    try await createRule(rule, devices: nil, client: client)
  }

  public func createFolder(name: String, parentID: UUID?, client: ClientIdentity?) async throws(ControlFailure)
    -> RuleFolderInfo {
    try await createFolder(name: name, parentID: parentID, devices: nil, client: client)
  }

  public func createApprovedMapLocalRule(
    fromTransaction id: UUID,
    overrides: MapLocalOverrides,
    client: ClientIdentity?,
  ) async throws(ControlFailure) -> MapLocalRule {
    try await createMapLocalRule(fromTransaction: id, overrides: overrides, client: client)
  }

  public func fillingVariables(in request: SavedRequestRecord, environmentID _: UUID?) async -> SavedRequestRecord {
    request
  }
}

public struct SessionSummary: Sendable, Equatable {
  public enum Kind: String, Sendable {
    case recording
    case snapshot
  }

  public var id: UUID
  public var name: String
  public var kind: Kind
  public var startedAt: Date
  public var completedAt: Date?
  public var transactionCount: Int
  public var tags: [String]
  public var environment: String?
  public var device: String?
  public var notes: String?
  public var ruleCount: Int
  public var isPinned: Bool

  public init(
    id: UUID,
    name: String,
    kind: Kind,
    startedAt: Date,
    completedAt: Date?,
    transactionCount: Int,
    tags: [String] = [],
    environment: String? = nil,
    device: String? = nil,
    notes: String? = nil,
    ruleCount: Int = 0,
    isPinned: Bool = false,
  ) {
    self.id = id
    self.name = name
    self.kind = kind
    self.startedAt = startedAt
    self.completedAt = completedAt
    self.transactionCount = transactionCount
    self.tags = tags
    self.environment = environment
    self.device = device
    self.notes = notes
    self.ruleCount = ruleCount
    self.isPinned = isPinned
  }
}

public struct SessionList: Sendable, Equatable {
  public var spaceName: String
  public var recording: SessionSummary?
  public var sessions: [SessionSummary]

  public init(spaceName: String, recording: SessionSummary? = nil, sessions: [SessionSummary] = []) {
    self.spaceName = spaceName
    self.recording = recording
    self.sessions = sessions
  }
}

public struct SessionMetadata: Sendable, Equatable {
  public var name: String?
  public var tags: [String]
  public var environment: String?
  public var device: String?
  public var notes: String?

  public init(
    name: String? = nil,
    tags: [String] = [],
    environment: String? = nil,
    device: String? = nil,
    notes: String? = nil,
  ) {
    self.name = name
    self.tags = tags
    self.environment = environment
    self.device = device
    self.notes = notes
  }
}

public struct ReplayRequest: Sendable {
  public enum Source: Sendable, Equatable {
    case transaction(UUID)
    case savedRequest(UUID)
  }

  public var source: Source
  public var transactionID: UUID
  public var method: String
  public var url: URL
  public var headers: [(String, String)]
  public var body: Data?
  public var appliesRules: Bool
  public var timeout: Duration
  public var rebuilt: (@Sendable () async -> ReplayRequest?)?
  public var environmentID: UUID?

  public var sourceTransactionID: UUID? {
    guard case let .transaction(id) = source else { return nil }
    return id
  }

  public init(
    source: Source,
    transactionID: UUID = UUID(),
    method: String,
    url: URL,
    headers: [(String, String)],
    body: Data?,
    appliesRules: Bool,
    timeout: Duration,
  ) {
    self.source = source
    self.transactionID = transactionID
    self.method = method
    self.url = url
    self.headers = headers
    self.body = body
    self.appliesRules = appliesRules
    self.timeout = timeout
  }
}

public struct ReplayOutcome: Sendable, Equatable {
  public enum Approval: String, Sendable {
    case once
    case always
    case remembered
  }

  public var approval: Approval
  public var completed: Bool
  public var savedVariables: [String]
  public var refresh: ReplayRefresh?

  public init(
    approval: Approval,
    completed: Bool,
    savedVariables: [String] = [],
    refresh: ReplayRefresh? = nil,
  ) {
    self.approval = approval
    self.completed = completed
    self.savedVariables = savedVariables
    self.refresh = refresh
  }
}

public struct ReplayRefresh: Sendable, Equatable {
  public var requestID: UUID?
  public var transactionID: UUID?
  public var login: Login?
  public var resentTransactionID: UUID?
  public var note: String?

  public struct Login: Sendable, Equatable {
    public var requestID: UUID
    public var transactionID: UUID?

    public init(requestID: UUID, transactionID: UUID?) {
      self.requestID = requestID
      self.transactionID = transactionID
    }
  }

  public init(
    requestID: UUID?,
    transactionID: UUID?,
    login: Login? = nil,
    resentTransactionID: UUID?,
    note: String?,
  ) {
    self.requestID = requestID
    self.transactionID = transactionID
    self.login = login
    self.resentTransactionID = resentTransactionID
    self.note = note
  }
}

public struct PausedBreakpoint: Sendable {
  public var interception: BreakpointInterception
  public var autoResumeAt: Date?

  public init(interception: BreakpointInterception, autoResumeAt: Date?) {
    self.interception = interception
    self.autoResumeAt = autoResumeAt
  }
}

public enum BreakpointDecision: Sendable {
  case resumeOriginal(interceptionID: UUID)
  case resume(BreakpointInterception)
  case drop(interceptionID: UUID)

  public var interceptionID: UUID {
    switch self {
    case let .resumeOriginal(id), let .drop(id): id
    case let .resume(interception): interception.id
    }
  }
}

public struct ControlFailure: Error, Equatable {
  public let message: String

  public init(_ message: String) {
    self.message = message
  }
}

public enum AnyRule: Sendable, Equatable {
  case breakpoint(BreakpointRule)
  case mapLocal(MapLocalRule)
  case rewrite(RewriteRule)

  public var id: UUID {
    switch self {
    case let .breakpoint(rule): rule.id
    case let .mapLocal(rule): rule.id
    case let .rewrite(rule): rule.id
    }
  }

  public var name: String {
    switch self {
    case let .breakpoint(rule): rule.name
    case let .mapLocal(rule): rule.name
    case let .rewrite(rule): rule.name
    }
  }

  public var isEnabled: Bool {
    switch self {
    case let .breakpoint(rule): rule.isEnabled
    case let .mapLocal(rule): rule.isEnabled
    case let .rewrite(rule): rule.isEnabled
    }
  }

  public var namedHost: String? {
    let (pattern, mode): (String?, MatchMode) =
      switch self {
      case let .breakpoint(rule): (rule.matchPattern, rule.matchMode)
      case let .mapLocal(rule): (rule.matchPattern, rule.matchMode)
      case let .rewrite(rule): (rule.matchPattern, rule.matchMode)
      }
    return pattern.flatMap { InspectedHosts.host(namedBy: $0, mode: mode) }
  }
}

public struct RuleInventory: Sendable, Equatable {
  public var spaceName: String
  public var canEdit: Bool
  public var breakpointsArmed: Bool
  public var breakpoints: [BreakpointRule]
  public var mapLocal: [MapLocalRule]
  public var rewrite: [RewriteRule]
  public var agentRuleIDs: Set<UUID>
  public var inactiveRuleIDs: Set<UUID>
  public var folders: [RuleFolderInfo]
  public var ruleFolderIDs: [UUID: UUID]
  public var mapLocalMatchCounts: [UUID: MapLocalMatchCount]
  public var deviceLimits: [UUID: DeviceLimit]

  public init(
    spaceName: String,
    canEdit: Bool,
    breakpointsArmed: Bool,
    breakpoints: [BreakpointRule] = [],
    mapLocal: [MapLocalRule] = [],
    rewrite: [RewriteRule] = [],
    agentRuleIDs: Set<UUID> = [],
    inactiveRuleIDs: Set<UUID> = [],
    folders: [RuleFolderInfo] = [],
    ruleFolderIDs: [UUID: UUID] = [:],
    mapLocalMatchCounts: [UUID: MapLocalMatchCount] = [:],
    deviceLimits: [UUID: DeviceLimit] = [:],
  ) {
    self.spaceName = spaceName
    self.canEdit = canEdit
    self.breakpointsArmed = breakpointsArmed
    self.breakpoints = breakpoints
    self.mapLocal = mapLocal
    self.rewrite = rewrite
    self.agentRuleIDs = agentRuleIDs
    self.inactiveRuleIDs = inactiveRuleIDs
    self.folders = folders
    self.ruleFolderIDs = ruleFolderIDs
    self.mapLocalMatchCounts = mapLocalMatchCounts
    self.deviceLimits = deviceLimits
  }

  public func matchesLeft(for rule: MapLocalRule) -> Int? {
    guard let limit = rule.matchLimit else { return nil }
    let count = mapLocalMatchCounts[rule.id]
    return max(0, limit - (count?.limit == limit ? count?.used ?? 0 : 0))
  }
}

public struct DeviceLimit: Sendable, Equatable {
  public var devices: [RuleDevice]
  public var folderID: UUID?

  public init(devices: [RuleDevice], folderID: UUID? = nil) {
    self.devices = devices
    self.folderID = folderID
  }
}

public struct MapLocalOverrides: Sendable, Equatable {
  public var name: String?
  public var statusCode: Int?
  public var body: String?
  public var contentType: String?
  public var headers: [OrderedHeader]?
  public var matchLimit: Int?
  public var devices: [RuleDevice]?

  public init(
    name: String? = nil,
    statusCode: Int? = nil,
    body: String? = nil,
    contentType: String? = nil,
    headers: [OrderedHeader]? = nil,
    matchLimit: Int? = nil,
    devices: [RuleDevice]? = nil,
  ) {
    self.name = name
    self.statusCode = statusCode
    self.body = body
    self.contentType = contentType
    self.headers = headers
    self.matchLimit = matchLimit
    self.devices = devices
  }
}

public struct OrderedHeader: Sendable, Equatable {
  public var name: String
  public var value: String

  public init(name: String, value: String) {
    self.name = name
    self.value = value
  }
}

public struct RuleFolderInfo: Sendable, Equatable {
  public var id: UUID
  public var name: String
  public var parentID: UUID?
  public var isEnabled: Bool
  public var isAgentFolder: Bool

  public init(id: UUID, name: String, parentID: UUID?, isEnabled: Bool, isAgentFolder: Bool = false) {
    self.id = id
    self.name = name
    self.parentID = parentID
    self.isEnabled = isEnabled
    self.isAgentFolder = isAgentFolder
  }
}

public enum RuleTreeRef: Sendable, Equatable {
  case rule(UUID)
  case folder(UUID)
}

public struct ImportedRules: Sendable, Equatable {
  public var folder: RuleFolderInfo
  public var ruleCount: Int
  public var localFileRules: [String]

  public init(folder: RuleFolderInfo, ruleCount: Int, localFileRules: [String]) {
    self.folder = folder
    self.ruleCount = ruleCount
    self.localFileRules = localFileRules
  }
}

public struct DeletedFolder: Sendable, Equatable {
  public var folder: RuleFolderInfo
  public var ruleCount: Int

  public init(folder: RuleFolderInfo, ruleCount: Int) {
    self.folder = folder
    self.ruleCount = ruleCount
  }
}
