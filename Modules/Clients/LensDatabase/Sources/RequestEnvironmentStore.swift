import Foundation
import LensFoundation
import SQLiteData

public nonisolated enum RequestEnvironmentStore {
  public static let maxNameLength = 40

  public static func environments(inSpace spaceId: UUID, db: Database) throws -> [RequestEnvironmentRecord] {
    try RequestEnvironmentRecord
      .where { $0.spaceId.eq(spaceId) }
      .fetchAll(db)
      .sorted {
        let order = $0.name.localizedStandardCompare($1.name)
        return order == .orderedSame ? $0.id.uuidString < $1.id.uuidString : order == .orderedAscending
      }
  }

  public static func selected(inSpace spaceId: UUID, db: Database) throws -> UUID? {
    guard
      let selection = try RequestEnvironmentSelectionRecord.find(spaceId).fetchOne(db),
      try contains(selection.environmentId, inSpace: spaceId, db: db)
    else { return nil }
    return selection.environmentId
  }

  public static func contains(_ id: UUID, inSpace spaceId: UUID, db: Database) throws -> Bool {
    try RequestEnvironmentRecord.find(id).fetchOne(db)?.spaceId == spaceId
  }

  public static func environment(
    named name: String,
    inSpace spaceId: UUID,
    db: Database,
  ) throws -> RequestEnvironmentRecord? {
    let wanted = normalized(name)
    return try environments(inSpace: spaceId, db: db)
      .filter { isSameName($0.name, wanted) }
      .min { $0.id.uuidString < $1.id.uuidString }
  }

  @discardableResult
  public static func save(
    id: UUID,
    name: String,
    inSpace spaceId: UUID,
    db: Database,
  ) throws -> RequestEnvironmentRecord {
    let name = normalized(name)
    guard !name.isEmpty, name.count <= maxNameLength else { throw RequestEnvironmentError.invalidName }
    let existing = try RequestEnvironmentRecord.find(id).fetchOne(db)
    if let existing, existing.spaceId != spaceId {
      throw RequestEnvironmentError.unknownEnvironment(id)
    }
    let others = try environments(inSpace: spaceId, db: db).filter { $0.id != id }
    guard !others.contains(where: { isSameName($0.name, name) }) else {
      throw RequestEnvironmentError.nameInUse(name)
    }
    let record = RequestEnvironmentRecord(id: id, spaceId: spaceId, name: name)
    if existing != record {
      if let existing, try asks(existing, db: db), !asksByName(name) {
        try setAsks(true, id: id, inSpace: spaceId, db: db)
      }
      try RequestEnvironmentRecord.upsert { record }.execute(db)
    }
    return record
  }

  public static func asks(_ environment: RequestEnvironmentRecord, db: Database) throws -> Bool {
    try RequestEnvironmentQuestionRecord.find(environment.id).fetchOne(db)?.asks ?? asksByName(environment.name)
  }

  public static func setAsks(_ asks: Bool, id: UUID, inSpace spaceId: UUID, db: Database) throws {
    guard try contains(id, inSpace: spaceId, db: db) else { throw RequestEnvironmentError.unknownEnvironment(id) }
    try RequestEnvironmentQuestionRecord
      .upsert { RequestEnvironmentQuestionRecord(id: id, asks: asks) }
      .execute(db)
  }

  public static func asksByName(_ name: String) -> Bool {
    let words = name.lowercased().split { !$0.isLetter }.map(String.init)
    guard !words.contains(where: { ["pre", "non", "not"].contains($0) || $0.contains("비운영") }) else { return false }
    return words.contains { word in
      ["prod", "prd", "production", "live"].contains(word)
        || ["운영", "프로덕션", "상용", "라이브"].contains { word.contains($0) }
    }
  }

  @discardableResult
  public static func delete(id: UUID, inSpace spaceId: UUID, db: Database) throws -> RequestEnvironmentRecord {
    guard
      let record = try RequestEnvironmentRecord.find(id).fetchOne(db), record.spaceId == spaceId
    else { throw RequestEnvironmentError.unknownEnvironment(id) }
    let sources = try RequestVariableSourceRecord
      .where { $0.spaceId.eq(spaceId) }
      .fetchAll(db)
      .filter { $0.environmentId == id }
      .map(\.id)
    if !sources.isEmpty {
      try RequestVariableSourceRecord.where { $0.id.in(sources) }.delete().execute(db)
    }
    try RequestEnvironmentRecord.find(id).delete().execute(db)
    return record
  }

  public static func select(_ id: UUID?, inSpace spaceId: UUID, db: Database) throws {
    guard let id else {
      try RequestEnvironmentSelectionRecord.find(spaceId).delete().execute(db)
      return
    }
    guard try contains(id, inSpace: spaceId, db: db) else { throw RequestEnvironmentError.unknownEnvironment(id) }
    try RequestEnvironmentSelectionRecord
      .upsert { RequestEnvironmentSelectionRecord(id: spaceId, environmentId: id) }
      .execute(db)
  }

  public static func valueCount(of id: UUID, db: Database) throws -> Int {
    try RequestVariableRecord.where { $0.environmentId.eq(id) }.fetchCount(db)
  }

  public static func normalized(_ name: String) -> String {
    name.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  public static func isSameName(_ lhs: String, _ rhs: String) -> Bool {
    lhs.compare(rhs, options: [.caseInsensitive, .widthInsensitive]) == .orderedSame
  }
}

public enum RequestEnvironmentError: CatalogError, Equatable, Codable, Sendable {
  case invalidName
  case nameInUse(String)
  case unknownEnvironment(UUID)

  public func description(in locale: Locale) -> String {
    switch self {
    case .invalidName:
      catalogText("An environment's name needs 1 to \(RequestEnvironmentStore.maxNameLength) characters.", in: locale)
    case let .nameInUse(name):
      catalogText("This Space already has an environment named “\(name)”.", in: locale)
    case .unknownEnvironment:
      catalogText("This Space no longer has that environment.", in: locale)
    }
  }
}
