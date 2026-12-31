import Foundation
import LensDatabase
import LensFoundation
import SQLiteData

public struct SendEnvironment: Equatable, Sendable {
  public let id: UUID?
  public let question: Question?

  public init(id: UUID?, question: Question? = nil) {
    self.id = id
    self.question = question
  }

  public struct Question: Equatable, Sendable {
    public let environmentName: String
    public let request: String

    public init(environmentName: String, request: String) {
      self.environmentName = environmentName
      self.request = request
    }
  }
}

extension WorkspaceStoreClient {
  public static func variableValues(
    inSpace spaceID: UUID?,
    environment environmentID: UUID?,
    database: any DatabaseReader,
  ) async -> [String: String] {
    guard let spaceID else { return [:] }
    let values = try? await database.read { db in
      try RequestVariableStore.values(inSpace: spaceID, environment: environmentID, db: db)
    }
    return values ?? [:]
  }

  public static func selectedEnvironment(inSpace spaceID: UUID?, database: any DatabaseReader) async -> UUID? {
    guard let spaceID else { return nil }
    let selected = try? await database.read { db in try RequestEnvironmentStore.selected(inSpace: spaceID, db: db) }
    return selected ?? nil
  }

  public static func environmentName(_ id: UUID, database: any DatabaseReader) async -> String? {
    let name = try? await database.read { db in try RequestEnvironmentRecord.find(id).fetchOne(db)?.name }
    return name ?? nil
  }

  public static func sendEnvironment(
    of request: RepeatableRequest,
    inSpace spaceID: UUID?,
    database: any DatabaseReader,
  ) async -> SendEnvironment {
    let id = await selectedEnvironment(inSpace: spaceID, database: database)
    guard let name = await askingEnvironment(id, method: request.method, database: database) else {
      return SendEnvironment(id: id)
    }
    let filled = await request.resolvingVariables(
      variableValues(inSpace: spaceID, environment: id, database: database)
    )
    guard let url = filled.url else { return SendEnvironment(id: id) }
    return SendEnvironment(id: id, question: SendEnvironment.Question(
      environmentName: name,
      request: RequestSafety.summary(method: filled.method, url: url),
    ))
  }

  public static func askingEnvironment(
    _ id: UUID?,
    method: String,
    database: any DatabaseReader,
  ) async -> String? {
    guard let id, RequestSafety.canChangeData(method: method) else { return nil }
    let name = try? await database.read { db -> String? in
      guard
        let environment = try RequestEnvironmentRecord.find(id).fetchOne(db),
        try RequestEnvironmentStore.asks(environment, db: db)
      else { return nil }
      return environment.name
    }
    return name ?? nil
  }

  public static func inheritance(
    inCollection collectionID: UUID?,
    ofSpace spaceID: UUID?,
    database: any DatabaseReader,
  ) async -> RequestInheritance {
    guard let collectionID, let spaceID else { return RequestInheritance() }
    let read = try? await database.read { db in
      try RequestAuthStore.inheritance(inCollection: collectionID, ofSpace: spaceID, db: db)
    }
    return read ?? RequestInheritance()
  }

  public static func inheritance(
    bySavedRequest request: RepeatableRequest,
    database: any DatabaseReader,
  ) async -> RequestInheritance {
    guard case let .saved(id) = request.source else { return RequestInheritance() }
    let read = try? await database.read { db in try RequestAuthStore.inheritance(bySavedRequest: id, db: db) }
    return read ?? RequestInheritance()
  }

  public static func filled(
    _ request: RepeatableRequest,
    inCollection collectionID: UUID? = nil,
    ofSpace spaceID: UUID?,
    database: any DatabaseReader,
  ) async -> (request: RepeatableRequest, notSet: [String]) {
    let inherited = collectionID == nil
      ? await inheritance(bySavedRequest: request, database: database)
      : await inheritance(inCollection: collectionID, ofSpace: spaceID, database: database)
    let environmentID = await selectedEnvironment(inSpace: spaceID, database: database)
    let values = await variableValues(inSpace: spaceID, environment: environmentID, database: database)
    let merged = request.inheriting(inherited)
    return (merged.resolvingVariables(values), merged.variableNames.filter { values[$0] == nil })
  }

  public func storeCaptured(
    _ outcome: VariableSend.Outcome,
    from requestName: String,
    inSpace spaceID: UUID?,
    environment environmentID: UUID?,
    at time: Double,
    newID: () -> UUID,
  ) async -> String? {
    do {
      try await writeCaptured(
        outcome,
        from: requestName,
        inSpace: spaceID,
        environment: environmentID,
        at: time,
        newID: newID,
      )
      return nil
    } catch {
      return error.localizedDescription
    }
  }

  func writeCaptured(
    _ outcome: VariableSend.Outcome,
    from requestName: String,
    inSpace spaceID: UUID?,
    environment environmentID: UUID?,
    at time: Double,
    newID: () -> UUID,
  ) async throws {
    guard let spaceID, !outcome.found.isEmpty else { return }
    let names = outcome.found.keys.sorted()
    let change = WorkspaceWrite.storeCapturedVariables(CapturedVariablesWrite(
      values: outcome.found,
      requestName: requestName,
      spaceID: spaceID,
      environmentID: environmentID,
      capturedAt: time,
      newIDs: Dictionary(uniqueKeysWithValues: names.map { ($0, newID()) }),
    ))
    _ = try await Task { [write] in try await write(change) }.value
  }

  public func sendWithVariables(
    _ request: RepeatableRequest,
    transactionID: UUID,
    inSpace spaceID: UUID?,
    environment: SendEnvironment? = nil,
    database: any DatabaseReader,
    gate: RefreshGate = .shared,
    at time: Double,
    newID: () -> UUID,
    send: (RepeatableRequest, UUID) async -> String?,
    response: (UUID) async -> CapturedResponse?,
  ) async -> VariableSend.Outcome {
    let inherited = await Self.inheritance(bySavedRequest: request, database: database)
    var environmentID = environment?.id
    if environment == nil {
      environmentID = await Self.selectedEnvironment(inSpace: spaceID, database: database)
    }
    var savedID: UUID?
    if case let .saved(id) = request.source {
      savedID = id
    }
    let outgoing = request.inheriting(inherited)
    let plan = await Self.refreshPlan(
      forSavedRequest: savedID,
      inCollection: nil,
      ofSpace: spaceID,
      environment: environmentID,
      auth: outgoing.attachedAuth,
      database: database,
      gate: gate,
    )
    let sent = await sendRefreshing(
      outgoing,
      plan: plan,
      transactionID: transactionID,
      inSpace: spaceID,
      environment: environmentID,
      database: database,
      gate: gate,
      at: time,
      newID: newID,
      send: send,
      response: response,
    )
    var outcome = VariableSend.Outcome(
      failure: sent.failure,
      refresh: sent.refresh,
      transactionID: sent.transactionID,
    )
    let rules = request.captures.filter(\.isComplete)
    guard sent.failure == nil, !rules.isEmpty else { return outcome }
    let extracted = await VariableSend.extract(rules, from: response(sent.transactionID))
    outcome.found = extracted.found
    outcome.results = extracted.results
    outcome.storeFailure = await storeCaptured(
      outcome,
      from: request.name,
      inSpace: spaceID,
      environment: environmentID,
      at: time,
      newID: newID,
    )
    return outcome
  }
}
