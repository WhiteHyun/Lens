import Foundation
import LensDatabase
import LensFoundation
import LensMCPServer
import ProxyEngine
import SpaceAccessClient
import SQLiteData
import WorkspaceStoreClient

@MainActor
public struct CollectionWrites {
  public let spaceID: UUID
  public let store: WorkspaceStoreClient
  public let database: any DatabaseReader

  public init(spaceID: UUID, store: WorkspaceStoreClient, database: any DatabaseReader) {
    self.spaceID = spaceID
    self.store = store
    self.database = database
  }

  private func collection(_ id: UUID) async throws -> RequestCollection? {
    let spaceID = spaceID
    return try await database.read { db in
      try RequestLibraryReads.collections(inSpace: spaceID, db: db).first { $0.id == id }
    }
  }

  public func saveCollection(id: UUID?, name: String, parentID: UUID?) async throws -> RequestCollection {
    if let id {
      if try await collection(id)?.name != name {
        _ = try await store.write(.renameCollection(id: id, name: name, spaceID: spaceID))
      }
      guard let renamed = try await collection(id) else { throw WorkspaceWriteError.unknownCollection(id) }
      return renamed
    }
    let id = UUID()
    _ = try await store.write(.createCollection(
      id: id,
      name: name,
      parentID: parentID,
      spaceID: spaceID,
      createdAt: Date.now.timeIntervalSinceReferenceDate,
    ))
    return RequestCollection(id: id, parentID: parentID, name: name, requests: [])
  }

  public func setHeaders(_ headers: [OrderedHeader], forCollection id: UUID) async throws -> RequestCollection {
    _ = try await store.write(.setCollectionHeaders(
      id: id,
      headers: headers.map { OrderedRequestHeader(name: $0.name, value: $0.value) },
      spaceID: spaceID,
    ))
    guard let changed = try await collection(id) else { throw WorkspaceWriteError.unknownCollection(id) }
    return changed
  }

  public func setAuth(_ auth: RequestAuth?, forCollection id: UUID) async throws -> RequestCollection {
    _ = try await store.write(.setCollectionAuth(id: id, auth: auth, spaceID: spaceID))
    guard let changed = try await collection(id) else { throw WorkspaceWriteError.unknownCollection(id) }
    return changed
  }

  public func setRefresh(_ requestID: UUID?, forCollection id: UUID) async throws -> RequestCollection {
    _ = try await store.write(.setCollectionRefresh(id: id, requestID: requestID, spaceID: spaceID))
    guard let changed = try await collection(id) else { throw WorkspaceWriteError.unknownCollection(id) }
    return changed
  }

  public func setLogin(_ requestID: UUID?, forCollection id: UUID) async throws -> RequestCollection {
    _ = try await store.write(.setCollectionLogin(id: id, requestID: requestID, spaceID: spaceID))
    guard let changed = try await collection(id) else { throw WorkspaceWriteError.unknownCollection(id) }
    return changed
  }

  public func moveItem(_ item: CollectionItemRef, toCollection collectionID: UUID?, index: Int?) async throws {
    let treeItem: CollectionTree.Item =
      switch item {
      case let .collection(id): .collection(id)
      case let .request(id): .request(id)
      }
    _ = try await store.write(.moveCollectionItem(treeItem, toCollection: collectionID, index: index, spaceID: spaceID))
  }

  public func deleteCollection(id: UUID) async throws -> DeletedCollection {
    guard let collection = try await collection(id) else { throw WorkspaceWriteError.unknownCollection(id) }
    guard case let .collectionRemoved(removed) = try await store.write(.deleteCollection(id: id, spaceID: spaceID)) else {
      throw WorkspaceWriteError.unknownCollection(id)
    }
    return DeletedCollection(
      collection: collection,
      requestCount: removed.requests,
      collectionCount: removed.collections,
    )
  }

  public func saveEnvironment(id: UUID?, name: String) async throws -> RequestEnvironment {
    if let id {
      let spaceID = spaceID
      guard try await database.read({ db in try RequestEnvironmentStore.contains(id, inSpace: spaceID, db: db) }) else {
        throw RequestEnvironmentError.unknownEnvironment(id)
      }
    }
    let result = try await store.write(.saveEnvironment(id: id ?? UUID(), name: name, spaceID: spaceID))
    guard case let .environmentSaved(saved) = result else { throw RequestEnvironmentError.invalidName }
    return RequestEnvironment(id: saved.id, name: saved.name)
  }

  public func deleteEnvironment(id: UUID) async throws -> DeletedEnvironment {
    let spaceID = spaceID
    let valueCount = try await database.read { db in
      guard try RequestEnvironmentStore.contains(id, inSpace: spaceID, db: db) else {
        throw RequestEnvironmentError.unknownEnvironment(id)
      }
      return try RequestEnvironmentStore.valueCount(of: id, db: db)
    }
    guard case let .environmentDeleted(deleted) = try await store.write(.deleteEnvironment(id: id, spaceID: spaceID))
    else { throw RequestEnvironmentError.unknownEnvironment(id) }
    return DeletedEnvironment(
      environment: RequestEnvironment(id: deleted.id, name: deleted.name),
      valueCount: valueCount,
    )
  }

  public func saveRequest(_ request: SavedRequestRecord) async throws -> SavedRequestRecord {
    let headersData = try Self.headersData(of: request)
    let requestID = request.id
    let stored = try await database.read { db in
      try RequestVariableStore.captures(forRequest: requestID, db: db)
    }
    let captures = try Self.captures(of: request, stored: stored)
    _ = try await store.write(.putSavedRequest(SavedRequestPut(
      id: request.id,
      collectionID: request.collectionID,
      name: request.name,
      method: request.method,
      url: request.url,
      headersData: headersData,
      body: request.body,
      spaceID: spaceID,
      auth: request.auth,
      captures: captures,
    )))
    return request
  }

  public func deleteRequest(id: UUID) async throws -> SavedRequestRecord {
    guard case let .requestDeleted(row) = try await store.write(.deleteSavedRequest(id: id, spaceID: spaceID)) else {
      throw WorkspaceWriteError.unknownRequest(id)
    }
    return try RequestLibraryReads.record(row)
  }

  public nonisolated static func headersData(of request: SavedRequestRecord) throws(ControlFailure) -> Data {
    do {
      return try JSONEncoder().encode(request.headers.map { OrderedRequestHeader(name: $0.name, value: $0.value) })
    } catch {
      throw ControlFailure("Lens couldn't save the request's headers: \(englishDescription(of: error))")
    }
  }

  public nonisolated static func captures(
    of request: SavedRequestRecord,
    stored: [VariableCapture],
  ) throws(ControlFailure) -> [VariableCapture] {
    var captures = [VariableCapture]()
    for (index, rule) in request.saveFromResponse.enumerated() {
      let capture = VariableCapture(rule)
      if !stored.contains(capture) {
        guard capture.isComplete else {
          throw ControlFailure(
            "save_from_response[\(index)]: “\(rule.variable)” can't be a variable's name. "
              + "Use letters, digits, _, - and . only."
          )
        }
        guard capture.hasReadableExpression else {
          throw ControlFailure(
            "save_from_response[\(index)]: Lens can't read “\(rule.expression)” as a JSON path. "
              + "It takes keys and indexes only ($.data.token, items[0].id, [\"a key\"]), not wildcards or filters."
          )
        }
      }
      captures.append(capture)
    }
    return captures
  }

  public nonisolated static func failure(_ error: any Error) -> ControlFailure {
    switch error {
    case let failure as ControlFailure:
      failure
    case let WorkspaceWriteError.unknownCollection(id):
      ControlFailure("No collection in the active Space has id \(id.uuidString). Call list_requests for current ids.")
    case let WorkspaceWriteError.unknownRequest(id):
      ControlFailure("No saved request in the active Space has id \(id.uuidString). Call list_requests for current ids.")
    case let error as CollectionsError:
      ControlFailure(englishDescription(of: error))
    case let error as CollectionHeaderError:
      ControlFailure(englishDescription(of: error))
    case let RequestEnvironmentError.unknownEnvironment(id):
      ControlFailure("No environment in the active Space has id \(id.uuidString). Call list_requests for current ids.")
    case let error as RequestEnvironmentError:
      ControlFailure(englishDescription(of: error))
    case let error where SpacePersistenceError.isReadOnlyRefusal(error):
      ControlFailure("The shared Space is read-only for you, so Lens can't change its Collections.")
    default:
      ControlFailure("Lens couldn't save the change: \(englishDescription(of: error))")
    }
  }
}
