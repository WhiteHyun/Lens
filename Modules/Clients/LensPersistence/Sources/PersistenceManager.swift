import Foundation
import LensDatabase
import LensFoundation
import ProxyEngine
import SpaceManagementClient
import SQLiteData

@Observable
@MainActor
public final class PersistenceManager {
  @ObservationIgnored private let configurationStore: ConfigurationStore
  @ObservationIgnored private let ruleStore: RuleStore
  @ObservationIgnored private let spaceStore: SpaceStore
  @ObservationIgnored public let captureStore: CaptureStore
  @ObservationIgnored public let database: any DatabaseWriter
  @ObservationIgnored private let executor: StoreExecutor
  @ObservationIgnored public let route: StoreRoute = .init()
  public var remote: (@Sendable (StoreCommand) -> StoreReply)? {
    get { route.current }
    set { route.set(newValue) }
  }

  public init(database: any DatabaseWriter) {
    self.database = database
    configurationStore = ConfigurationStore(database: database)
    ruleStore = RuleStore(database: database)
    spaceStore = SpaceStore(database: database)
    captureStore = CaptureStore(database: database, route: route)
    executor = StoreExecutor(database: database)
  }

  @discardableResult
  private func perform(_ command: StoreCommand) throws -> StoreReply {
    guard let remote else { return try executor.execute(command) }
    let reply = remote(command)
    if case let .failed(failure) = reply {
      throw failure.error
    }
    return reply
  }

  private func send(_ command: StoreCommand) {
    _ = try? perform(command)
  }

  private static let unexpectedReply: StoreUnavailable = .unexpectedReply

  public static func inMemory() -> PersistenceManager {
    do {
      let manager = try PersistenceManager(database: LensDatabase.makeTemporary())
      manager.ensureDefaultSpace()
      return manager
    } catch {
      fatalError("Temporary SQLite database initialization failed: \(error)")
    }
  }

  public func loadConfiguration() -> ProxyConfiguration {
    configurationStore.loadConfiguration()
  }

  public func saveConfiguration(_ config: ProxyConfiguration) {
    send(.saveConfiguration(config))
  }

  public func persistConfiguration(_ config: ProxyConfiguration) throws {
    try perform(.persistConfiguration(config))
  }

  public func loadActiveSpaceId() -> UUID {
    configurationStore.loadActiveSpaceId()
  }

  public func saveActiveSpaceId(_ id: UUID) {
    send(.saveActiveSpaceId(id))
  }

  public func persistActiveSpaceId(_ id: UUID) throws {
    try perform(.persistActiveSpaceId(id))
  }

  public func setTeamPin(_ pin: TeamPin?, space: UUID, user: UUID) throws {
    try perform(.teamPin(pin, space: space, user: user)).checked()
  }

  public func loadSpaces() -> [Space] {
    spaceStore.loadSpaces()
  }

  public func reloadSpaces() throws -> [Space] {
    try spaceStore.reloadSpaces()
  }

  public func saveSpace(_ space: Space) {
    send(.saveSpace(space))
  }

  @discardableResult
  public func saveSpaceMetadata(_ space: Space) throws -> Space {
    guard case let .space(saved) = try perform(.saveSpaceMetadata(space)) else { throw Self.unexpectedReply }
    return saved
  }

  public func saveSpaceTheme(_ data: Data?, forSpace id: UUID) {
    send(.saveSpaceTheme(data, space: id))
  }

  @discardableResult
  public func saveSpaceThemeData(_ themeData: Data, forSpace spaceID: UUID) throws -> Space {
    guard case let .space(saved) = try perform(.saveSpaceThemeData(themeData, space: spaceID)) else {
      throw Self.unexpectedReply
    }
    return saved
  }

  @discardableResult
  public func createPersonalSpace(_ space: Space, themeData: Data) throws -> Space {
    guard case let .space(created) = try perform(.createPersonalSpace(space, themeData: themeData)) else {
      throw Self.unexpectedReply
    }
    return created
  }

  @discardableResult
  public func saveSpaceThemeCommand(_ data: Data?, forSpace id: UUID) throws -> Data? {
    guard case let .theme(saved) = try perform(.saveSpaceThemeCommand(data, space: id)) else {
      throw Self.unexpectedReply
    }
    return saved
  }

  public func loadSpaceThemes() -> [UUID: Data] {
    spaceStore.loadSpaceThemes()
  }

  public func reloadSpaceThemes() throws -> [UUID: Data] {
    try spaceStore.reloadSpaceThemes()
  }

  public func contents(ofSpace spaceId: UUID) -> SpaceContents? {
    spaceStore.contents(ofSpace: spaceId)
  }

  public func deleteSpace(_ spaceId: UUID) {
    send(.deleteSpace(spaceId))
  }

  @discardableResult
  public func deletePersonalSpace(_ spaceID: UUID) throws -> [Space] {
    guard case let .spaces(remaining) = try perform(.deletePersonalSpace(spaceID)) else { throw Self.unexpectedReply }
    return remaining
  }

  @discardableResult
  public func reorderSpacePreferences(_ orderedSpaceIDs: [UUID]) throws -> [Space] {
    guard case let .spaces(ordered) = try perform(.reorderSpacePreferences(orderedSpaceIDs)) else {
      throw Self.unexpectedReply
    }
    return ordered
  }

  public func ensureDefaultSpace() {
    send(.ensureDefaultSpace)
  }

  public func normalizeWorkspaceSortOrders() {
    send(.normalizeWorkspaceSortOrders)
  }

  public func prepareRuleOrder() {
    send(.prepareRuleOrder)
  }

  public func loadRuleTree(forSpace spaceId: UUID) throws -> RuleTree {
    try ruleStore.loadRuleTree(forSpace: spaceId)
  }

  public func createRuleFolder(
    id: UUID,
    name: String,
    parentFolderID: UUID?,
    isAgentFolder: Bool = false,
    inSpace spaceId: UUID,
  ) throws {
    try perform(.createRuleFolder(
      id: id,
      name: name,
      parentFolderID: parentFolderID,
      isAgentFolder: isAgentFolder,
      space: spaceId,
    ))
  }

  public func moveRuleTreeItem(_ item: RuleTree.Item, toFolder folderID: UUID?, at index: Int, inSpace spaceId: UUID) throws {
    try perform(.moveRuleTreeItem(item, toFolder: folderID, index: index, space: spaceId))
  }

  public func placeRules(_ placements: [RulePlacement], inSpace spaceId: UUID) throws {
    try perform(.placeRules(placements, space: spaceId))
  }

  public func renameRuleFolder(id: UUID, name: String, inSpace spaceId: UUID) throws {
    try perform(.renameRuleFolder(id: id, name: name, space: spaceId))
  }

  public func setRuleFolderEnabled(id: UUID, isEnabled: Bool, inSpace spaceId: UUID) throws {
    try perform(.setRuleFolderEnabled(id: id, isEnabled: isEnabled, space: spaceId))
  }

  public func setRuleDevices(_ devices: [RuleDevice]?, for item: RuleTree.Item, inSpace spaceId: UUID) throws {
    try perform(.setRuleDevices(devices, item: item, space: spaceId))
  }

  public func deleteRuleTreeItem(_ item: RuleTree.Item, inSpace spaceId: UUID) throws {
    try perform(.deleteRuleTreeItem(item, space: spaceId))
  }

  public func rulesToRemove(_ item: RuleTree.Item, inSpace spaceId: UUID) throws -> RemovedRules {
    try ruleStore.rulesToRemove(item, inSpace: spaceId)
  }

  public func restoreRules(_ removed: RemovedRules) throws {
    try perform(.restoreRules(removed))
  }

  public func loadBreakpointRules(forSpace spaceId: UUID) -> [BreakpointRule] {
    ruleStore.loadBreakpointRules(forSpace: spaceId)
  }

  public func reloadBreakpointRules(forSpace spaceId: UUID) throws -> [BreakpointRule] {
    try ruleStore.reloadBreakpointRules(forSpace: spaceId)
  }

  @discardableResult
  public func replaceBreakpointRules(_ rules: [BreakpointRule], forSpace spaceId: UUID) throws -> [BreakpointRule] {
    guard case let .breakpointRules(committed) = try perform(.replaceBreakpointRules(rules, space: spaceId)) else {
      throw Self.unexpectedReply
    }
    return committed
  }

  public func saveBreakpointRules(_ rules: [BreakpointRule], forSpace spaceId: UUID) {
    send(.saveBreakpointRules(rules, space: spaceId))
  }

  public func loadMapLocalRules(forSpace spaceId: UUID) -> [MapLocalRule] {
    ruleStore.loadMapLocalRules(forSpace: spaceId)
  }

  public func reloadMapLocalRules(forSpace spaceId: UUID) throws -> [MapLocalRule] {
    try ruleStore.reloadMapLocalRules(forSpace: spaceId)
  }

  @discardableResult
  public func replaceMapLocalRules(_ rules: [MapLocalRule], forSpace spaceId: UUID) throws -> [MapLocalRule] {
    guard case let .mapLocalRules(committed) = try perform(.replaceMapLocalRules(rules, space: spaceId)) else {
      throw Self.unexpectedReply
    }
    return committed
  }

  @discardableResult
  public func setMapLocalFileBinding(
    _ localPath: String?,
    forRule ruleId: UUID,
    inSpace spaceId: UUID,
  ) throws -> MapLocalRule {
    guard
      case let .mapLocalRule(committed) = try perform(.setMapLocalFileBinding(localPath, rule: ruleId, space: spaceId))
    else { throw Self.unexpectedReply }
    return committed
  }

  public func loadMapLocalFileBinding(forRule ruleId: UUID, inSpace spaceId: UUID) throws -> String? {
    try ruleStore.loadMapLocalFileBinding(forRule: ruleId, inSpace: spaceId)
  }

  public func mapLocalSchemas(forSpace spaceId: UUID) throws -> [UUID: Data] {
    try ruleStore.mapLocalSchemas(forSpace: spaceId)
  }

  public func mapLocalSchema(forRule ruleId: UUID) throws -> Data? {
    try ruleStore.mapLocalSchema(forRule: ruleId)
  }

  public func setMapLocalSchemas(_ schemas: [UUID: Data?], forSpace spaceId: UUID) throws {
    try perform(.setMapLocalSchemas(schemas, space: spaceId))
  }

  public func saveMapLocalRules(_ rules: [MapLocalRule], forSpace spaceId: UUID) {
    send(.saveMapLocalRules(rules, space: spaceId))
  }

  public func loadRewriteRules(forSpace spaceId: UUID) -> [RewriteRule] {
    ruleStore.loadRewriteRules(forSpace: spaceId)
  }

  public func reloadRewriteRules(forSpace spaceId: UUID) throws -> [RewriteRule] {
    try ruleStore.reloadRewriteRules(forSpace: spaceId)
  }

  @discardableResult
  public func replaceRewriteRules(_ rules: [RewriteRule], forSpace spaceId: UUID) throws -> [RewriteRule] {
    guard case let .rewriteRules(committed) = try perform(.replaceRewriteRules(rules, space: spaceId)) else {
      throw Self.unexpectedReply
    }
    return committed
  }

  public func saveRewriteRules(_ rules: [RewriteRule], forSpace spaceId: UUID) {
    send(.saveRewriteRules(rules, space: spaceId))
  }

  public func loadRuleDigests(forSpace spaceId: UUID) -> [SpaceRuleDigest] {
    ruleStore.loadRuleDigests(forSpace: spaceId)
  }

  public func ruleCountsBySpace() -> [UUID: Int] {
    ruleStore.ruleCountsBySpace()
  }

  public func loadMutedHosts(forSpace spaceId: UUID) -> Set<String> {
    ruleStore.loadMutedHosts(forSpace: spaceId)
  }

  public func saveMutedHosts(_ hosts: Set<String>, forSpace spaceId: UUID) {
    send(.saveMutedHosts(hosts, space: spaceId))
  }

  public func persistMutedHosts(_ hosts: Set<String>, forSpace spaceId: UUID) throws {
    try perform(.persistMutedHosts(hosts, space: spaceId))
  }
}
