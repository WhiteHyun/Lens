import DesignTokens
import Foundation
import LensCoreKit
import LensDatabase
import LensFoundation
import LensMCPProtocol
import LensMCPServer
import ProxyEngine
import SpaceAccessClient
import SQLiteData
import StructuredQueries
import WorkspaceStoreClient

extension MCPRuleControl {
  func requestLibrary() async throws(ControlFailure) -> RequestLibrary {
    guard let appState else { throw ControlFailure("Lens is not ready. Try again in a moment.") }
    let spaceID = appState.activeSpaceId
    let library = RequestLibrary(
      spaceName: appState.activeSpace?.name ?? "Space",
      canEdit: appState.spaceAccess(for: spaceID).canPersistWorkspaceChanges,
    )
    do {
      return try await database.read { db in
        var library = library
        library.collections = try Self.collections(inSpace: spaceID, db: db)
        library.environments = try RequestLibraryReads.environments(inSpace: spaceID, db: db)
        library.activeEnvironmentID = try RequestEnvironmentStore.selected(inSpace: spaceID, db: db)
        return library
      }
    } catch {
      throw ControlFailure("Lens couldn't read Collections: \(englishDescription(of: error))")
    }
  }

  func saveCollection(id: UUID?, name: String, parentID: UUID?, client: ClientIdentity?) async throws(ControlFailure)
    -> RequestCollection {
    let action = id == nil ? "Create collection “\(name)”" : "Rename collection to “\(name)”"
    return try await changeCollections(action, client: client) { writes in
      try await writes.saveCollection(id: id, name: name, parentID: parentID)
    }
  }

  func setCollectionHeaders(id: UUID, headers: [OrderedHeader], client: ClientIdentity?) async throws(ControlFailure)
    -> RequestCollection {
    let name = await (try? requestLibrary())?.collection(id: id)?.name
    let action = headers.isEmpty ? "Remove shared headers from" : "Set shared headers of"
    return try await changeCollections("\(action) collection “\(name ?? id.uuidString)”", client: client) { writes in
      try await writes.setHeaders(headers, forCollection: id)
    }
  }

  func setCollectionAuth(id: UUID, auth: RequestAuth?, client: ClientIdentity?) async throws(ControlFailure)
    -> RequestCollection {
    let name = await (try? requestLibrary())?.collection(id: id)?.name
    let action = auth == nil ? "Remove the auth setting from" : "Set the auth of"
    return try await changeCollections("\(action) collection “\(name ?? id.uuidString)”", client: client) { writes in
      try await writes.setAuth(auth, forCollection: id)
    }
  }

  func setCollectionRefresh(id: UUID, requestID: UUID?, client: ClientIdentity?) async throws(ControlFailure)
    -> RequestCollection {
    let name = await (try? requestLibrary())?.collection(id: id)?.name
    let action = requestID == nil ? "Remove the refresh request from" : "Set the refresh request of"
    return try await changeCollections("\(action) collection “\(name ?? id.uuidString)”", client: client) { writes in
      try await writes.setRefresh(requestID, forCollection: id)
    }
  }

  func setCollectionLogin(id: UUID, requestID: UUID?, client: ClientIdentity?) async throws(ControlFailure)
    -> RequestCollection {
    let name = await (try? requestLibrary())?.collection(id: id)?.name
    let action = requestID == nil ? "Remove the login request from" : "Set the login request of"
    return try await changeCollections("\(action) collection “\(name ?? id.uuidString)”", client: client) { writes in
      try await writes.setLogin(requestID, forCollection: id)
    }
  }

  func moveCollectionItem(
    _ item: CollectionItemRef,
    toCollection collectionID: UUID?,
    index: Int?,
    client: ClientIdentity?,
  ) async throws(ControlFailure) {
    let library = try? await requestLibrary()
    let name: String? =
      switch item {
      case let .collection(id): library?.collection(id: id)?.name
      case let .request(id): library?.request(id: id)?.name
      }
    let target = collectionID.flatMap { library?.collection(id: $0)?.name }.map { "“\($0)”" } ?? "the top level"
    try await changeCollections("Move “\(name ?? "item")” to \(target)", client: client) { writes in
      try await writes.moveItem(item, toCollection: collectionID, index: index)
    }
  }

  func deleteCollection(id: UUID, client: ClientIdentity?) async throws(ControlFailure) -> DeletedCollection {
    let name = await (try? requestLibrary())?.collection(id: id)?.name
    return try await changeCollections("Delete collection “\(name ?? id.uuidString)”", client: client) { writes in
      try await writes.deleteCollection(id: id)
    }
  }

  func saveEnvironment(id: UUID?, name: String, client: ClientIdentity?) async throws(ControlFailure)
    -> RequestEnvironment {
    let action = id == nil ? "Create environment “\(name)”" : "Rename environment to “\(name)”"
    return try await changeCollections(action, client: client, changing: "environments") { writes in
      try await writes.saveEnvironment(id: id, name: name)
    }
  }

  func deleteEnvironment(id: UUID, client: ClientIdentity?) async throws(ControlFailure) -> DeletedEnvironment {
    let name = await (try? requestLibrary())?.environments.first { $0.id == id }?.name
    return try await changeCollections(
      "Delete environment “\(name ?? id.uuidString)”",
      client: client,
      changing: "environments",
    ) { writes in
      try await writes.deleteEnvironment(id: id)
    }
  }

  func saveRequest(_ request: SavedRequestRecord, client: ClientIdentity?) async throws(ControlFailure)
    -> SavedRequestRecord {
    _ = try CollectionWrites.headersData(of: request)
    return try await changeCollections("Save request “\(request.name)”", client: client) { writes in
      try await writes.saveRequest(request)
    }
  }

  func deleteRequest(id: UUID, client: ClientIdentity?) async throws(ControlFailure) -> SavedRequestRecord {
    let name = await (try? requestLibrary())?.request(id: id)?.name
    return try await changeCollections("Delete saved request “\(name ?? id.uuidString)”", client: client) { writes in
      try await writes.deleteRequest(id: id)
    }
  }

  private func changeCollections<T: Sendable>(
    _ action: String,
    client: ClientIdentity?,
    changing what: String = "Collections",
    _ write: @escaping @MainActor (CollectionWrites) async throws -> T,
  ) async throws(ControlFailure) -> T {
    try await perform(action, client: client) { appState throws(ControlFailure) in
      let spaceID = appState.activeSpaceId
      guard appState.spaceAccess(for: spaceID).canPersistWorkspaceChanges else {
        throw ControlFailure(
          "The Space “\(appState.activeSpace?.name ?? "Space")” is read-only for you, so Lens can't change its "
            + "\(what)."
        )
      }
      let value: T
      do {
        value = try await write(CollectionWrites(spaceID: spaceID, store: workspaceStore, database: database))
      } catch {
        throw CollectionWrites.failure(error)
      }
      if let refusal = await appState.sharedWorkspaceChangeRefusal(in: spaceID) {
        throw ControlFailure(refusal)
      }
      return value
    }
  }

  private nonisolated static func collections(inSpace spaceID: UUID, db: Database) throws -> [RequestCollection] {
    try RequestLibraryReads.collections(inSpace: spaceID, db: db)
  }

  private nonisolated static func record(_ row: SavedRequest) throws -> SavedRequestRecord {
    try RequestLibraryReads.record(row)
  }
}
