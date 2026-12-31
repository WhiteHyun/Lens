import Foundation
import ModelCodeKit
import ProxyEngine

public struct APISpecLedger: Codable, Equatable, Sendable {
  public struct Record: Codable, Equatable, Sendable {
    public var fingerprint: String
    public var groupID: UUID

    public init(fingerprint: String, groupID: UUID) {
      self.fingerprint = fingerprint
      self.groupID = groupID
    }
  }

  public struct Entry: Codable, Equatable, Sendable {
    public var servers: [String]
    public var rules: [UUID: Record]
    public var skipped: Set<UUID>
    public var renamed: [UUID: UUID]?

    public init(
      servers: [String] = [],
      rules: [UUID: Record] = [:],
      skipped: Set<UUID> = [],
      renamed: [UUID: UUID]? = nil,
    ) {
      self.servers = servers
      self.rules = rules
      self.skipped = skipped
      self.renamed = renamed
    }
  }

  public var specs: [UUID: Entry]

  public init(specs: [UUID: Entry] = [:]) {
    self.specs = specs
  }
}

public struct APISpecImportPlan: Equatable, Sendable {
  public enum Change: Equatable, Sendable {
    case new
    case updated
    case edited
    case unchanged
    case removed
  }

  public struct Row: Equatable, Sendable, Identifiable {
    public var id: UUID
    public var change: Change
    public var label: String
    public var summary: String?
    public var statusCode: Int
    public var isStatusAssumed: Bool
    public var source: APISpec.Scenario.Source
    public var rule: MapLocalRule?
    public var existing: MapLocalRule?
    public var schema: ModelSchema?

    public var isSelectable: Bool {
      change != .unchanged
    }
  }

  public struct Group: Equatable, Sendable, Identifiable {
    public var id: UUID
    public var title: String
    public var method: String
    public var path: String
    public var summary: String?
    public var isInSpec: Bool
    public var rows: [Row]
  }

  public var specFolderID: UUID
  public var ledgerKey: UUID
  var renamed: [UUID: UUID]
  public var title: String
  public var servers: [APISpec.Server]
  public var groups: [Group]
  var recorded: [UUID: APISpecLedger.Record]

  public var rows: [Row] {
    groups.flatMap(\.rows)
  }

  public func count(_ change: Change) -> Int {
    rows.count { $0.change == change }
  }

  public var defaultSelection: Set<UUID>

  public init(
    spec: APISpec,
    spaceID: UUID,
    servers: [APISpec.Server],
    existingRules: [MapLocalRule],
    ledger: APISpecLedger.Entry?,
    lineage: ScenarioRules.Lineage = .legacy,
    existingFolderIDs: Set<UUID> = [],
    replacementSeed: UUID? = nil,
  ) {
    let existing = Dictionary(existingRules.map { ($0.id, $0) }) { first, _ in first }
    let recorded = ledger?.rules ?? [:]
    var renamed = ledger?.renamed ?? [:]
    func physicalID(_ base: UUID, isGone: (UUID) -> Bool) -> UUID {
      let current = renamed[base] ?? base
      guard let replacementSeed, isGone(current) else { return current }
      let replacement = ScenarioRules.replacementID(for: base, seed: replacementSeed)
      renamed[base] = replacement
      return replacement
    }
    let importedGroups = Set(recorded.values.map(\.groupID))
    var selection = Set<UUID>()
    var groups = [Group]()
    var planned = Set<UUID>()

    for operation in spec.operations {
      var rows = [Row]()
      let pattern = ScenarioRules.pattern(for: operation, in: spec, servers: servers)
      for scenario in operation.scenarios {
        let base = ScenarioRules.ruleID(
          spaceID: spaceID,
          specTitle: spec.title,
          operation: operation,
          scenario: scenario,
          lineage: lineage,
        )
        let rule = ScenarioRules.rule(
          spaceID: spaceID,
          specTitle: spec.title,
          operation: operation,
          scenario: scenario,
          pattern: pattern,
          lineage: lineage,
          id: physicalID(base) { existing[$0] == nil && recorded[$0] != nil },
        )
        guard planned.insert(rule.id).inserted else { continue }
        let current = existing[rule.id]
        let change: Change
        if let current {
          let now = ScenarioRules.fingerprint(current)
          if now == ScenarioRules.fingerprint(rule) {
            change = .unchanged
          } else if recorded[rule.id]?.fingerprint == now {
            change = .updated
            selection.insert(rule.id)
          } else {
            change = .edited
          }
        } else {
          change = .new
          if ledger?.skipped.contains(rule.id) != true {
            selection.insert(rule.id)
          }
        }
        rows.append(Row(
          id: rule.id,
          change: change,
          label: scenario.label,
          summary: scenario.summary,
          statusCode: scenario.statusCode,
          isStatusAssumed: scenario.isStatusAssumed,
          source: scenario.source,
          rule: rule,
          existing: current,
          schema: scenario.schema,
        ))
      }
      groups.append(Group(
        id: physicalID(ScenarioRules.operationFolderID(
          spaceID: spaceID,
          specTitle: spec.title,
          operation: operation,
          lineage: lineage,
        )) { !existingFolderIDs.contains($0) && importedGroups.contains($0) },
        title: operation.title,
        method: operation.method,
        path: operation.path,
        summary: operation.summary,
        isInSpec: true,
        rows: rows,
      ))
    }

    let gone = recorded
      .filter { !planned.contains($0.key) && existing[$0.key] != nil }
      .sorted { (existing[$0.key]?.name ?? "", $0.key.uuidString) < (existing[$1.key]?.name ?? "", $1.key.uuidString) }
    let isSameSpec = groups.contains { $0.rows.contains { $0.change != .new } }
    for (id, record) in gone {
      guard let rule = existing[id] else { continue }
      let index = groups.firstIndex { $0.id == record.groupID } ?? {
        let names = gone.filter { $0.value.groupID == record.groupID }.compactMap { existing[$0.key]?.name }
        let title = names.lazy.compactMap(Self.operationTitle).first ?? rule.name
        groups.append(Group(
          id: record.groupID,
          title: title,
          method: rule.matchMethod ?? "",
          path: title.split(separator: " ", maxSplits: 1).last.map(String.init) ?? title,
          summary: nil,
          isInSpec: false,
          rows: [],
        ))
        return groups.count - 1
      }()
      let prefix = groups[index].title + " → "
      groups[index].rows.append(Row(
        id: id,
        change: .removed,
        label: rule.name.hasPrefix(prefix) ? String(rule.name.dropFirst(prefix.count)) : rule.name,
        summary: nil,
        statusCode: rule.statusCode,
        isStatusAssumed: false,
        source: .none,
        rule: nil,
        existing: rule,
      ))
      if isSameSpec, ScenarioRules.fingerprint(rule) == record.fingerprint {
        selection.insert(id)
      }
    }

    ledgerKey = ScenarioRules.specFolderID(spaceID: spaceID, specTitle: spec.title, lineage: lineage)
    specFolderID = physicalID(ledgerKey) { !existingFolderIDs.contains($0) && ledger != nil }
    self.renamed = renamed
    title = spec.title
    self.servers = servers
    self.groups = groups
    self.recorded = recorded
    defaultSelection = selection
  }

  private static func operationTitle(_ name: String) -> String? {
    guard let match = name.firstMatch(of: #/^([A-Z]+ /.*?) → /#) else { return nil }
    return String(match.1)
  }

  public func changes(selected: Set<UUID>) -> APISpecImportChanges {
    var changes = APISpecImportChanges()
    for group in groups {
      if !group.isInSpec, !group.rows.isEmpty, group.rows.allSatisfy({ selected.contains($0.id) }) {
        changes.emptiedFolderIDs.append(group.id)
      }
      var needsFolder = false
      for row in group.rows where selected.contains(row.id) {
        switch row.change {
        case .new:
          guard let rule = row.rule else { continue }
          changes.rules.append(.init(rule: rule, folderID: group.id))
          needsFolder = true

        case .updated,
             .edited:
          guard let rule = row.rule else { continue }
          changes.rules.append(.init(rule: rule, folderID: group.id))

        case .removed:
          changes.deletedRuleIDs.append(row.id)

        case .unchanged:
          break
        }
      }
      if needsFolder {
        changes.folders.append(.init(id: group.id, name: group.title, parentID: specFolderID))
      }
    }
    if !changes.folders.isEmpty {
      changes.folders.insert(.init(id: specFolderID, name: title, parentID: nil), at: 0)
    }
    return changes
  }

  public func schemaChanges(selected: Set<UUID>, existing: [UUID: ModelSchema]) -> [UUID: ModelSchema?] {
    schemaChanges(selected: selected, differing: schemaDifferences(from: existing))
  }

  public func schemaDifferences(from existing: [UUID: ModelSchema]) -> Set<UUID> {
    Set(rows.filter { $0.rule != nil && $0.schema != existing[$0.id] }.map(\.id))
  }

  public func schemaChanges(selected: Set<UUID>, differing: Set<UUID>) -> [UUID: ModelSchema?] {
    var changes = [UUID: ModelSchema?]()
    for row in rows where differing.contains(row.id) && (row.existing != nil || selected.contains(row.id)) {
      changes.updateValue(row.schema, forKey: row.id)
    }
    return changes
  }

  public func ledgerEntry(selected: Set<UUID>) -> APISpecLedger.Entry {
    var entry = APISpecLedger.Entry(servers: servers.map(\.url), renamed: renamed.isEmpty ? nil : renamed)
    for group in groups {
      for row in group.rows {
        let isApplied = selected.contains(row.id)
        switch row.change {
        case .new:
          if isApplied, let rule = row.rule {
            entry.rules[row.id] = .init(fingerprint: ScenarioRules.fingerprint(rule), groupID: group.id)
          } else {
            entry.skipped.insert(row.id)
          }

        case .unchanged:
          if let rule = row.rule {
            entry.rules[row.id] = .init(fingerprint: ScenarioRules.fingerprint(rule), groupID: group.id)
          }

        case .updated,
             .edited:
          if isApplied, let rule = row.rule {
            entry.rules[row.id] = .init(fingerprint: ScenarioRules.fingerprint(rule), groupID: group.id)
          } else if let record = recorded[row.id] {
            entry.rules[row.id] = record
          }

        case .removed:
          if !isApplied, let record = recorded[row.id] {
            entry.rules[row.id] = record
          }
        }
      }
    }
    return entry
  }
}

public struct APISpecImportChanges: Equatable, Sendable {
  public struct Folder: Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var parentID: UUID?

    public init(id: UUID, name: String, parentID: UUID?) {
      self.id = id
      self.name = name
      self.parentID = parentID
    }
  }

  public struct Placement: Equatable, Sendable {
    public var rule: MapLocalRule
    public var folderID: UUID

    public init(rule: MapLocalRule, folderID: UUID) {
      self.rule = rule
      self.folderID = folderID
    }
  }

  public var folders: [Folder] = []
  public var rules: [Placement] = []
  public var deletedRuleIDs: [UUID] = []
  public var emptiedFolderIDs: [UUID] = []
  public var schemas: [UUID: ModelSchema?] = [:]

  public init() {
  }

  public var isEmpty: Bool {
    rules.isEmpty && deletedRuleIDs.isEmpty && schemas.isEmpty
  }
}

public nonisolated struct APISpecImportProgress: Equatable, Sendable {
  public var done: Int
  public var total: Int

  public init(done: Int, total: Int) {
    self.done = done
    self.total = total
  }

  public var fraction: Double {
    total > 0 ? Double(done) / Double(total) : 0
  }
}

@MainActor
public struct APISpecImportRunner {
  public var folderExists: (_ id: UUID) -> Bool
  public var createFolder: (_ id: UUID, _ name: String, _ parentID: UUID?) async -> Bool
  public var rules: () -> [MapLocalRule]
  public var save: (_ rules: [MapLocalRule]) async -> Bool
  public var itemCount: (_ folderID: UUID) -> Int
  public var moveRule: (_ ruleID: UUID, _ folderID: UUID, _ index: Int) async -> Bool
  public var deleteFolder: (_ id: UUID) async -> Bool
  public var progress: (APISpecImportProgress) async -> Void
  public var placeRules: (([(ruleID: UUID, folderID: UUID)]) async -> Bool)?
  public var saveSchemas: (([UUID: ModelSchema?]) async -> Bool)?

  public init(
    folderExists: @escaping (_ id: UUID) -> Bool,
    createFolder: @escaping (_ id: UUID, _ name: String, _ parentID: UUID?) async -> Bool,
    rules: @escaping () -> [MapLocalRule],
    save: @escaping (_ rules: [MapLocalRule]) async -> Bool,
    itemCount: @escaping (_ folderID: UUID) -> Int,
    moveRule: @escaping (_ ruleID: UUID, _ folderID: UUID, _ index: Int) async -> Bool,
    deleteFolder: @escaping (_ id: UUID) async -> Bool,
    progress: @escaping (APISpecImportProgress) async -> Void = { _ in },
    placeRules: (([(ruleID: UUID, folderID: UUID)]) async -> Bool)? = nil,
    saveSchemas: (([UUID: ModelSchema?]) async -> Bool)? = nil,
  ) {
    self.folderExists = folderExists
    self.createFolder = createFolder
    self.rules = rules
    self.save = save
    self.itemCount = itemCount
    self.moveRule = moveRule
    self.deleteFolder = deleteFolder
    self.progress = progress
    self.placeRules = placeRules
    self.saveSchemas = saveSchemas
  }

  public func run(_ changes: APISpecImportChanges) async -> Bool {
    guard !changes.isEmpty else { return true }
    guard !changes.rules.isEmpty || !changes.deletedRuleIDs.isEmpty else {
      return await saveSchemas?(changes.schemas) ?? true
    }
    let folders = changes.folders.filter { !folderExists($0.id) }
    let total = folders.count + 1 + changes.rules.count + changes.emptiedFolderIDs.count
    var done = 0
    func step(by count: Int = 1) async {
      done += count
      await progress(APISpecImportProgress(done: min(done, total), total: total))
    }
    await progress(APISpecImportProgress(done: 0, total: total))

    for folder in folders {
      guard await createFolder(folder.id, folder.name, folder.parentID) else { return false }
      await step()
    }

    var list = rules()
    let deleted = Set(changes.deletedRuleIDs)
    list.removeAll { deleted.contains($0.id) }
    var added = [APISpecImportChanges.Placement]()
    for placement in changes.rules {
      var rule = placement.rule
      if let index = list.firstIndex(where: { $0.id == rule.id }) {
        rule.isEnabled = list[index].isEnabled
        list[index] = rule
      } else {
        rule.isEnabled = false
        list.append(rule)
        added.append(placement)
      }
    }
    guard await save(list) else { return false }
    await step()
    for _ in 0 ..< (changes.rules.count - added.count) {
      await step()
    }

    if let placeRules {
      let placements = added
        .filter { folderExists($0.folderID) }
        .map { (ruleID: $0.rule.id, folderID: $0.folderID) }
      if !placements.isEmpty {
        guard await placeRules(placements) else { return false }
      }
      await step(by: added.count)
    } else {
      for placement in added {
        if folderExists(placement.folderID) {
          guard await moveRule(placement.rule.id, placement.folderID, itemCount(placement.folderID)) else {
            return false
          }
        }
        await step()
      }
    }

    for folderID in changes.emptiedFolderIDs {
      if folderExists(folderID), itemCount(folderID) == 0 {
        guard await deleteFolder(folderID) else { return false }
      }
      await step()
    }
    if !changes.schemas.isEmpty, let saveSchemas {
      guard await saveSchemas(changes.schemas) else { return false }
    }
    return true
  }
}
