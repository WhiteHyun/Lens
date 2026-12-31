import Foundation
import LensFoundation
import ProxyEngine
import SQLiteData
import StructuredQueries

public nonisolated enum RuleReads {
  public static func breakpointRules(forSpace spaceId: UUID, db: Database, tree: RuleTree? = nil) throws -> [BreakpointRule] {
    try inTreeOrder(
      BreakpointRuleRecord.where { $0.spaceId.eq(spaceId) }.fetchAll(db),
      kind: .breakpoint,
      in: tree ?? ruleTree(forSpace: spaceId, db: db),
    )
    .map { $0.toBreakpointRule() }
  }

  public static func mapLocalRules(forSpace spaceId: UUID, db: Database, tree: RuleTree? = nil) throws -> [MapLocalRule] {
    let records = try inTreeOrder(
      MapLocalRuleRecord.where { $0.spaceId.eq(spaceId) }.fetchAll(db),
      kind: .mapLocal,
      in: tree ?? ruleTree(forSpace: spaceId, db: db),
    )
    let bindings = try MapLocalFileBindingRecord.fetchAll(db).reduce(into: [:]) {
      $0[$1.id] = $1.localPath
    }
    return records.map { $0.toMapLocalRule(localPath: bindings[$0.id] ?? "") }
  }

  public static func ruleIDs(among ids: Set<UUID>, db: Database) throws -> Set<UUID> {
    let wanted = Array(ids)
    let breakpoints = try BreakpointRuleRecord.where { $0.id.in(wanted) }.select(\.id).fetchAll(db)
    let mapLocal = try MapLocalRuleRecord.where { $0.id.in(wanted) }.select(\.id).fetchAll(db)
    let rewrite = try RewriteRuleRecord.where { $0.id.in(wanted) }.select(\.id).fetchAll(db)
    let own = Set(breakpoints + mapLocal + rewrite)
    guard own != ids else { return own }
    return try own.union(TeamPin.ruleIDs(db: db).intersection(ids))
  }

  public static func mapLocalRuleIDsWithMatchLimit(db: Database) throws -> Set<UUID> {
    let rows: [(UUID, Int?)] = try MapLocalRuleRecord.select { ($0.id, $0.matchLimit) }.fetchAll(db)
    var limited = Set<UUID>()
    for case let (id, .some) in rows {
      limited.insert(id)
    }
    return limited
  }

  public static func mapLocalSchemas(forSpace spaceId: UUID, db: Database) throws -> [UUID: Data] {
    let ruleIDs = try MapLocalRuleRecord.where { $0.spaceId.eq(spaceId) }.select(\.id).fetchAll(db)
    var schemas = [UUID: Data]()
    for ruleID in ruleIDs {
      schemas[ruleID] = try MapLocalRuleSchemaRecord.find(ruleID).fetchOne(db)?.schemaData
    }
    return schemas
  }

  public static func rewriteRules(forSpace spaceId: UUID, db: Database, tree: RuleTree? = nil) throws -> [RewriteRule] {
    try inTreeOrder(
      RewriteRuleRecord.where { $0.spaceId.eq(spaceId) }.fetchAll(db),
      kind: .rewrite,
      in: tree ?? ruleTree(forSpace: spaceId, db: db),
    )
    .map { $0.toRewriteRule() }
  }

  static func inTreeOrder<Record: Identifiable>(
    _ records: [Record],
    kind: RuleTree.Kind,
    in tree: RuleTree,
  ) -> [Record] where Record.ID == UUID {
    let position = Dictionary(
      tree.appliedRules(kind).enumerated().map { ($1.id, $0) },
      uniquingKeysWith: { first, _ in first },
    )
    return records.sorted { (position[$0.id] ?? .max) < (position[$1.id] ?? .max) }
  }

  public static func ruleTree(forSpace spaceId: UUID, db: Database) throws -> RuleTree {
    let chosen = try Dictionary(
      RuleDeviceRecord.fetchAll(db).map { ($0.id, $0.devices) },
      uniquingKeysWith: { first, _ in first },
    )
    func devices(_ id: UUID, limited: Bool?) -> [RuleDevice]? {
      limited == true ? chosen[id] ?? [] : nil
    }
    let folders = try RuleFolderRecord.where { $0.spaceId.eq(spaceId) }.fetchAll(db).map {
      RuleTree.Folder(
        id: $0.id,
        parentFolderID: $0.parentFolderId,
        name: $0.name,
        sortOrder: $0.sortOrder,
        isEnabled: $0.isEnabled,
        isAgentFolder: $0.isAgentFolder,
        createdAt: $0.createdAtTimeInterval,
        devices: devices($0.id, limited: $0.limitsToDevices),
      )
    }
    func rules(_ kind: RuleTree.Kind, _ rows: [(UUID, UUID?, Int, Bool, Bool?)]) -> [RuleTree.Rule] {
      rows.map {
        RuleTree.Rule(
          id: $0.0,
          kind: kind,
          folderID: $0.1,
          sortOrder: $0.2,
          isEnabled: $0.3,
          devices: devices($0.0, limited: $0.4),
        )
      }
    }
    let mapLocal = try MapLocalRuleRecord.where { $0.spaceId.eq(spaceId) }
      .select { ($0.id, $0.folderId, $0.sortOrder, $0.isEnabled, $0.limitsToDevices) }
      .fetchAll(db)
    let rewrite = try RewriteRuleRecord.where { $0.spaceId.eq(spaceId) }
      .select { ($0.id, $0.folderId, $0.sortOrder, $0.isEnabled, $0.limitsToDevices) }
      .fetchAll(db)
    let breakpoints = try BreakpointRuleRecord.where { $0.spaceId.eq(spaceId) }
      .select { ($0.id, $0.folderId, $0.sortOrder, $0.isEnabled, $0.limitsToDevices) }
      .fetchAll(db)
    return RuleTree(
      folders: folders,
      rules: rules(.mapLocal, mapLocal) + rules(.rewrite, rewrite) + rules(.breakpoint, breakpoints),
    )
  }

  public static func activeRules(forSpace spaceId: UUID, db: Database) throws -> ActiveRules {
    let tree = try ruleTree(forSpace: spaceId, db: db)
    return try ActiveRules(
      spaceID: spaceId,
      breakpoints: breakpointRules(forSpace: spaceId, db: db, tree: tree),
      mapLocal: mapLocalRules(forSpace: spaceId, db: db, tree: tree),
      rewrite: rewriteRules(forSpace: spaceId, db: db, tree: tree),
      tree: tree,
    )
  }
}

public nonisolated struct ActiveRules: Sendable {
  public let spaceID: UUID
  public let breakpoints: [BreakpointRule]
  public let mapLocal: [MapLocalRule]
  public let rewrite: [RewriteRule]
  public let tree: RuleTree

  public init(
    spaceID: UUID,
    breakpoints: [BreakpointRule],
    mapLocal: [MapLocalRule],
    rewrite: [RewriteRule],
    tree: RuleTree,
  ) {
    self.spaceID = spaceID
    self.breakpoints = breakpoints
    self.mapLocal = mapLocal
    self.rewrite = rewrite
    self.tree = tree
  }
}
