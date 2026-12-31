import Foundation
import LensDatabase
import LensFoundation
import LensMCPProtocol
import LensMCPServer
import LensPersistence
import ProxyEngine
import SQLiteData
import StructuredQueries

extension RuleTree {
  public func folderInfo(_ id: UUID) throws(ControlFailure) -> RuleFolderInfo {
    guard let folder = folder(id) else {
      throw ControlFailure("No folder in the active Space has id \(id.uuidString). Call list_rules for current ids.")
    }
    return RuleFolderInfo(
      id: id,
      name: folder.name,
      parentID: parent(of: .folder(id)),
      isEnabled: folder.isEnabled,
      isAgentFolder: id == agentFolderID,
    )
  }

  public var folderInventory: (folders: [RuleFolderInfo], ruleFolderIDs: [UUID: UUID]) {
    var folders = [RuleFolderInfo]()
    var ruleFolderIDs = [UUID: UUID]()
    func visit(_ parent: UUID?) {
      for item in items(in: parent) {
        switch item {
        case let .folder(id):
          if let info = try? folderInfo(id) {
            folders.append(info)
          }
          visit(id)

        case let .rule(id):
          if let parent {
            ruleFolderIDs[id] = parent
          }
        }
      }
    }
    visit(nil)
    return (folders, ruleFolderIDs)
  }

  public var deviceLimits: [UUID: DeviceLimit] {
    let rules = [RuleTree.Kind.breakpoint, .mapLocal, .rewrite].flatMap(appliedRules).map(\.id)
    let items = folderIDs.map { ($0, Item.folder($0)) } + rules.map { ($0, Item.rule($0)) }
    var limits = [UUID: DeviceLimit]()
    for (id, item) in items {
      if let folder = folderChoosingDevices(above: item) {
        limits[id] = DeviceLimit(devices: folder.devices ?? [], folderID: folder.id)
      } else if let devices = ownDevices(of: item) {
        limits[id] = DeviceLimit(devices: devices)
      }
    }
    return limits
  }

  public var inactiveRuleIDs: Set<UUID> {
    var inactive = Set<UUID>()
    for kind in [RuleTree.Kind.breakpoint, .mapLocal, .rewrite] {
      inactive.formUnion(appliedRules(kind).filter { !$0.isActive }.map(\.id))
    }
    return inactive
  }
}

extension SessionSummary {
  public init(_ run: CaptureRunSummary) {
    self.init(
      id: run.id,
      name: run.name,
      kind: run.sessionType == .recorded ? .recording : .snapshot,
      startedAt: run.startedAt,
      completedAt: run.completedAt,
      transactionCount: run.transactionCount,
      tags: run.tags,
      environment: run.environment,
      device: run.deviceLabel,
      notes: run.notes,
      ruleCount: run.ruleCount,
      isPinned: run.isPinned,
    )
  }
}

extension LensRulesFile {
  public init?(
    tree: RuleTree,
    breakpoints: [BreakpointRule],
    mapLocal: [MapLocalRule],
    rewrite: [RewriteRule],
    folderID: UUID? = nil,
  ) {
    func rule(_ id: UUID) -> AnyRule? {
      breakpoints.first { $0.id == id }.map(AnyRule.breakpoint)
        ?? mapLocal.first { $0.id == id }.map(AnyRule.mapLocal)
        ?? rewrite.first { $0.id == id }.map(AnyRule.rewrite)
    }
    func entry(_ folder: RuleTree.Folder) -> LensRulesFile.Folder {
      LensRulesFile.Folder(
        name: folder.name,
        isEnabled: folder.isEnabled,
        limitsToDevices: folder.devices != nil,
        items: items(in: folder.id),
      )
    }
    func items(in parent: UUID?) -> [LensRulesFile.Item] {
      tree.items(in: parent).compactMap { item in
        switch item {
        case let .folder(id):
          tree.folder(id).map { .folder(entry($0)) }
        case let .rule(id):
          rule(id).map(LensRulesFile.Item.rule)
        }
      }
    }
    guard let folderID else {
      self.init(items: items(in: nil))
      markLimitedRules(in: tree)
      return
    }
    guard let folder = tree.folder(folderID) else { return nil }
    var exported = entry(folder)
    exported.limitsToDevices = tree.devices(of: .folder(folderID)) != nil
    self.init(items: [.folder(exported)])
    markLimitedRules(in: tree)
  }

  private mutating func markLimitedRules(in tree: RuleTree) {
    limitedRuleIDs = Set(rules.map(\.id).filter { tree.rule($0)?.devices != nil })
  }
}

public nonisolated enum RequestLibraryReads {
  public static func environments(inSpace spaceID: UUID, db: Database) throws -> [RequestEnvironment] {
    try RequestEnvironmentStore.environments(inSpace: spaceID, db: db)
      .map { RequestEnvironment(id: $0.id, name: $0.name) }
  }

  public static func collections(inSpace spaceID: UUID, db: Database) throws -> [RequestCollection] {
    let tree = try CollectionStore.tree(forSpace: spaceID, db: db)
    func ordered(_ parent: UUID?) -> [UUID] {
      tree.items(in: parent).flatMap { item -> [UUID] in
        guard case let .collection(id) = item else { return [] }
        return [id] + ordered(id)
      }
    }
    let rows = try SavedRequest
      .join(SavedRequestCollection.all) { $0.collectionId.eq($1.id) }
      .where { _, collections in collections.spaceId.eq(spaceID) }
      .order { requests, _ in (requests.sortOrder, requests.createdAtTimeInterval, requests.id) }
      .select { requests, _ in requests }
      .fetchAll(db)
    let requestAuths = try RequestAuthStore.requestAuths(inSpace: spaceID, db: db)
    let captures = try RequestVariableStore.captures(inSpace: spaceID, db: db)
    let unchecked = try RequestUncheckedStore.rows(inSpace: spaceID, db: db)
    let requests = try Dictionary(
      grouping: rows.map { row in
        try record(
          row,
          auth: requestAuths[row.id],
          captures: captures[row.id] ?? [],
          unchecked: unchecked[row.id] ?? UncheckedRows(),
        )
      },
      by: \.collectionID,
    )
    let headers = try CollectionHeaderStore.headers(inSpace: spaceID, db: db)
    let auths = try RequestAuthStore.collectionAuths(inSpace: spaceID, db: db)
    let refreshes = try CollectionRefreshStore.settings(inSpace: spaceID, db: db)
    return ordered(nil).compactMap { id in
      tree.collection(id).map {
        RequestCollection(
          id: id,
          parentID: tree.parent(of: .collection(id)),
          name: $0.name,
          requests: requests[id] ?? [],
          headers: (headers[id] ?? []).map { OrderedHeader(name: $0.name, value: $0.value) },
          inheritedHeaders: CollectionHeaderStore.inherited(inCollection: id, tree: tree, lists: headers).map {
            InheritedRequestHeader(name: $0.name, value: $0.value, collectionID: $0.collectionID)
          },
          refreshRequestID: refreshes[id]?.requestID,
          loginRequestID: refreshes[id]?.loginID,
          inheritedRefresh: UnauthorizedRefresh.target(forRequest: nil, path: tree.path(to: id), settings: refreshes)
            .flatMap { tree.request($0.requestID) == nil ? nil : $0 }
            .map {
              InheritedRefreshRequest(
                requestID: $0.requestID,
                loginRequestID: $0.loginID.flatMap { tree.request($0) == nil ? nil : $0 },
                collectionID: $0.collectionID,
              )
            },
          auth: auths[id],
          inheritedAuth: RequestAuthStore.inheritance(inCollection: id, tree: tree, lists: headers, auths: auths).auth
            .map {
              InheritedRequestAuth(
                auth: $0.auth,
                collectionID: $0.collectionID,
                isReplacedByHeader: $0.isReplacedByHeader,
              )
            },
        )
      }
    }
  }

  public static func record(
    _ row: SavedRequest,
    auth: RequestAuth? = nil,
    captures: [VariableCapture] = [],
    unchecked: UncheckedRows = .init(),
  ) throws -> SavedRequestRecord {
    let headers = try JSONDecoder().decode([OrderedRequestHeader].self, from: row.headersData)
    return SavedRequestRecord(
      id: row.id,
      collectionID: row.collectionId,
      name: row.name,
      method: row.method,
      url: row.urlString,
      headers: headers.map { OrderedHeader(name: $0.name, value: $0.value) },
      body: row.bodyData,
      auth: auth,
      saveFromResponse: captures.map(SaveFromResponseRule.init),
      unchecked: UncheckedRequestRows(unchecked),
    )
  }
}

extension UncheckedRequestRows {
  nonisolated init(_ rows: UncheckedRows) {
    self.init(
      query: Self.decoded(rows.parameters, .template),
      headers: rows.headers.map { OrderedHeader(name: $0.name, value: $0.value) },
      form: Self.decoded(rows.fields, .form),
    )
  }

  private nonisolated static func decoded(
    _ pairs: [UncheckedRows.Pair],
    _ spelling: RequestQuery.Spelling,
  ) -> [OrderedHeader] {
    pairs.map { pair in
      let row = pair.decoded(spelling)
      return OrderedHeader(name: row.name, value: row.value)
    }
  }
}

extension SaveFromResponseRule {
  nonisolated init(_ capture: VariableCapture) {
    let source: Source =
      switch capture.kind {
      case .jsonPath: .json
      case .header: .header
      case .cookie: .cookie
      }
    self.init(id: capture.id, variable: capture.variable, source: source, expression: capture.expression)
  }
}

extension VariableCapture {
  nonisolated init(_ rule: SaveFromResponseRule) {
    let kind: Kind =
      switch rule.source {
      case .json: .jsonPath
      case .header: .header
      case .cookie: .cookie
      }
    self.init(id: rule.id, variable: rule.variable, kind: kind, expression: rule.expression)
  }
}

public struct RuleLists {
  public var breakpoints: [BreakpointRule]
  public var mapLocal: [MapLocalRule]
  public var rewrite: [RewriteRule]

  public init(breakpoints: [BreakpointRule], mapLocal: [MapLocalRule], rewrite: [RewriteRule]) {
    self.breakpoints = breakpoints
    self.mapLocal = mapLocal
    self.rewrite = rewrite
  }

  public func rule(id: UUID) -> AnyRule? {
    breakpoints.first { $0.id == id }.map(AnyRule.breakpoint)
      ?? mapLocal.first { $0.id == id }.map(AnyRule.mapLocal)
      ?? rewrite.first { $0.id == id }.map(AnyRule.rewrite)
  }

  public mutating func append(_ rule: AnyRule) {
    switch rule {
    case let .breakpoint(rule): breakpoints.append(rule)
    case let .mapLocal(rule): mapLocal.append(rule)
    case let .rewrite(rule): rewrite.append(rule)
    }
  }

  public mutating func setEnabled(_ enabled: Bool, id: UUID) -> AnyRule? {
    if let index = breakpoints.firstIndex(where: { $0.id == id }) {
      breakpoints[index].isEnabled = enabled
      return .breakpoint(breakpoints[index])
    }
    if let index = mapLocal.firstIndex(where: { $0.id == id }) {
      mapLocal[index].isEnabled = enabled
      return .mapLocal(mapLocal[index])
    }
    if let index = rewrite.firstIndex(where: { $0.id == id }) {
      rewrite[index].isEnabled = enabled
      return .rewrite(rewrite[index])
    }
    return nil
  }

  public mutating func remove(id: UUID) -> AnyRule? {
    if let index = breakpoints.firstIndex(where: { $0.id == id }) {
      return .breakpoint(breakpoints.remove(at: index))
    }
    if let index = mapLocal.firstIndex(where: { $0.id == id }) {
      return .mapLocal(mapLocal.remove(at: index))
    }
    if let index = rewrite.firstIndex(where: { $0.id == id }) {
      return .rewrite(rewrite.remove(at: index))
    }
    return nil
  }
}

extension AnyRule {
  public var kindLabel: String {
    switch self {
    case .breakpoint: "Breakpoint"
    case .mapLocal: "Map Local"
    case .rewrite: "Rewrite"
    }
  }
}

extension CapturedRuleSet {
  public static func applied(
    breakpoints: [BreakpointRule],
    mapLocal: [MapLocalRule],
    rewrite: [RewriteRule],
    inactiveIDs: Set<UUID>,
    tree: RuleTree?,
    breakpointsArmed: Bool,
  ) -> CapturedRuleSet {
    let breakpointRules = breakpointsArmed
      ? breakpoints.filter {
        $0.isEnabled && !inactiveIDs.contains($0.id) && ($0.interceptRequest || $0.interceptResponse)
      }
      : []
    let rewriteRules = rewrite.filter {
      $0.isEnabled && !inactiveIDs.contains($0.id) && $0.actions.contains(where: \.isActionable)
    }
    let mapLocalRules = mapLocal.filter { $0.isEnabled && !inactiveIDs.contains($0.id) }
    let ids = breakpointRules.map(\.id) + rewriteRules.map(\.id) + mapLocalRules.map(\.id)
    let folderPaths = ids.reduce(into: [UUID: String]()) { paths, id in
      paths[id] = tree?.folderPath(ofRule: id)
    }
    return CapturedRuleSet(
      rewriteRules: rewriteRules,
      mapLocalRules: mapLocalRules,
      breakpointRules: breakpointRules,
      folderPaths: folderPaths,
    )
  }
}

extension CaptureMetadata {
  public init(_ metadata: SessionMetadata) {
    self.init(
      name: metadata.name ?? "",
      tags: metadata.tags,
      environment: metadata.environment ?? "",
      deviceLabel: metadata.device ?? "",
      notes: metadata.notes ?? "",
    )
  }
}

extension MapLocalRule {
  public init(replaying transaction: HttpTransaction, with overrides: MapLocalOverrides) throws(ControlFailure) {
    self.init(replaying: transaction)
    if let name = overrides.name {
      self.name = name
    }
    if let body = overrides.body {
      responseSource = .inlineBody
      responseBody = body
    }
    guard responseSource == .inlineBody else {
      throw ControlFailure("That response body isn't text, so pass `body` with the response the mock should serve.")
    }
    if let status = overrides.statusCode {
      statusCode = status
    }
    if let contentType = overrides.contentType {
      responseContentType = contentType
    }
    if let headers = overrides.headers {
      responseHeaders = headers.map { ($0.name, $0.value) }
    }
    matchLimit = overrides.matchLimit
  }
}

extension AnyRule {
  public var kind: RuleTree.Kind {
    switch self {
    case .breakpoint: .breakpoint
    case .mapLocal: .mapLocal
    case .rewrite: .rewrite
    }
  }

  public func withEnabled(_ enabled: Bool) -> AnyRule {
    switch self {
    case var .breakpoint(rule):
      rule.isEnabled = enabled
      return .breakpoint(rule)

    case var .mapLocal(rule):
      rule.isEnabled = enabled
      return .mapLocal(rule)

    case var .rewrite(rule):
      rule.isEnabled = enabled
      return .rewrite(rule)
    }
  }
}

@MainActor
public struct RuleImport {
  public var createFolder: (_ id: UUID, _ name: String, _ parentID: UUID?) async -> Bool
  public var setFolderEnabled: (_ id: UUID, _ isEnabled: Bool) async -> Bool
  public var rules: () -> RuleLists
  public var save: (_ lists: RuleLists, _ kinds: Set<RuleTree.Kind>) async -> Bool
  public var itemCount: (_ folderID: UUID) -> Int
  public var moveRule: (_ ruleID: UUID, _ folderID: UUID, _ index: Int) async -> Bool
  public var limitToDevices: (_ item: RuleTree.Item) async -> Bool
  public var placeRules: (([RulePlacement]) async -> Bool)?

  public init(
    createFolder: @escaping (_ id: UUID, _ name: String, _ parentID: UUID?) async -> Bool,
    setFolderEnabled: @escaping (_ id: UUID, _ isEnabled: Bool) async -> Bool,
    rules: @escaping () -> RuleLists,
    save: @escaping (_ lists: RuleLists, _ kinds: Set<RuleTree.Kind>) async -> Bool,
    itemCount: @escaping (_ folderID: UUID) -> Int,
    moveRule: @escaping (_ ruleID: UUID, _ folderID: UUID, _ index: Int) async -> Bool,
    limitToDevices: @escaping (_ item: RuleTree.Item) async -> Bool,
    placeRules: (([RulePlacement]) async -> Bool)? = nil,
  ) {
    self.placeRules = placeRules
    self.limitToDevices = limitToDevices
    self.createFolder = createFolder
    self.setFolderEnabled = setFolderEnabled
    self.rules = rules
    self.save = save
    self.itemCount = itemCount
    self.moveRule = moveRule
  }

  public func run(_ file: LensRulesFile, named name: String, inFolder parentID: UUID?) async -> UUID? {
    let copies = file.withNewRuleIDs()
    let folderID = UUID()
    guard
      await createFolder(folderID, "Imported – \(name)", parentID),
      await setFolderEnabled(folderID, false)
    else { return nil }

    var placements = [(rule: AnyRule, folderID: UUID)]()
    func createFolders(_ items: [LensRulesFile.Item], in parent: UUID) async -> Bool {
      for item in items {
        switch item {
        case let .folder(folder):
          let id = UUID()
          guard await createFolder(id, folder.name, parent) else { return false }
          if !folder.isEnabled, await !setFolderEnabled(id, false) {
            return false
          }
          if folder.limitsToDevices, await !limitToDevices(.folder(id)) {
            return false
          }
          guard await createFolders(folder.items, in: id) else { return false }

        case let .rule(rule):
          placements.append((rule, parent))
        }
      }
      return true
    }
    guard await createFolders(copies.items, in: folderID) else { return nil }

    var lists = rules()
    for placement in placements {
      lists.append(placement.rule.withEnabled(false))
    }
    guard await save(lists, Set(placements.map(\.rule.kind))) else { return nil }
    if let placeRules {
      let all = placements.map { RulePlacement(ruleID: $0.rule.id, folderID: $0.folderID) }
      guard await placeRules(all) else { return nil }
    } else {
      for placement in placements {
        guard await moveRule(placement.rule.id, placement.folderID, itemCount(placement.folderID)) else { return nil }
      }
    }

    for placement in placements where copies.limitedRuleIDs.contains(placement.rule.id) {
      guard await limitToDevices(.rule(placement.rule.id)) else { return nil }
    }

    let switchedOn = placements.filter(\.rule.isEnabled)
    guard !switchedOn.isEmpty else { return folderID }
    lists = rules()
    for placement in switchedOn {
      _ = lists.setEnabled(true, id: placement.rule.id)
    }
    guard await save(lists, Set(switchedOn.map(\.rule.kind))) else { return nil }
    return folderID
  }
}
