import Foundation
import LensFoundation
import SQLiteData

public nonisolated enum TrafficVariableSourceStore {
  public struct Listed: Equatable, Sendable {
    public var source: TrafficVariableSource
    public var isOn: Bool

    public init(source: TrafficVariableSource, isOn: Bool) {
      self.source = source
      self.isOn = isOn
    }
  }

  public static func sources(inSpace spaceId: UUID, db: Database) throws -> [Listed] {
    let on = try Set(RequestVariableSourceStateRecord.where(\.isOn).fetchAll(db).map(\.id))
    let environments = try Set(RequestEnvironmentRecord.where { $0.spaceId.eq(spaceId) }.fetchAll(db).map(\.id))
    var used = [Slot: RequestVariableSourceRecord]()
    for record in try records(inSpace: spaceId, db: db) {
      if let environment = record.environmentId, !environments.contains(environment) {
        continue
      }
      let slot = Slot(name: record.name, environmentId: record.environmentId)
      if let other = used[slot], !precedes(record.id, other.id) {
        continue
      }
      used[slot] = record
    }
    return used.values
      .compactMap(\.source)
      .sorted {
        let order = $0.variable.localizedStandardCompare($1.variable)
        return order == .orderedSame ? precedes($0.id, $1.id) : order == .orderedAscending
      }
      .map { Listed(source: $0, isOn: on.contains($0.id)) }
  }

  public static func save(
    name: String,
    value: String,
    fromHost host: String,
    source: TrafficVariableSource?,
    inSpace spaceId: UUID,
    environment environmentId: UUID?,
    at time: Double,
    newID: UUID,
    db: Database,
  ) throws {
    let name = name.trimmingCharacters(in: .whitespaces)
    guard RequestVariables.isValidName(name) else { throw RequestVariableError.invalidName(name) }
    try RequestVariableStore.checkLayer(environmentId, inSpace: spaceId, db: db)
    if var source {
      source.variable = name
      source.environmentID = environmentId
      guard source.isComplete else { throw TrafficVariableSourceError.incompleteSource(name) }
      try replaceSources(named: name, with: source, inSpace: spaceId, db: db)
      try RequestVariableSourceStateRecord.upsert { RequestVariableSourceStateRecord(id: source.id, isOn: true) }
        .execute(db)
    }
    try setValue(
      value,
      of: name,
      fromHost: host,
      inSpace: spaceId,
      environment: environmentId,
      at: time,
      newID: newID,
      db: db,
    )
  }

  public static func update(
    source sourceID: UUID,
    value: String,
    completedAt: Double,
    newID: UUID,
    db: Database,
  ) throws {
    guard
      let record = try RequestVariableSourceRecord.find(sourceID).fetchOne(db),
      try sources(inSpace: record.spaceId, db: db).contains(where: { $0.source.id == sourceID && $0.isOn })
    else { return }
    let existing = try RequestVariableStore.variable(
      named: record.name,
      inSpace: record.spaceId,
      environment: record.environmentId,
      db: db,
    )
    if let existing {
      guard completedAt > existing.updatedAtTimeInterval, existing.value != value else { return }
    }
    try setValue(
      value,
      of: record.name,
      fromHost: record.host,
      inSpace: record.spaceId,
      environment: record.environmentId,
      at: completedAt,
      newID: newID,
      db: db,
    )
  }

  public static func setOn(_ isOn: Bool, source sourceID: UUID, db: Database) throws {
    guard try RequestVariableSourceRecord.find(sourceID).fetchOne(db) != nil else { return }
    try RequestVariableSourceStateRecord.upsert { RequestVariableSourceStateRecord(id: sourceID, isOn: isOn) }
      .execute(db)
  }

  public static func remove(
    name: String,
    inSpace spaceId: UUID,
    environment environmentId: UUID?,
    db: Database,
  ) throws {
    let ids = try records(named: name, inSpace: spaceId, environment: environmentId, db: db).map(\.id)
    guard !ids.isEmpty else { return }
    try RequestVariableSourceRecord.where { $0.id.in(ids) }.delete().execute(db)
  }

  public static func switchOff(
    name: String,
    inSpace spaceId: UUID,
    environment environmentId: UUID?,
    db: Database,
  ) throws {
    for record in try records(named: name, inSpace: spaceId, environment: environmentId, db: db) {
      try RequestVariableSourceStateRecord.upsert { RequestVariableSourceStateRecord(id: record.id, isOn: false) }
        .execute(db)
    }
  }

  private struct Slot: Hashable {
    let name: String
    let environmentId: UUID?
  }

  private static func records(inSpace spaceId: UUID, db: Database) throws -> [RequestVariableSourceRecord] {
    try RequestVariableSourceRecord.where { $0.spaceId.eq(spaceId) }.fetchAll(db)
  }

  private static func records(
    named name: String,
    inSpace spaceId: UUID,
    environment environmentId: UUID?,
    db: Database,
  ) throws -> [RequestVariableSourceRecord] {
    try RequestVariableSourceRecord
      .where { $0.spaceId.eq(spaceId) && $0.name.eq(name) }
      .fetchAll(db)
      .filter { $0.environmentId == environmentId }
  }

  private static func precedes(_ lhs: UUID, _ rhs: UUID) -> Bool {
    lhs.uuidString < rhs.uuidString
  }

  private static func replaceSources(
    named name: String,
    with source: TrafficVariableSource,
    inSpace spaceId: UUID,
    db: Database,
  ) throws {
    let others = try records(named: name, inSpace: spaceId, environment: source.environmentID, db: db)
      .map(\.id)
      .filter { $0 != source.id }
    if !others.isEmpty {
      try RequestVariableSourceRecord.where { $0.id.in(others) }.delete().execute(db)
    }
    let record = RequestVariableSourceRecord(source, spaceId: spaceId)
    guard try RequestVariableSourceRecord.find(source.id).fetchOne(db) != record else { return }
    try RequestVariableSourceRecord.upsert { record }.execute(db)
  }

  private static func setValue(
    _ value: String,
    of name: String,
    fromHost host: String,
    inSpace spaceId: UUID,
    environment environmentId: UUID?,
    at time: Double,
    newID: UUID,
    db: Database,
  ) throws {
    if
      var existing = try RequestVariableStore.variable(
        named: name,
        inSpace: spaceId,
        environment: environmentId,
        db: db,
      ) {
      existing.value = value
      existing.sourceRequestName = nil
      existing.sourceHost = host
      existing.updatedAtTimeInterval = time
      try RequestVariableRecord.upsert { existing }.execute(db)
    } else {
      try RequestVariableRecord.insert {
        RequestVariableRecord(
          id: newID,
          spaceId: spaceId,
          name: name,
          value: value,
          isSecret: true,
          updatedAtTimeInterval: time,
          sourceHost: host,
          environmentId: environmentId,
        )
      }
      .execute(db)
    }
  }
}

public enum TrafficVariableSourceError: CatalogError, Equatable, Codable, Sendable {
  case incompleteSource(String)

  public func description(in locale: Locale) -> String {
    switch self {
    case let .incompleteSource(name):
      catalogText("The source for “\(name)” needs a host and a header, cookie, parameter or path to read.", in: locale)
    }
  }
}

nonisolated extension RequestVariableSourceRecord {
  public init(_ source: TrafficVariableSource, spaceId: UUID) {
    let scheme = source.scheme?.trimmingCharacters(in: .whitespaces) ?? ""
    self.init(
      id: source.id,
      spaceId: spaceId,
      name: source.variable,
      host: source.host.trimmingCharacters(in: .whitespaces),
      path: source.path,
      kind: source.kind.rawValue,
      expression: source.expression.trimmingCharacters(in: .whitespaces),
      scheme: source.kind.isHeader && !scheme.isEmpty ? scheme : nil,
      environmentId: source.environmentID,
    )
  }

  public var source: TrafficVariableSource? {
    TrafficVariableSource.Kind(rawValue: kind).map {
      TrafficVariableSource(
        id: id,
        variable: name,
        host: host,
        path: path,
        kind: $0,
        expression: expression,
        scheme: scheme,
        environmentID: environmentId,
      )
    }
  }
}
