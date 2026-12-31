import Foundation
import LensFoundation
import ProxyEngine
import SQLiteData
import StructuredQueries

public nonisolated struct TeamRuleDevices: Codable, Equatable, Sendable {
  public var rules: [UUID: [RuleDevice]]
  public var folders: [String: [RuleDevice]]
  public var inherited: [UUID: [RuleDevice]]

  public init(
    rules: [UUID: [RuleDevice]] = [:],
    folders: [String: [RuleDevice]] = [:],
    inherited: [UUID: [RuleDevice]] = [:],
  ) {
    self.rules = rules
    self.folders = folders
    self.inherited = inherited
  }
}

public nonisolated struct TeamWorkspaceStore: Sendable {
  public let database: any DatabaseWriter
  private let id: UUID

  public init(space: Space) throws {
    guard !space.isDefault else { throw TeamDocument.Issue.invalid }
    let queue = try DatabaseQueue()
    try LensDatabase.makeMigrator(eraseDatabaseOnSchemaChange: false).migrate(queue)
    try queue.write { db in
      try SpaceRecord.insert { SpaceRecord(from: space) }.execute(db)
    }
    database = queue
    id = space.id
  }

  public func install(
    _ document: TeamDocument,
    enabled: Set<UUID>,
    devices: TeamRuleDevices = TeamRuleDevices(),
  ) throws {
    try document.validate(publishing: false)
    try database.write { db in
      try Self.install(document, in: id, enabled: enabled, devices: devices, db: db)
    }
  }

  public func devices() throws -> TeamRuleDevices {
    let tree = try database.read { db in try RuleReads.ruleTree(forSpace: id, db: db) }
    var chosen = TeamRuleDevices()
    for rule in [RuleTree.Kind.breakpoint, .mapLocal, .rewrite].flatMap({ tree.appliedRules($0) }) {
      chosen.rules[rule.id] = tree.ownDevices(of: .rule(rule.id))
      chosen.inherited[rule.id] = tree.folderChoosingDevices(above: .rule(rule.id))?.devices
    }
    for folder in tree.folderIDs {
      chosen.folders[tree.path(ofFolder: folder)] = tree.ownDevices(of: .folder(folder))
    }
    return chosen
  }

  private static func install(
    _ document: TeamDocument,
    in space: UUID,
    enabled: Set<UUID>,
    devices: TeamRuleDevices,
    db: Database,
  ) throws {
    let rules = try RuleReads.activeRules(forSpace: space, db: db)
    let oldFolders = try RuleFolderRecord.fetchAll(db)
    let previous = Dictionary(uniqueKeysWithValues: oldFolders.map { ($0.id, $0) })
    var folders = [String: RuleFolderRecord]()
    for folder in oldFolders {
      var components = [folder.name]
      var parent = folder.parentFolderId
      while let id = parent, let next = previous[id], components.count <= previous.count {
        components.insert(next.name, at: 0)
        parent = next.parentFolderId
      }
      folders[components.joined(separator: "/")] = folder
    }
    var retained = Set<UUID>()
    var position = 0
    func choose(_ devices: [RuleDevice]?, for id: UUID) throws {
      guard let devices else { return }
      let record = try RuleDeviceRecord(id: id, devices: devices)
      try RuleDeviceRecord.upsert { record }.execute(db)
    }
    func ownDevices(of id: UUID) -> [RuleDevice]? {
      if let own = devices.rules[id] {
        return own
      }
      var prefix = ""
      for name in (document.folders[id.uuidString] ?? "").split(separator: "/") {
        prefix = prefix.isEmpty ? String(name) : prefix + "/" + name
        if folders[prefix]?.limitsToDevices == true {
          return nil
        }
      }
      return devices.inherited[id]
    }
    func place(_ id: UUID) throws -> UUID? {
      guard let path = document.folders[id.uuidString] else { return nil }
      var prefix = ""
      var parent: UUID?
      for name in path.split(separator: "/") {
        prefix = prefix.isEmpty ? String(name) : prefix + "/" + name
        if folders[prefix] == nil {
          let row = RuleFolderRecord(
            id: UUID(),
            spaceId: space,
            parentFolderId: parent,
            name: String(name),
            isEnabled: true,
            sortOrder: position,
            isAgentFolder: false,
            createdAtTimeInterval: 0,
            limitsToDevices: devices.folders[prefix] == nil ? nil : true,
          )
          try RuleFolderRecord.insert { row }.execute(db)
          try choose(devices.folders[prefix], for: row.id)
          position += 1
          folders[prefix] = row
        }
        parent = folders[prefix]?.id
        if let parent {
          retained.insert(parent)
        }
      }
      return parent
    }

    let oldIDs = rules.breakpoints.map(\.id) + rules.mapLocal.map(\.id) + rules.rewrite.map(\.id)
    let occupied = Set(oldIDs.flatMap { id -> [UUID] in
      var result = [UUID]()
      var folder = rules.tree.parent(of: .rule(id))
      while let id = folder {
        result.append(id)
        folder = rules.tree.parent(of: .folder(id))
      }
      return result
    })
    try BreakpointRuleRecord.delete().execute(db)
    try MapLocalRuleRecord.delete().execute(db)
    try RewriteRuleRecord.delete().execute(db)
    for rule in document.breakpoints {
      let folder = try place(rule.id)
      var row = BreakpointRuleRecord(from: rule, sortOrder: position, spaceId: space)
      row.folderId = folder
      row.isEnabled = enabled.contains(rule.id)
      let chosen = ownDevices(of: rule.id)
      row.limitsToDevices = chosen == nil ? nil : true
      try choose(chosen, for: rule.id)
      try BreakpointRuleRecord.insert { row }.execute(db)
      position += 1
    }
    for rule in document.mapLocal {
      let folder = try place(rule.id)
      var row = MapLocalRuleRecord(from: rule, sortOrder: position, spaceId: space)
      row.folderId = folder
      row.isEnabled = enabled.contains(rule.id)
      let chosen = ownDevices(of: rule.id)
      row.limitsToDevices = chosen == nil ? nil : true
      try choose(chosen, for: rule.id)
      try MapLocalRuleRecord.insert { row }.execute(db)
      if let data = document.schemas[rule.id.uuidString] {
        try MapLocalRuleSchemaRecord.upsert { MapLocalRuleSchemaRecord(id: rule.id, schemaData: data) }.execute(db)
      }
      position += 1
    }
    for rule in document.rewrite {
      let folder = try place(rule.id)
      var row = RewriteRuleRecord(from: rule, sortOrder: position, spaceId: space)
      row.folderId = folder
      row.isEnabled = enabled.contains(rule.id)
      let chosen = ownDevices(of: rule.id)
      row.limitsToDevices = chosen == nil ? nil : true
      try choose(chosen, for: rule.id)
      try RewriteRuleRecord.insert { row }.execute(db)
      position += 1
    }
    for id in occupied.subtracting(retained) {
      try RuleFolderRecord.find(id).delete().execute(db)
    }
    try installCollections(document.collections, in: space, db: db)
  }

  private static func installCollections(_ collections: [TeamDocument.Collection], in space: UUID, db: Database) throws {
    let old = try SavedRequestCollection.fetchAll(db)
    let stored = try SavedRequest.fetchAll(db)
    let ids = Set(collections.map(\.id))
    let requests = Set(collections.flatMap { $0.requests.map(\.id) })
    for (index, collection) in collections.enumerated() {
      let row = SavedRequestCollection(
        id: collection.id,
        spaceId: space,
        parentCollectionId: collection.parent,
        name: collection.name,
        sortOrder: index,
        createdAtTimeInterval: 0,
      )
      try SavedRequestCollection.upsert { row }.execute(db)
      try CollectionHeaderStore.setHeaders(collection.headers ?? [], forCollection: collection.id, db: db)
      for (order, request) in collection.requests.enumerated() {
        let item = try SavedRequest(
          id: request.id,
          collectionId: collection.id,
          name: request.name,
          method: request.method,
          urlString: request.url,
          headersData: JSONEncoder().encode(request.headers),
          bodyData: request.body.map { Data($0.utf8) },
          sortOrder: order,
          createdAtTimeInterval: 0,
        )
        try SavedRequest.upsert { item }.execute(db)
      }
    }
    for request in stored where !requests.contains(request.id) {
      try SavedRequest.find(request.id).delete().execute(db)
    }
    for collection in old where !ids.contains(collection.id) {
      try SavedRequestCollection.find(collection.id).delete().execute(db)
    }
  }
}
