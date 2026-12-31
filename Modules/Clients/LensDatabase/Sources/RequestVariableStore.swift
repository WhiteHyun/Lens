import Foundation
import LensFoundation
import SQLiteData

public nonisolated enum RequestVariableStore {
  public static func variables(
    inSpace spaceId: UUID,
    environment environmentId: UUID?,
    db: Database,
  ) throws -> [RequestVariableRecord] {
    try allVariables(inSpace: spaceId, db: db).filter { $0.environmentId == environmentId }
  }

  public static func allVariables(inSpace spaceId: UUID, db: Database) throws -> [RequestVariableRecord] {
    try RequestVariableRecord
      .where { $0.spaceId.eq(spaceId) }
      .fetchAll(db)
      .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
  }

  public static func effectiveVariables(
    inSpace spaceId: UUID,
    environment environmentId: UUID?,
    db: Database,
  ) throws -> [RequestVariableRecord] {
    let all = try allVariables(inSpace: spaceId, db: db)
    let own = environmentId == nil ? [] : all.filter { $0.environmentId == environmentId }
    let ownNames = Set(own.map(\.name))
    return (own + all.filter { $0.environmentId == nil && !ownNames.contains($0.name) })
      .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
  }

  public static func templateVariables(inSpace spaceId: UUID, db: Database) throws -> TemplateVariables {
    let selected = try RequestEnvironmentStore.selected(inSpace: spaceId, db: db)
    let environment = try selected.flatMap { try RequestEnvironmentRecord.find($0).fetchOne(db) }
    let names: [(String, UUID?)] = try RequestVariableRecord
      .where { $0.spaceId.eq(spaceId) }
      .select { ($0.name, $0.environmentId) }
      .fetchAll(db)
    return try TemplateVariables(
      environment: environment,
      environmentNames: environment.map { environment in names.filter { $0.1 == environment.id }.map(\.0) } ?? [],
      sharedNames: names.filter { $0.1 == nil }.map(\.0),
      sources: TrafficVariableSourceStore.sources(inSpace: spaceId, db: db),
    )
  }

  public static func values(
    inSpace spaceId: UUID,
    environment environmentId: UUID?,
    db: Database,
  ) throws -> [String: String] {
    try Dictionary(
      effectiveVariables(inSpace: spaceId, environment: environmentId, db: db).map { ($0.name, $0.value) },
      uniquingKeysWith: { first, _ in first },
    )
  }

  public static func set(
    id: UUID,
    name: String,
    value: String,
    isSecret: Bool,
    inSpace spaceId: UUID,
    environment environmentId: UUID?,
    at time: Double,
    db: Database,
  ) throws {
    let name = name.trimmingCharacters(in: .whitespaces)
    guard RequestVariables.isValidName(name) else { throw RequestVariableError.invalidName(name) }
    let existing = try RequestVariableRecord.find(id).fetchOne(db)
    let layer = existing.map(\.environmentId) ?? environmentId
    try checkLayer(layer, inSpace: spaceId, db: db)
    if let sameName = try variable(named: name, inSpace: spaceId, environment: layer, db: db), sameName.id != id {
      throw RequestVariableError.nameInUse(name)
    }
    if let existing, existing.name != name {
      try TrafficVariableSourceStore.switchOff(
        name: existing.name,
        inSpace: existing.spaceId,
        environment: existing.environmentId,
        db: db,
      )
    }
    let record = RequestVariableRecord(
      id: id,
      spaceId: spaceId,
      name: name,
      value: value,
      isSecret: isSecret,
      sourceRequestName: existing?.value == value ? existing?.sourceRequestName : nil,
      updatedAtTimeInterval: existing?.value == value ? existing?.updatedAtTimeInterval ?? time : time,
      sourceHost: existing?.value == value ? existing?.sourceHost : nil,
      environmentId: layer,
    )
    try RequestVariableRecord.upsert { record }.execute(db)
  }

  public static func delete(id: UUID, db: Database) throws {
    if let record = try RequestVariableRecord.find(id).fetchOne(db) {
      try TrafficVariableSourceStore.switchOff(
        name: record.name,
        inSpace: record.spaceId,
        environment: record.environmentId,
        db: db,
      )
    }
    try RequestVariableRecord.find(id).delete().execute(db)
  }

  public static func storeCaptured(
    _ values: [String: String],
    from requestName: String,
    inSpace spaceId: UUID,
    environment environmentId: UUID?,
    at time: Double,
    newID: (String) -> UUID,
    db: Database,
  ) throws {
    try checkLayer(environmentId, inSpace: spaceId, db: db)
    for (name, value) in values.sorted(by: { $0.key < $1.key }) where RequestVariables.isValidName(name) {
      if var existing = try variable(named: name, inSpace: spaceId, environment: environmentId, db: db) {
        existing.value = value
        existing.sourceRequestName = requestName
        existing.sourceHost = nil
        existing.updatedAtTimeInterval = time
        try RequestVariableRecord.upsert { existing }.execute(db)
      } else {
        let shared = try environmentId == nil
          ? nil
          : variable(named: name, inSpace: spaceId, environment: nil, db: db)
        try RequestVariableRecord.insert {
          RequestVariableRecord(
            id: newID(name),
            spaceId: spaceId,
            name: name,
            value: value,
            isSecret: shared?.isSecret ?? true,
            sourceRequestName: requestName,
            updatedAtTimeInterval: time,
            environmentId: environmentId,
          )
        }
        .execute(db)
      }
    }
  }

  static func variable(
    named name: String,
    inSpace spaceId: UUID,
    environment environmentId: UUID?,
    db: Database,
  ) throws -> RequestVariableRecord? {
    try RequestVariableRecord
      .where { $0.spaceId.eq(spaceId) && $0.name.eq(name) }
      .fetchAll(db)
      .first { $0.environmentId == environmentId }
  }

  static func checkLayer(_ environmentId: UUID?, inSpace spaceId: UUID, db: Database) throws {
    guard let environmentId else { return }
    guard try RequestEnvironmentStore.contains(environmentId, inSpace: spaceId, db: db) else {
      throw RequestEnvironmentError.unknownEnvironment(environmentId)
    }
  }

  public static func captures(forRequest requestId: UUID, db: Database) throws -> [VariableCapture] {
    guard let record = try SavedRequestCaptureRecord.find(requestId).fetchOne(db) else { return [] }
    return try JSONDecoder().decode([VariableCapture].self, from: record.capturesData)
  }

  public static func captures(inSpace spaceId: UUID, db: Database) throws -> [UUID: [VariableCapture]] {
    let records = try SavedRequestCaptureRecord
      .join(SavedRequest.all) { $0.id.eq($1.id) }
      .join(SavedRequestCollection.all) { _, requests, collections in requests.collectionId.eq(collections.id) }
      .where { _, _, collections in collections.spaceId.eq(spaceId) }
      .select { captures, _, _ in captures }
      .fetchAll(db)
    var captures = [UUID: [VariableCapture]]()
    for record in records {
      captures[record.id] = try? JSONDecoder().decode([VariableCapture].self, from: record.capturesData)
    }
    return captures
  }

  public static func setCaptures(_ captures: [VariableCapture], forRequest requestId: UUID, db: Database) throws {
    let captures = captures.filter(\.isComplete)
    guard !captures.isEmpty else {
      try SavedRequestCaptureRecord.find(requestId).delete().execute(db)
      return
    }
    let record = try SavedRequestCaptureRecord(id: requestId, capturesData: JSONEncoder.sorted.encode(captures))
    guard try SavedRequestCaptureRecord.find(requestId).fetchOne(db) != record else { return }
    try SavedRequestCaptureRecord.upsert { record }.execute(db)
  }
}

public enum RequestVariableError: CatalogError, Equatable, Codable, Sendable {
  case invalidName(String)
  case nameInUse(String)

  public func description(in locale: Locale) -> String {
    switch self {
    case let .invalidName(name):
      catalogText("“\(name)” can’t be a variable name. Use letters, numbers, _, - and . only.", in: locale)
    case let .nameInUse(name):
      catalogText("A variable named “\(name)” already exists.", in: locale)
    }
  }
}

extension JSONEncoder {
  static var sorted: JSONEncoder {
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    return encoder
  }
}

extension TemplateVariables {
  public init(
    environment: RequestEnvironmentRecord?,
    environmentNames: [String],
    sharedNames: [String],
    sources: [TrafficVariableSourceStore.Listed],
  ) {
    var layers = [String: Layer]()
    for name in sharedNames {
      layers[name] = .shared
    }
    if let environment {
      for name in environmentNames {
        layers[name] = .environment(environment.name)
      }
    }
    let waiting = sources
      .filter { $0.isOn && ($0.source.environmentID == nil || $0.source.environmentID == environment?.id) }
      .map(\.source.variable)
    self.init(
      environmentName: environment?.name,
      layers: layers,
      pending: Set(waiting).subtracting(layers.keys),
    )
  }
}
