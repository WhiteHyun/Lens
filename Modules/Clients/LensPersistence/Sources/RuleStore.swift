import Foundation
import LensDatabase
import LensFoundation
import os.log
import ProxyEngine
import SpaceManagementClient
import SQLiteData
import StructuredQueries

public nonisolated enum RulePersistenceError: Error, Equatable, CatalogError, Codable, Sendable {
  case duplicateRuleIdentifier
  case mapLocalRuleUnavailable
  case mapLocalRuleRequiresLocalFile
  case ruleBelongsToAnotherSpace
  case ruleFolderUnavailable
  case ruleTreeItemUnavailable
  case folderCannotContainItself
  case agentFolderIsFixed

  public func description(in locale: Locale) -> String {
    switch self {
    case .duplicateRuleIdentifier:
      catalogText("The rule list contains a duplicate identifier.", in: locale)
    case .mapLocalRuleUnavailable:
      catalogText("The Map Local rule is no longer available in this Space.", in: locale)
    case .mapLocalRuleRequiresLocalFile:
      catalogText("Choose File is only available for a file-backed Map Local rule.", in: locale)
    case .ruleBelongsToAnotherSpace:
      catalogText("A rule belongs to a different Space.", in: locale)
    case .ruleFolderUnavailable:
      catalogText("The folder is no longer available in this Space.", in: locale)
    case .ruleTreeItemUnavailable:
      catalogText("The rule or folder is no longer available in this Space.", in: locale)
    case .folderCannotContainItself:
      catalogText("A folder can't move into itself or a folder inside it.", in: locale)
    case .agentFolderIsFixed:
      catalogText("The Agent changes folder keeps its name and place, so agents' rules stay in one spot.", in: locale)
    }
  }
}

public nonisolated struct RuleStore: Sendable {
  private let database: any DatabaseWriter
  private nonisolated static let logger: Logger = .init(
    subsystem: "com.whitehyun.Lens",
    category: "RuleStore",
  )

  public init(database: any DatabaseWriter) {
    self.database = database
  }

  public func loadBreakpointRules(forSpace spaceId: UUID) -> [BreakpointRule] {
    do {
      return try reloadBreakpointRules(forSpace: spaceId)
    } catch {
      Self.logger.error("Failed to load breakpoint rules: \(error)")
      return []
    }
  }

  public func reloadBreakpointRules(forSpace spaceId: UUID) throws -> [BreakpointRule] {
    try database.read { db in
      try RuleReads.breakpointRules(forSpace: spaceId, db: db)
    }
  }

  @discardableResult
  public func replaceBreakpointRules(_ rules: [BreakpointRule], forSpace spaceId: UUID) throws -> [BreakpointRule] {
    let unplaced = rules.enumerated().map {
      BreakpointRuleRecord(from: $0.element, sortOrder: $0.offset, spaceId: spaceId)
    }
    try Self.validateUniqueIdentifiers(unplaced.map(\.id))
    return try database.write { db in
      try Self.validateBreakpointOwnership(unplaced, spaceId: spaceId, db: db)
      let records = try Self.place(unplaced, kind: .breakpoint, spaceId: spaceId, db: db)
      let existing = try BreakpointRuleRecord.where { $0.spaceId.eq(spaceId) }.fetchAll(db)
      let desiredIDs = Set(records.map(\.id))
      for record in existing where !desiredIDs.contains(record.id) {
        try BreakpointRuleRecord.find(record.id).delete().execute(db)
      }
      let existingByID = Dictionary(uniqueKeysWithValues: existing.map { ($0.id, $0) })
      for record in records where existingByID[record.id] != record {
        try BreakpointRuleRecord.upsert { record }.execute(db)
      }
      return try RuleReads.breakpointRules(forSpace: spaceId, db: db)
    }
  }

  public func saveBreakpointRules(_ rules: [BreakpointRule], forSpace spaceId: UUID) {
    do {
      try replaceBreakpointRules(rules, forSpace: spaceId)
    } catch {
      Self.logger.error("Failed to save breakpoint rules: \(error)")
    }
  }

  public func loadMapLocalRules(forSpace spaceId: UUID) -> [MapLocalRule] {
    do {
      return try reloadMapLocalRules(forSpace: spaceId)
    } catch {
      Self.logger.error("Failed to load map local rules: \(error)")
      return []
    }
  }

  public func reloadMapLocalRules(forSpace spaceId: UUID) throws -> [MapLocalRule] {
    try database.read { db in
      try RuleReads.mapLocalRules(forSpace: spaceId, db: db)
    }
  }

  @discardableResult
  public func replaceMapLocalRules(_ rules: [MapLocalRule], forSpace spaceId: UUID) throws -> [MapLocalRule] {
    let unplaced = rules.enumerated().map {
      MapLocalRuleRecord(from: $0.element, sortOrder: $0.offset, spaceId: spaceId)
    }
    try Self.validateUniqueIdentifiers(unplaced.map(\.id))
    return try database.write { db in
      try Self.validateMapLocalOwnership(unplaced, spaceId: spaceId, db: db)
      let records = try Self.place(unplaced, kind: .mapLocal, spaceId: spaceId, db: db)
      let existing = try MapLocalRuleRecord.where { $0.spaceId.eq(spaceId) }.fetchAll(db)
      let desiredIDs = Set(records.map(\.id))
      for record in existing where !desiredIDs.contains(record.id) {
        try MapLocalRuleRecord.find(record.id).delete().execute(db)
      }
      let existingByID = Dictionary(uniqueKeysWithValues: existing.map { ($0.id, $0) })
      for record in records where existingByID[record.id] != record {
        try MapLocalRuleRecord.upsert { record }.execute(db)
      }
      return try RuleReads.mapLocalRules(forSpace: spaceId, db: db)
    }
  }

  @discardableResult
  public func setMapLocalFileBinding(
    _ localPath: String?,
    forRule ruleId: UUID,
    inSpace spaceId: UUID,
  ) throws -> MapLocalRule {
    try database.write { db in
      guard
        let record = try MapLocalRuleRecord.find(ruleId).fetchOne(db),
        record.spaceId == spaceId
      else { throw RulePersistenceError.mapLocalRuleUnavailable }

      let normalizedPath = localPath?.trimmingCharacters(in: .whitespacesAndNewlines)
      let resolvedPath = normalizedPath.flatMap { $0.isEmpty ? nil : localPath }
      if resolvedPath != nil, ResponseSource(rawValue: record.responseSourceRawValue) != .localFile {
        throw RulePersistenceError.mapLocalRuleRequiresLocalFile
      }

      if let resolvedPath {
        let binding = MapLocalFileBindingRecord(id: ruleId, localPath: resolvedPath)
        if try MapLocalFileBindingRecord.find(ruleId).fetchOne(db) != binding {
          try MapLocalFileBindingRecord.upsert { binding }.execute(db)
        }
      } else {
        try MapLocalFileBindingRecord.find(ruleId).delete().execute(db)
      }
      return record.toMapLocalRule(localPath: resolvedPath ?? "")
    }
  }

  public func loadMapLocalFileBinding(forRule ruleId: UUID, inSpace spaceId: UUID) throws -> String? {
    try database.read { db in
      guard
        let record = try MapLocalRuleRecord.find(ruleId).fetchOne(db),
        record.spaceId == spaceId
      else { throw RulePersistenceError.mapLocalRuleUnavailable }
      return try MapLocalFileBindingRecord.find(ruleId).fetchOne(db)?.localPath
    }
  }

  public func mapLocalSchemas(forSpace spaceId: UUID) throws -> [UUID: Data] {
    try database.read { db in
      try RuleReads.mapLocalSchemas(forSpace: spaceId, db: db)
    }
  }

  public func mapLocalSchema(forRule ruleId: UUID) throws -> Data? {
    try database.read { db in
      try MapLocalRuleSchemaRecord.find(ruleId).fetchOne(db)?.schemaData
    }
  }

  public func setMapLocalSchemas(_ schemas: [UUID: Data?], forSpace spaceId: UUID) throws {
    try database.write { db in
      let ruleIDs = try Set(MapLocalRuleRecord.where { $0.spaceId.eq(spaceId) }.fetchAll(db).map(\.id))
      for (ruleId, schema) in schemas where ruleIDs.contains(ruleId) {
        if let schema {
          let record = MapLocalRuleSchemaRecord(id: ruleId, schemaData: schema)
          if try MapLocalRuleSchemaRecord.find(ruleId).fetchOne(db) != record {
            try MapLocalRuleSchemaRecord.upsert { record }.execute(db)
          }
        } else {
          try MapLocalRuleSchemaRecord.find(ruleId).delete().execute(db)
        }
      }
    }
  }

  public func saveMapLocalRules(_ rules: [MapLocalRule], forSpace spaceId: UUID) {
    let unplaced = rules.enumerated().map {
      MapLocalRuleRecord(from: $0.element, sortOrder: $0.offset, spaceId: spaceId)
    }
    let bindings = rules.compactMap { rule -> MapLocalFileBindingRecord? in
      let localPath = rule.localPath.trimmingCharacters(in: .whitespacesAndNewlines)
      guard rule.responseSource == .localFile, !localPath.isEmpty else { return nil }
      return MapLocalFileBindingRecord(id: rule.id, localPath: rule.localPath)
    }
    do {
      try Self.validateUniqueIdentifiers(unplaced.map(\.id))
      try database.write { db in
        try Self.validateMapLocalOwnership(unplaced, spaceId: spaceId, db: db)
        let records = try Self.place(unplaced, kind: .mapLocal, spaceId: spaceId, db: db)
        let existing = try MapLocalRuleRecord.where { $0.spaceId.eq(spaceId) }.fetchAll(db)
        let desiredIDs = Set(records.map(\.id))
        for record in existing where !desiredIDs.contains(record.id) {
          try MapLocalRuleRecord.find(record.id).delete().execute(db)
        }
        let existingByID = Dictionary(uniqueKeysWithValues: existing.map { ($0.id, $0) })
        for record in records where existingByID[record.id] != record {
          try MapLocalRuleRecord.upsert { record }.execute(db)
        }

        let existingBindings = try MapLocalFileBindingRecord.fetchAll(db)
        let existingBindingsByID = Dictionary(uniqueKeysWithValues: existingBindings.map { ($0.id, $0) })
        let desiredBindingsByID = Dictionary(uniqueKeysWithValues: bindings.map { ($0.id, $0) })
        for ruleID in desiredIDs where desiredBindingsByID[ruleID] == nil {
          try MapLocalFileBindingRecord.find(ruleID).delete().execute(db)
        }
        for binding in bindings where existingBindingsByID[binding.id] != binding {
          try MapLocalFileBindingRecord.upsert { binding }.execute(db)
        }
      }
    } catch {
      Self.logger.error("Failed to save map local rules: \(error)")
    }
  }

  public func loadRewriteRules(forSpace spaceId: UUID) -> [RewriteRule] {
    do {
      return try reloadRewriteRules(forSpace: spaceId)
    } catch {
      Self.logger.error("Failed to load rewrite rules: \(error)")
      return []
    }
  }

  public func reloadRewriteRules(forSpace spaceId: UUID) throws -> [RewriteRule] {
    try database.read { db in
      try RuleReads.rewriteRules(forSpace: spaceId, db: db)
    }
  }

  @discardableResult
  public func replaceRewriteRules(_ rules: [RewriteRule], forSpace spaceId: UUID) throws -> [RewriteRule] {
    let unplaced = rules.enumerated().map {
      RewriteRuleRecord(from: $0.element, sortOrder: $0.offset, spaceId: spaceId)
    }
    try Self.validateUniqueIdentifiers(unplaced.map(\.id))
    return try database.write { db in
      try Self.validateRewriteOwnership(unplaced, spaceId: spaceId, db: db)
      let records = try Self.place(unplaced, kind: .rewrite, spaceId: spaceId, db: db)
      let existing = try RewriteRuleRecord.where { $0.spaceId.eq(spaceId) }.fetchAll(db)
      let desiredIDs = Set(records.map(\.id))
      for record in existing where !desiredIDs.contains(record.id) {
        try RewriteRuleRecord.find(record.id).delete().execute(db)
      }
      let existingByID = Dictionary(uniqueKeysWithValues: existing.map { ($0.id, $0) })
      for record in records where existingByID[record.id] != record {
        try RewriteRuleRecord.upsert { record }.execute(db)
      }
      return try RuleReads.rewriteRules(forSpace: spaceId, db: db)
    }
  }

  public func saveRewriteRules(_ rules: [RewriteRule], forSpace spaceId: UUID) {
    do {
      try replaceRewriteRules(rules, forSpace: spaceId)
    } catch {
      Self.logger.error("Failed to save rewrite rules: \(error)")
    }
  }

  public func loadRuleDigests(forSpace spaceId: UUID) -> [SpaceRuleDigest] {
    do {
      return try database.read { db in
        let tree = try RuleReads.ruleTree(forSpace: spaceId, db: db)
        func digests(_ kind: RuleTree.Kind, _ appliedKind: AppliedRule.Kind, _ rows: [(UUID, String)]) -> [SpaceRuleDigest] {
          let names = Dictionary(rows, uniquingKeysWith: { first, _ in first })
          return tree.appliedRules(kind).compactMap { rule in
            names[rule.id].map { SpaceRuleDigest(kind: appliedKind, name: $0) }
          }
        }
        let mapLocal = try MapLocalRuleRecord.where { $0.spaceId.eq(spaceId) }.select { ($0.id, $0.name) }.fetchAll(db)
        let rewrite = try RewriteRuleRecord.where { $0.spaceId.eq(spaceId) }.select { ($0.id, $0.name) }.fetchAll(db)
        let breakpoint = try BreakpointRuleRecord.where { $0.spaceId.eq(spaceId) }.select { ($0.id, $0.name) }
          .fetchAll(db)
        return digests(.mapLocal, .mapLocal, mapLocal)
          + digests(.rewrite, .rewrite, rewrite)
          + digests(.breakpoint, .breakpoint, breakpoint)
      }
    } catch {
      Self.logger.error("Failed to load rule digests: \(error)")
      return []
    }
  }

  public func ruleCountsBySpace() -> [UUID: Int] {
    do {
      return try database.read { db in
        let groupedCounts: [[(UUID, Int)]] = try [
          BreakpointRuleRecord.group(by: \.spaceId).select { ($0.spaceId, $0.id.count()) }.fetchAll(db),
          MapLocalRuleRecord.group(by: \.spaceId).select { ($0.spaceId, $0.id.count()) }.fetchAll(db),
          RewriteRuleRecord.group(by: \.spaceId).select { ($0.spaceId, $0.id.count()) }.fetchAll(db),
        ]
        return groupedCounts.reduce(into: [:]) { counts, rows in
          for (spaceId, count) in rows {
            counts[spaceId, default: 0] += count
          }
        }
      }
    } catch {
      Self.logger.error("Failed to count rules by space: \(error)")
      return [:]
    }
  }

  public func loadMutedHosts(forSpace spaceId: UUID) -> Set<String> {
    do {
      return try database.read { db in
        try Set(MutedHostRecord.where { $0.spaceId.eq(spaceId) }.fetchAll(db).map(\.host))
      }
    } catch {
      Self.logger.error("Failed to load muted hosts: \(error)")
      return []
    }
  }

  public func saveMutedHosts(_ hosts: Set<String>, forSpace spaceId: UUID) {
    do {
      try replaceMutedHosts(hosts, forSpace: spaceId)
    } catch {
      Self.logger.error("Failed to save muted hosts: \(error)")
    }
  }

  public func replaceMutedHosts(_ hosts: Set<String>, forSpace spaceId: UUID) throws {
    let records = Set(hosts.map(MutedHostRecord.normalizedHost))
      .filter { !$0.isEmpty }
      .map { MutedHostRecord(host: $0, spaceId: spaceId) }
    try database.write { db in
      let existing = try MutedHostRecord.where { $0.spaceId.eq(spaceId) }.fetchAll(db)
      let desiredIDs = Set(records.map(\.id))
      for record in existing where !desiredIDs.contains(record.id) {
        try MutedHostRecord.find(record.id).delete().execute(db)
      }
      let existingByID = Dictionary(uniqueKeysWithValues: existing.map { ($0.id, $0) })
      for record in records where existingByID[record.id] != record {
        try MutedHostRecord.upsert { record }.execute(db)
      }
    }
  }

  private static func place<Record: PlaceableRuleRecord>(
    _ records: [Record],
    kind: RuleTree.Kind,
    spaceId: UUID,
    db: Database,
  ) throws -> [Record] {
    let tree = try RuleReads.ruleTree(forSpace: spaceId, db: db)
    let wanted = Set(records.map(\.id))
    let current = tree.appliedRules(kind).map(\.id)
    let existing = Set(current)
    let keptInTreeOrder = current.filter(wanted.contains)
    let keptInNewOrder = records.map(\.id).filter(existing.contains)
    let replacement = Dictionary(uniqueKeysWithValues: zip(keptInTreeOrder, keptInNewOrder))

    var parents: [UUID?] = [nil]
    for id in current where !parents.contains(tree.parent(of: .rule(id))) {
      parents.append(tree.parent(of: .rule(id)))
    }
    var placement = [UUID: (folderID: UUID?, sortOrder: Int)]()
    for parent in parents {
      var items = tree.items(in: parent).compactMap { item -> RuleTree.Item? in
        guard case let .rule(id) = item, tree.rule(id)?.kind == kind else { return item }
        return wanted.contains(id) ? .rule(replacement[id] ?? id) : nil
      }
      if parent == nil {
        items += records.map(\.id).filter { !existing.contains($0) }.map(RuleTree.Item.rule)
      }
      for (position, item) in items.enumerated() {
        if case let .rule(id) = item, wanted.contains(id) {
          placement[id] = (parent, position)
        }
      }
      try store(items, in: parent, tree: tree, db: db)
    }
    let limited = try Self.limitedRuleIDs(records.map(\.id), in: tree, db: db)
    return records.map { record in
      var record = record
      record.limitsToDevices = limited.contains(record.id) ? true : nil
      if let place = placement[record.id] {
        record.folderId = place.folderID
        record.sortOrder = place.sortOrder
      }
      return record
    }
  }

  private static func validateUniqueIdentifiers(_ identifiers: [UUID]) throws {
    guard Set(identifiers).count == identifiers.count else {
      throw RulePersistenceError.duplicateRuleIdentifier
    }
  }

  private static func validateBreakpointOwnership(
    _ records: [BreakpointRuleRecord],
    spaceId: UUID,
    db: Database,
  ) throws {
    for record in records {
      if let stored = try BreakpointRuleRecord.find(record.id).fetchOne(db), stored.spaceId != spaceId {
        throw RulePersistenceError.ruleBelongsToAnotherSpace
      }
    }
  }

  private static func validateMapLocalOwnership(
    _ records: [MapLocalRuleRecord],
    spaceId: UUID,
    db: Database,
  ) throws {
    for record in records {
      if let stored = try MapLocalRuleRecord.find(record.id).fetchOne(db), stored.spaceId != spaceId {
        throw RulePersistenceError.ruleBelongsToAnotherSpace
      }
    }
  }

  private static func validateRewriteOwnership(
    _ records: [RewriteRuleRecord],
    spaceId: UUID,
    db: Database,
  ) throws {
    for record in records {
      if let stored = try RewriteRuleRecord.find(record.id).fetchOne(db), stored.spaceId != spaceId {
        throw RulePersistenceError.ruleBelongsToAnotherSpace
      }
    }
  }

  public func normalizeSortOrders() {
    do {
      try database.write { db in
        for space in try SpaceRecord.fetchAll(db) where try SpaceStore.workspaceIsWritable(spaceID: space.id, db: db) {
          try Self.unifyLegacyOrder(inSpace: space.id, db: db)
          let tree = try RuleReads.ruleTree(forSpace: space.id, db: db)
          for parent in [nil] + tree.folderIDs.map(Optional.some) {
            for (position, item) in tree.items(in: parent).enumerated() where tree.sortOrder(of: item) != position {
              try Self.setSortOrder(position, of: item, tree: tree, db: db)
            }
          }
        }
      }
    } catch {
      Self.logger.error("Failed to normalize rule sort order: \(error)")
    }
  }

  private static func unifyLegacyOrder(inSpace spaceId: UUID, db: Database) throws {
    let tree = try RuleReads.ruleTree(forSpace: spaceId, db: db)
    guard tree.folderIDs.isEmpty else { return }
    let kinds: [RuleTree.Kind] = [.mapLocal, .rewrite, .breakpoint]
    let kindsStartingAtZero = kinds.filter { kind in
      tree.appliedRules(kind).contains { tree.rule($0.id)?.sortOrder == 0 }
    }
    guard kindsStartingAtZero.count >= 2 else { return }
    let ordered = kinds.flatMap { tree.appliedRules($0).map { RuleTree.Item.rule($0.id) } }
    for (position, item) in ordered.enumerated() where tree.sortOrder(of: item) != position {
      try setSortOrder(position, of: item, tree: tree, db: db)
    }
  }

  private static func setSortOrder(_ position: Int, of item: RuleTree.Item, tree: RuleTree, db: Database) throws {
    switch item {
    case let .folder(id):
      try RuleFolderRecord.find(id).update { $0.sortOrder = position }.execute(db)
    case let .rule(id):
      switch tree.rule(id)?.kind {
      case .mapLocal: try MapLocalRuleRecord.find(id).update { $0.sortOrder = position }.execute(db)
      case .rewrite: try RewriteRuleRecord.find(id).update { $0.sortOrder = position }.execute(db)
      case .breakpoint: try BreakpointRuleRecord.find(id).update { $0.sortOrder = position }.execute(db)
      case nil: break
      }
    }
  }

  public func loadRuleTree(forSpace spaceId: UUID) throws -> RuleTree {
    try database.read { db in try RuleReads.ruleTree(forSpace: spaceId, db: db) }
  }

  public func createRuleFolder(
    id: UUID,
    name: String,
    parentFolderID: UUID?,
    isAgentFolder: Bool = false,
    inSpace spaceId: UUID,
  ) throws {
    try database.write { db in
      let tree = try RuleReads.ruleTree(forSpace: spaceId, db: db)
      if let parentFolderID, tree.folder(parentFolderID) == nil {
        throw RulePersistenceError.ruleFolderUnavailable
      }
      try RuleFolderRecord.insert {
        RuleFolderRecord(
          id: id,
          spaceId: spaceId,
          parentFolderId: parentFolderID,
          name: name,
          isEnabled: true,
          sortOrder: tree.nextSortOrder(in: parentFolderID),
          isAgentFolder: isAgentFolder,
          createdAtTimeInterval: Date.now.timeIntervalSinceReferenceDate,
        )
      }
      .execute(db)
    }
  }

  public func moveRuleTreeItem(_ item: RuleTree.Item, toFolder folderID: UUID?, at index: Int, inSpace spaceId: UUID) throws {
    try database.write { db in
      try Self.move(item, toFolder: folderID, at: index, inSpace: spaceId, db: db)
    }
  }

  public func placeRules(_ placements: [RulePlacement], inSpace spaceId: UUID) throws {
    guard !placements.isEmpty else { return }
    try database.write { db in
      let tree = try RuleReads.ruleTree(forSpace: spaceId, db: db)
      var children = [UUID?: [RuleTree.Item]]()
      var placedIn = [UUID: UUID]()
      for placement in placements {
        let item = RuleTree.Item.rule(placement.ruleID)
        guard tree.rule(placement.ruleID) != nil else { throw RulePersistenceError.ruleTreeItemUnavailable }
        guard tree.folder(placement.folderID) != nil else { throw RulePersistenceError.ruleFolderUnavailable }
        let source: UUID? = placedIn[placement.ruleID] ?? tree.parent(of: item)
        children[source] = (children[source] ?? tree.items(in: source)).filter { $0 != item }
        children[placement.folderID] =
          (children[placement.folderID] ?? tree.items(in: placement.folderID)).filter { $0 != item } + [item]
        placedIn[placement.ruleID] = placement.folderID
      }
      for (parent, items) in children {
        try Self.store(items, in: parent, tree: tree, db: db)
      }
    }
  }

  private static func move(
    _ item: RuleTree.Item,
    toFolder folderID: UUID?,
    at index: Int,
    inSpace spaceId: UUID,
    db: Database,
  ) throws {
    let tree = try RuleReads.ruleTree(forSpace: spaceId, db: db)
    switch item {
    case let .folder(id):
      guard tree.folder(id) != nil else { throw RulePersistenceError.ruleTreeItemUnavailable }
      guard id != tree.agentFolderID else { throw RulePersistenceError.agentFolderIsFixed }
      if let folderID, tree.folder(folderID, isInside: id) {
        throw RulePersistenceError.folderCannotContainItself
      }

    case let .rule(id):
      guard tree.rule(id) != nil else { throw RulePersistenceError.ruleTreeItemUnavailable }
    }
    if let folderID, tree.folder(folderID) == nil {
      throw RulePersistenceError.ruleFolderUnavailable
    }

    let source = tree.parent(of: item)
    var target = tree.items(in: folderID).filter { $0 != item }
    target.insert(item, at: min(max(index, 0), target.count))
    try Self.store(target, in: folderID, tree: tree, db: db)
    if source != folderID {
      try Self.store(tree.items(in: source).filter { $0 != item }, in: source, tree: tree, db: db)
    }
  }

  public func renameRuleFolder(id: UUID, name: String, inSpace spaceId: UUID) throws {
    guard try loadRuleTree(forSpace: spaceId).agentFolderID != id else {
      throw RulePersistenceError.agentFolderIsFixed
    }
    try updateRuleFolder(id: id, inSpace: spaceId) { $0.name = name }
  }

  public func setRuleFolderEnabled(id: UUID, isEnabled: Bool, inSpace spaceId: UUID) throws {
    try updateRuleFolder(id: id, inSpace: spaceId) { $0.isEnabled = isEnabled }
  }

  public func setRuleDevices(_ devices: [RuleDevice]?, for item: RuleTree.Item, inSpace spaceId: UUID) throws {
    let id =
      switch item {
      case let .folder(id), let .rule(id): id
      }
    try database.write { db in
      let tree = try RuleReads.ruleTree(forSpace: spaceId, db: db)
      if let devices, !devices.isEmpty {
        let record = try RuleDeviceRecord(id: id, devices: devices)
        if try RuleDeviceRecord.find(id).fetchOne(db) != record {
          try RuleDeviceRecord.upsert { record }.execute(db)
        }
      } else {
        try RuleDeviceRecord.find(id).delete().execute(db)
      }
      guard (tree.ownDevices(of: item) != nil) != (devices != nil) else { return }
      let limited: Bool? = devices == nil ? nil : true
      switch item {
      case .folder:
        try RuleFolderRecord.find(id).update { $0.limitsToDevices = limited }.execute(db)

      case .rule:
        switch tree.rule(id)?.kind {
        case .mapLocal: try MapLocalRuleRecord.find(id).update { $0.limitsToDevices = limited }.execute(db)
        case .rewrite: try RewriteRuleRecord.find(id).update { $0.limitsToDevices = limited }.execute(db)
        case .breakpoint: try BreakpointRuleRecord.find(id).update { $0.limitsToDevices = limited }.execute(db)
        case nil: break
        }
      }
    }
  }

  private static func limitedRuleIDs(_ ids: [UUID], in tree: RuleTree, db: Database) throws -> Set<UUID> {
    let chosen = try Set(RuleDeviceRecord.select(\.id).fetchAll(db))
    return Set(ids.filter { id in
      tree.rule(id).map { $0.devices != nil } ?? chosen.contains(id)
    })
  }

  public func deleteRuleTreeItem(_ item: RuleTree.Item, inSpace spaceId: UUID) throws {
    try database.write { db in
      let tree = try RuleReads.ruleTree(forSpace: spaceId, db: db)
      try Self.check(item, isIn: tree)
      for item in Self.contents(of: item, in: tree) {
        switch item {
        case let .folder(id):
          try RuleFolderRecord.find(id).delete().execute(db)

        case let .rule(id):
          switch tree.rule(id)?.kind {
          case .mapLocal: try MapLocalRuleRecord.find(id).delete().execute(db)
          case .rewrite: try RewriteRuleRecord.find(id).delete().execute(db)
          case .breakpoint: try BreakpointRuleRecord.find(id).delete().execute(db)
          case nil: break
          }
        }
      }
      let parent = tree.parent(of: item)
      try Self.store(tree.items(in: parent).filter { $0 != item }, in: parent, tree: tree, db: db)
    }
  }

  public func rulesToRemove(_ item: RuleTree.Item, inSpace spaceId: UUID) throws -> RemovedRules {
    try database.read { db in
      let tree = try RuleReads.ruleTree(forSpace: spaceId, db: db)
      try Self.check(item, isIn: tree)
      let parent = tree.parent(of: item)
      var removed = RemovedRules(
        item: item,
        spaceID: spaceId,
        parentFolderID: parent,
        index: tree.items(in: parent).firstIndex(of: item) ?? 0,
      )
      for item in Self.contents(of: item, in: tree) {
        switch item {
        case let .folder(id), let .rule(id):
          removed.devices += try RuleDeviceRecord.find(id).fetchAll(db)
        }
        switch item {
        case let .folder(id):
          removed.folders += try RuleFolderRecord.find(id).fetchAll(db)

        case let .rule(id):
          switch tree.rule(id)?.kind {
          case .mapLocal:
            removed.mapLocal += try MapLocalRuleRecord.find(id).fetchAll(db)
            removed.files += try MapLocalFileBindingRecord.find(id).fetchAll(db)
            removed.schemas += try MapLocalRuleSchemaRecord.find(id).fetchAll(db)

          case .rewrite:
            removed.rewrite += try RewriteRuleRecord.find(id).fetchAll(db)

          case .breakpoint:
            removed.breakpoints += try BreakpointRuleRecord.find(id).fetchAll(db)

          case nil: break
          }
        }
      }
      return removed
    }
  }

  public func restoreRules(_ removed: RemovedRules) throws {
    try database.write { db in
      let before = try RuleReads.ruleTree(forSpace: removed.spaceID, db: db)
      guard (try? Self.check(removed.item, isIn: before)) == nil else { return }
      for folder in removed.folders {
        try RuleFolderRecord.upsert { folder }.execute(db)
      }
      for rule in removed.breakpoints {
        try BreakpointRuleRecord.upsert { rule }.execute(db)
      }
      for rule in removed.mapLocal {
        try MapLocalRuleRecord.upsert { rule }.execute(db)
      }
      for rule in removed.rewrite {
        try RewriteRuleRecord.upsert { rule }.execute(db)
      }
      for file in removed.files {
        try MapLocalFileBindingRecord.upsert { file }.execute(db)
      }
      for schema in removed.schemas {
        try MapLocalRuleSchemaRecord.upsert { schema }.execute(db)
      }
      for choice in removed.devices {
        try RuleDeviceRecord.upsert { choice }.execute(db)
      }

      let tree = try RuleReads.ruleTree(forSpace: removed.spaceID, db: db)
      let hasParent = removed.parentFolderID.map { tree.folder($0) != nil } ?? true
      let parent = hasParent ? removed.parentFolderID : nil
      var items = tree.items(in: parent).filter { $0 != removed.item }
      items.insert(removed.item, at: hasParent ? min(max(removed.index, 0), items.count) : items.count)
      try Self.store(items, in: parent, tree: tree, db: db)
    }
  }

  private static func check(_ item: RuleTree.Item, isIn tree: RuleTree) throws {
    switch item {
    case let .folder(id):
      guard tree.folder(id) != nil else { throw RulePersistenceError.ruleFolderUnavailable }
    case let .rule(id):
      guard tree.rule(id) != nil else { throw RulePersistenceError.ruleTreeItemUnavailable }
    }
  }

  private static func contents(of item: RuleTree.Item, in tree: RuleTree) -> [RuleTree.Item] {
    guard case let .folder(id) = item else { return [item] }
    return [item] + tree.items(in: id).flatMap { contents(of: $0, in: tree) }
  }

  private func updateRuleFolder(
    id: UUID,
    inSpace spaceId: UUID,
    _ change: @escaping @Sendable (inout RuleFolderRecord) -> Void,
  ) throws {
    try database.write { db in
      guard let folder = try RuleFolderRecord.find(id).fetchOne(db), folder.spaceId == spaceId else {
        throw RulePersistenceError.ruleFolderUnavailable
      }
      var updated = folder
      change(&updated)
      guard updated != folder else { return }
      try RuleFolderRecord.upsert { updated }.execute(db)
    }
  }

  private static func store(_ items: [RuleTree.Item], in folderID: UUID?, tree: RuleTree, db: Database) throws {
    for (position, item) in items.enumerated() {
      switch item {
      case let .folder(id):
        guard let folder = tree.folder(id), folder.parentFolderID != folderID || folder.sortOrder != position else {
          continue
        }
        try RuleFolderRecord.find(id)
          .update {
            $0.parentFolderId = folderID
            $0.sortOrder = position
          }
          .execute(db)

      case let .rule(id):
        guard let rule = tree.rule(id), rule.folderID != folderID || rule.sortOrder != position else { continue }
        switch rule.kind {
        case .mapLocal:
          try MapLocalRuleRecord.find(id)
            .update {
              $0.folderId = folderID
              $0.sortOrder = position
            }
            .execute(db)

        case .rewrite:
          try RewriteRuleRecord.find(id)
            .update {
              $0.folderId = folderID
              $0.sortOrder = position
            }
            .execute(db)

        case .breakpoint:
          try BreakpointRuleRecord.find(id)
            .update {
              $0.folderId = folderID
              $0.sortOrder = position
            }
            .execute(db)
        }
      }
    }
  }
}

public nonisolated protocol PlaceableRuleRecord: Identifiable where ID == UUID {
  var folderId: UUID? { get set }
  var sortOrder: Int { get set }
  var limitsToDevices: Bool? { get set }
}

nonisolated extension BreakpointRuleRecord: PlaceableRuleRecord {
}

nonisolated extension MapLocalRuleRecord: PlaceableRuleRecord {
}

nonisolated extension RewriteRuleRecord: PlaceableRuleRecord {
}
