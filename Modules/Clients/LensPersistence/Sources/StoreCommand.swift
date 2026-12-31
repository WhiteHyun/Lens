import Foundation
import LensDatabase
import LensFoundation
import ProxyEngine
import SpaceAccessClient
import SQLiteData
import Synchronization
import WorkspaceStoreClient

public nonisolated enum StoreCommand: Codable, Sendable {
  case saveConfiguration(ProxyConfiguration)
  case persistConfiguration(ProxyConfiguration)
  case saveActiveSpaceId(UUID)
  case persistActiveSpaceId(UUID)

  case saveSpace(Space)
  case saveSpaceMetadata(Space)
  case saveSpaceTheme(Data?, space: UUID)
  case saveSpaceThemeData(Data, space: UUID)
  case createPersonalSpace(Space, themeData: Data)
  case saveSpaceThemeCommand(Data?, space: UUID)
  case deleteSpace(UUID)
  case deletePersonalSpace(UUID)
  case reorderSpacePreferences([UUID])
  case ensureDefaultSpace
  case normalizeWorkspaceSortOrders

  case teamPin(TeamPin?, space: UUID, user: UUID)
  case prepareRuleOrder
  case createRuleFolder(id: UUID, name: String, parentFolderID: UUID?, isAgentFolder: Bool, space: UUID)
  case moveRuleTreeItem(RuleTree.Item, toFolder: UUID?, index: Int, space: UUID)
  case placeRules([RulePlacement], space: UUID)
  case renameRuleFolder(id: UUID, name: String, space: UUID)
  case setRuleFolderEnabled(id: UUID, isEnabled: Bool, space: UUID)
  case setRuleDevices([RuleDevice]?, item: RuleTree.Item, space: UUID)
  case deleteRuleTreeItem(RuleTree.Item, space: UUID)
  case restoreRules(RemovedRules)
  case replaceBreakpointRules([BreakpointRule], space: UUID)
  case saveBreakpointRules([BreakpointRule], space: UUID)
  case replaceMapLocalRules([MapLocalRule], space: UUID)
  case setMapLocalFileBinding(String?, rule: UUID, space: UUID)
  case setMapLocalSchemas([UUID: Data?], space: UUID)
  case saveMapLocalRules([MapLocalRule], space: UUID)
  case replaceRewriteRules([RewriteRule], space: UUID)
  case saveRewriteRules([RewriteRule], space: UUID)
  case saveMutedHosts(Set<String>, space: UUID)
  case persistMutedHosts(Set<String>, space: UUID)

  case captureSaveRun(CaptureRunRecord)
  case captureMarkRunCompleted(id: UUID, completedAt: Date, clientSummary: String?)
  case captureUpdateRunMetadata(
    id: UUID,
    name: String,
    tags: [String],
    environment: String?,
    deviceLabel: String?,
    notes: String?,
  )
  case captureFinalizeDanglingRuns(completedAt: Date)
  case captureStageSnapshot(run: UUID, transactions: [TrafficBodies])
  case captureSaveSnapshot(run: CaptureRunRecord, transactions: [TrafficBodies], bodyLimit: Int?, staged: Int)
  case captureSaveTransaction(HttpTransactionRecord)
  case captureUpdateResponse(
    transactionId: UUID,
    statusCode: Int,
    statusMessage: String,
    headers: [[String]],
    responseSize: Int,
    contentType: ContentType,
    firstByteTime: Date?,
    completionTime: Date,
  )
  case captureMarkTransactionFailed(transactionId: UUID, completionTime: Date)
  case captureMarkWebSocketUpgrade(transactionId: UUID)
  case captureSaveBody(
    transactionId: UUID,
    captureRunId: UUID,
    phase: HTTPBodyPhase,
    payloadData: Data?,
    limit: Int?,
    compressionRawValue: String?,
    sha256Hex: String?,
  )
  case captureSaveWebSocketMessage(
    transactionId: UUID,
    captureRunId: UUID,
    message: WebSocketMessage,
    sortOrder: Int,
    payloadLimit: Int?,
    compressionRawValue: String?,
    sha256Hex: String?,
  )
  case captureDeleteRun(id: UUID)
  case captureSetArchived(id: UUID, archivedAt: Date?)
  case captureSetPinned(id: UUID, isPinned: Bool)
  case capturePurgeArchivedRuns(before: Date)
  case capturePurgeDeletedRuns([UUID])

  case workspace(WorkspaceWrite)
}

public nonisolated enum StoreReply: Codable, Sendable {
  case done
  case space(Space)
  case spaces([Space])
  case theme(Data?)
  case breakpointRules([BreakpointRule])
  case mapLocalRules([MapLocalRule])
  case mapLocalRule(MapLocalRule)
  case rewriteRules([RewriteRule])
  case count(Int)
  case workspace(WorkspaceWriteResult)
  case failed(StoreFailure)

  public func checkedReply() throws -> StoreReply {
    if case let .failed(failure) = self {
      throw failure.error
    }
    return self
  }

  public func checked() throws {
    _ = try checkedReply()
  }
}

public nonisolated enum StoreFailure: Codable, Sendable, Error {
  case space(SpacePersistenceError)
  case rule(RulePersistenceError)
  case workspace(WorkspaceWriteError)
  case collectionHeader(CollectionHeaderError)
  case collection(CollectionsError)
  case environment(RequestEnvironmentError)
  case variable(RequestVariableError)
  case variableSource(TrafficVariableSourceError)
  case transfer(StoreUnavailable)
  case other(String)

  public init(_ error: any Error) {
    switch error {
    case let error as SpacePersistenceError: self = .space(error)
    case let error as RulePersistenceError: self = .rule(error)
    case let error as WorkspaceWriteError: self = .workspace(error)
    case let error as CollectionHeaderError: self = .collectionHeader(error)
    case let error as CollectionsError: self = .collection(error)
    case let error as RequestEnvironmentError: self = .environment(error)
    case let error as RequestVariableError: self = .variable(error)
    case let error as TrafficVariableSourceError: self = .variableSource(error)
    case let error as StoreUnavailable: self = .transfer(error)
    case let error as StoreFailure: self = error
    case let error where SpacePersistenceError.isReadOnlyRefusal(error): self = .space(.workspaceReadOnly)
    default: self = .other(error.localizedDescription)
    }
  }

  public var error: any Error {
    switch self {
    case let .space(error): error
    case let .rule(error): error
    case let .workspace(error): error
    case let .collectionHeader(error): error
    case let .collection(error): error
    case let .environment(error): error
    case let .variable(error): error
    case let .variableSource(error): error
    case let .transfer(error): error
    case let .other(message): StoreUnavailable(message: message)
    }
  }
}

public nonisolated enum StoreUnavailable: CatalogError, Codable, Equatable {
  case incompleteSnapshot
  case unexpectedReply
  case noReply
  case databaseUnavailable(String)
  case detail(String)

  public init(message: String) {
    self = .detail(message)
  }

  public var message: String {
    description(in: .current)
  }

  public func description(in locale: Locale) -> String {
    switch self {
    case let .detail(message): message
    case .incompleteSnapshot:
      catalogText("Part of the capture didn't reach Lens's core, so the session wasn't saved. Save it again.", in: locale)
    case .unexpectedReply:
      catalogText("Lens's core answered a write with something else.", in: locale)
    case .noReply:
      catalogText("Lens's core didn't answer, so the change wasn't saved. Try again.", in: locale)
    case let .databaseUnavailable(reason):
      catalogText("Lens's core couldn't open the database: \(reason)", in: locale)
    }
  }
}

public final nonisolated class StoreRoute: Sendable {
  private let remote: Mutex<(@Sendable (StoreCommand) -> StoreReply)?> = .init(nil)

  public init() {
  }

  public var current: (@Sendable (StoreCommand) -> StoreReply)? {
    remote.withLock { $0 }
  }

  public func set(_ remote: (@Sendable (StoreCommand) -> StoreReply)?) {
    self.remote.withLock { $0 = remote }
  }
}

nonisolated extension StoreCommand {
  public static let snapshotPageBytes = 32 * 1024 * 1024
  public static let snapshotPageCount = 500

  public static func snapshotPages(
    _ transactions: [TrafficBodies],
    byteLimit: Int = snapshotPageBytes,
    countLimit: Int = snapshotPageCount,
  ) -> [[TrafficBodies]] {
    var pages = [[TrafficBodies]]()
    var page = [TrafficBodies]()
    var bytes = 0
    for transaction in transactions {
      let weight = transaction.byteCount
      if !page.isEmpty, bytes + weight > byteLimit || page.count >= countLimit {
        pages.append(page)
        page = []
        bytes = 0
      }
      page.append(transaction)
      bytes += weight
    }
    if !page.isEmpty {
      pages.append(page)
    }
    return pages
  }
}

private final nonisolated class StagedSnapshots: Sendable {
  private struct Pages {
    var transactions: [TrafficBodies]
    var page = 0
  }

  private let staged: Mutex<[UUID: Pages]> = .init([:])
  private let lifetime: Duration

  init(lifetime: Duration) {
    self.lifetime = lifetime
  }

  func add(_ transactions: [TrafficBodies], to run: UUID) {
    let page = staged.withLock { runs in
      var pages = runs[run] ?? Pages(transactions: [])
      pages.transactions.append(contentsOf: transactions)
      pages.page += 1
      runs[run] = pages
      return pages.page
    }
    Task.detached { [weak self, lifetime] in
      try? await Task.sleep(for: lifetime)
      self?.staged.withLock { runs in
        if runs[run]?.page == page {
          runs[run] = nil
        }
      }
    }
  }

  func take(_ run: UUID) -> [TrafficBodies] {
    staged.withLock { $0.removeValue(forKey: run)?.transactions ?? [] }
  }
}

public nonisolated struct StoreExecutor: Sendable {
  let configurationStore: ConfigurationStore
  let ruleStore: RuleStore
  let spaceStore: SpaceStore
  let captureStore: CaptureStore
  let database: any DatabaseWriter
  private let stagedSnapshots: StagedSnapshots

  public init(database: any DatabaseWriter, snapshotPageLifetime: Duration = .seconds(60)) {
    self.database = database
    stagedSnapshots = StagedSnapshots(lifetime: snapshotPageLifetime)
    configurationStore = ConfigurationStore(database: database)
    ruleStore = RuleStore(database: database)
    spaceStore = SpaceStore(database: database)
    captureStore = CaptureStore(database: database)
  }

  public func run(_ command: StoreCommand) -> StoreReply {
    do {
      return try execute(command)
    } catch {
      return .failed(StoreFailure(error))
    }
  }

  public func execute(_ command: StoreCommand) throws -> StoreReply {
    switch command {
    case let .saveConfiguration(configuration):
      configurationStore.saveConfiguration(configuration)

    case let .persistConfiguration(configuration):
      try configurationStore.persistConfiguration(configuration)

    case let .saveActiveSpaceId(id):
      configurationStore.saveActiveSpaceId(id)

    case let .persistActiveSpaceId(id):
      try configurationStore.persistActiveSpaceId(id)

    case let .saveSpace(space):
      spaceStore.saveSpace(space)

    case let .saveSpaceMetadata(space):
      return try .space(spaceStore.saveSpaceMetadata(space))

    case let .saveSpaceTheme(data, space):
      spaceStore.saveSpaceTheme(data, forSpace: space)

    case let .saveSpaceThemeData(data, space):
      return try .space(spaceStore.saveSpaceThemeData(data, forSpace: space))

    case let .createPersonalSpace(space, themeData):
      return try .space(spaceStore.createPersonalSpace(space, themeData: themeData))

    case let .saveSpaceThemeCommand(data, space):
      return try .theme(spaceStore.saveSpaceThemeCommand(data, forSpace: space))

    case let .deleteSpace(id):
      spaceStore.deleteSpace(id)

    case let .deletePersonalSpace(id):
      return try .spaces(spaceStore.deletePersonalSpace(id))

    case let .reorderSpacePreferences(ids):
      return try .spaces(spaceStore.reorderSpacePreferences(ids))

    case .ensureDefaultSpace:
      spaceStore.ensureDefaultSpace()

    case .normalizeWorkspaceSortOrders:
      spaceStore.normalizeSortOrder()
      spaceStore.normalizeCollectionSortOrders()
      ruleStore.normalizeSortOrders()

    case .prepareRuleOrder:
      ruleStore.normalizeSortOrders()

    case let .createRuleFolder(id, name, parentFolderID, isAgentFolder, space):
      try ruleStore.createRuleFolder(
        id: id,
        name: name,
        parentFolderID: parentFolderID,
        isAgentFolder: isAgentFolder,
        inSpace: space,
      )

    case let .moveRuleTreeItem(item, folderID, index, space):
      try ruleStore.moveRuleTreeItem(item, toFolder: folderID, at: index, inSpace: space)

    case let .placeRules(placements, space):
      try ruleStore.placeRules(placements, inSpace: space)

    case let .renameRuleFolder(id, name, space):
      try ruleStore.renameRuleFolder(id: id, name: name, inSpace: space)

    case let .setRuleFolderEnabled(id, isEnabled, space):
      try ruleStore.setRuleFolderEnabled(id: id, isEnabled: isEnabled, inSpace: space)

    case let .setRuleDevices(devices, item, space):
      try ruleStore.setRuleDevices(devices, for: item, inSpace: space)

    case let .deleteRuleTreeItem(item, space):
      try ruleStore.deleteRuleTreeItem(item, inSpace: space)

    case let .restoreRules(removed):
      try ruleStore.restoreRules(removed)

    case let .replaceBreakpointRules(rules, space):
      return try .breakpointRules(ruleStore.replaceBreakpointRules(rules, forSpace: space))

    case let .saveBreakpointRules(rules, space):
      ruleStore.saveBreakpointRules(rules, forSpace: space)

    case let .replaceMapLocalRules(rules, space):
      return try .mapLocalRules(ruleStore.replaceMapLocalRules(rules, forSpace: space))

    case let .setMapLocalFileBinding(localPath, rule, space):
      return try .mapLocalRule(ruleStore.setMapLocalFileBinding(localPath, forRule: rule, inSpace: space))

    case let .setMapLocalSchemas(schemas, space):
      try ruleStore.setMapLocalSchemas(schemas, forSpace: space)

    case let .saveMapLocalRules(rules, space):
      ruleStore.saveMapLocalRules(rules, forSpace: space)

    case let .replaceRewriteRules(rules, space):
      return try .rewriteRules(ruleStore.replaceRewriteRules(rules, forSpace: space))

    case let .saveRewriteRules(rules, space):
      ruleStore.saveRewriteRules(rules, forSpace: space)

    case let .teamPin(pin, space, user):
      try database.write { db in try TeamPin.set(pin, space: space, user: user, db: db) }

    case let .saveMutedHosts(hosts, space):
      ruleStore.saveMutedHosts(hosts, forSpace: space)

    case let .persistMutedHosts(hosts, space):
      try ruleStore.replaceMutedHosts(hosts, forSpace: space)

    case let .captureSaveRun(run):
      try captureStore.saveRun(run)

    case let .captureMarkRunCompleted(id, completedAt, clientSummary):
      try captureStore.markRunCompleted(id: id, completedAt: completedAt, clientSummary: clientSummary)

    case let .captureUpdateRunMetadata(id, name, tags, environment, deviceLabel, notes):
      try captureStore.updateRunMetadata(
        id: id,
        name: name,
        tags: tags,
        environment: environment,
        deviceLabel: deviceLabel,
        notes: notes,
      )

    case let .captureFinalizeDanglingRuns(completedAt):
      try captureStore.finalizeDanglingRecordedRuns(completedAt: completedAt)

    case let .captureStageSnapshot(run, transactions):
      stagedSnapshots.add(transactions, to: run)

    case let .captureSaveSnapshot(run, transactions, bodyLimit, staged):
      let earlier = stagedSnapshots.take(run.id)
      guard earlier.count == staged else {
        throw StoreUnavailable.incompleteSnapshot
      }
      try captureStore.saveSnapshot(
        run: run,
        transactions: (earlier + transactions).map(HttpTransaction.init(copying:)),
        bodyLimit: bodyLimit,
      )

    case let .captureSaveTransaction(transaction):
      try captureStore.saveTransaction(transaction)

    case let .captureUpdateResponse(
      transactionId,
      statusCode,
      statusMessage,
      headers,
      responseSize,
      contentType,
      firstByteTime,
      completionTime,
    ):
      try captureStore.updateResponse(
        transactionId: transactionId,
        statusCode: statusCode,
        statusMessage: statusMessage,
        headers: headers.compactMap { $0.count == 2 ? ($0[0], $0[1]) : nil },
        responseSize: responseSize,
        contentType: contentType,
        firstByteTime: firstByteTime,
        completionTime: completionTime,
      )

    case let .captureMarkTransactionFailed(transactionId, completionTime):
      try captureStore.markTransactionFailed(transactionId: transactionId, completionTime: completionTime)

    case let .captureMarkWebSocketUpgrade(transactionId):
      try captureStore.markWebSocketUpgrade(transactionId: transactionId)

    case let .captureSaveBody(transactionId, captureRunId, phase, payloadData, limit, compressionRawValue, sha256Hex):
      try captureStore.saveBody(
        transactionId: transactionId,
        captureRunId: captureRunId,
        phase: phase,
        payloadData: payloadData,
        limit: limit,
        compressionRawValue: compressionRawValue,
        sha256Hex: sha256Hex,
      )

    case let .captureSaveWebSocketMessage(
      transactionId,
      captureRunId,
      message,
      sortOrder,
      payloadLimit,
      compressionRawValue,
      sha256Hex,
    ):
      try captureStore.saveWebSocketMessage(
        transactionId: transactionId,
        captureRunId: captureRunId,
        message: message,
        sortOrder: sortOrder,
        payloadLimit: payloadLimit,
        compressionRawValue: compressionRawValue,
        sha256Hex: sha256Hex,
      )

    case let .captureDeleteRun(id):
      try captureStore.deleteRun(id: id)

    case let .captureSetArchived(id, archivedAt):
      try captureStore.setArchived(id: id, archivedAt: archivedAt)

    case let .captureSetPinned(id, isPinned):
      try captureStore.setPinned(id: id, isPinned: isPinned)

    case let .capturePurgeArchivedRuns(cutoff):
      return try .count(captureStore.purgeArchivedRuns(before: cutoff))

    case let .capturePurgeDeletedRuns(ids):
      try captureStore.purgeDeletedRuns(ids)

    case let .workspace(change):
      return try .workspace(database.write { db in try WorkspaceWrites.apply(change, db: db) })
    }
    return .done
  }
}

extension WorkspaceStoreClient {
  public nonisolated static func routed(database: any DatabaseWriter, route: StoreRoute) -> Self {
    Self { change in
      guard let remote = route.current else {
        return try await database.write { db in try WorkspaceWrites.apply(change, db: db) }
      }
      guard case let .workspace(result) = try remote(.workspace(change)).checkedReply() else {
        throw StoreUnavailable.unexpectedReply
      }
      return result
    }
  }
}
