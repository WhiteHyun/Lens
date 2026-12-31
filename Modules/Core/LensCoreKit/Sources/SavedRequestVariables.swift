import Foundation
import LensDatabase
import LensFoundation
import LensMCPServer
import SQLiteData
import WorkspaceStoreClient

@MainActor
public enum SavedRequestVariables {
  public static func fill(
    _ request: SavedRequestRecord,
    inSpace spaceID: UUID,
    environment environmentID: UUID?,
    database: any DatabaseReader,
  ) async -> SavedRequestRecord {
    let template = RepeatableRequest(
      id: request.id,
      source: .saved(request.id),
      name: request.name,
      method: request.method,
      urlString: request.url,
      headers: request.headers.map { OrderedRequestHeader(name: $0.name, value: $0.value) },
      body: request.body,
      auth: request.auth,
    )
    let inherited = await WorkspaceStoreClient.inheritance(
      inCollection: request.collectionID,
      ofSpace: spaceID,
      database: database,
    )
    let merged = template.inheriting(inherited)
    guard merged != template || !merged.variableNames.isEmpty || merged.auth != nil else { return request }
    let values = merged.variableNames.isEmpty
      ? [:]
      : await WorkspaceStoreClient.variableValues(inSpace: spaceID, environment: environmentID, database: database)
    let resolved = merged.resolvingVariables(values)
    var filled = request
    filled.url = resolved.urlString
    filled.headers = resolved.headers.map { OrderedHeader(name: $0.name, value: $0.value) }
    filled.body = resolved.body
    filled.auth = nil
    return filled
  }

  public static func hasRules(_ request: ReplayRequest, database: any DatabaseReader) async -> Bool {
    guard case let .savedRequest(id) = request.source else { return false }
    let rules = try? await database.read { db in try RequestVariableStore.captures(forRequest: id, db: db) }
    return rules?.isEmpty == false
  }

  public static func capture(
    after request: ReplayRequest,
    completed: Bool,
    inSpace spaceID: UUID,
    core: any CoreClient,
    database: any DatabaseReader,
    store: WorkspaceStoreClient?,
  ) async -> [String] {
    guard completed, case let .savedRequest(id) = request.source, let store else { return [] }
    let read = try? await database.read { db -> (name: String, rules: [VariableCapture])? in
      guard let saved = try SavedRequest.find(id).fetchOne(db) else { return nil }
      return try (saved.name, RequestVariableStore.captures(forRequest: id, db: db))
    }
    guard let read, !read.rules.isEmpty else { return [] }
    let outcome = await VariableSend.extract(
      read.rules,
      from: CapturedResponse.awaiting(request.transactionID, from: core),
    )
    let failure = await store.storeCaptured(
      outcome,
      from: read.name,
      inSpace: spaceID,
      environment: request.environmentID,
      at: Date.now.timeIntervalSinceReferenceDate,
      newID: { UUID() },
    )
    return failure == nil ? outcome.found.keys.sorted() : []
  }
}
