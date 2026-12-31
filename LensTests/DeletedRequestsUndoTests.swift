import AppFeature
import CollectionsFeature
import ComposableArchitecture
import Foundation
import LensDatabase
import LensFoundation
import LensPersistence
import SQLiteData
import Testing
import WorkspaceStoreClient
@testable import Lens
@testable import ToastUI

@MainActor
struct DeletedRequestsUndoTests {
  private nonisolated static let api: UUID = .init()
  private nonisolated static let orders: UUID = .init()
  private nonisolated static let login: UUID = .init()

  private func makeAppState() throws -> (AppState, any DatabaseWriter) {
    let persistence = try PersistenceManager(database: LensDatabase.makeTemporary())
    persistence.ensureDefaultSpace()
    try persistence.database.write { db in
      try CollectionStore.createCollection(id: Self.api, name: "API", parentID: nil, inSpace: Space.defaultID, db: db)
      for (index, id) in [Self.orders, Self.login].enumerated() {
        try SavedRequest.insert {
          SavedRequest(
            id: id,
            collectionId: Self.api,
            name: id == Self.orders ? "Orders" : "Login",
            method: "GET",
            urlString: "https://example.com/\(index)",
            headersData: Data("[]".utf8),
            sortOrder: index,
            createdAtTimeInterval: 0,
          )
        }.execute(db)
      }
    }
    let appState = withDependencies {
      $0.defaultDatabase = persistence.database
      $0.defaultAppStorage = .inMemory
      $0[WorkspaceStoreClient.self] = .writing(to: persistence.database)
    } operation: {
      AppState(persistence: persistence)
    }
    return (appState, persistence.database)
  }

  private func items(_ database: any DatabaseWriter) throws -> [CollectionTree.Item] {
    let tree = try database.read { db in try CollectionStore.tree(forSpace: Space.defaultID, db: db) }
    return tree.items(in: nil) + tree.items(in: Self.api)
  }

  private func wait(until isDone: () throws -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(5)
    while try !isDone(), ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(5))
    }
    try #require(try isDone())
  }

  @Test
  func `a deleted collection comes back with ⌘Z, and Redo deletes it again`() async throws {
    let (appState, database) = try makeAppState()
    let undoManager = UndoManager()
    appState.collectionsUndo.scopeChanged(to: Space.defaultID)
    appState.collectionsUndo.pageShown(UUID(), undoManager: undoManager)
    let all: [CollectionTree.Item] = [.collection(Self.api), .request(Self.orders), .request(Self.login)]
    #expect(try items(database) == all)
    let loading = appState.appStore.send(.collections(.task))
    defer { loading.cancel() }
    try await wait { !appState.appStore.collections.library.requests.isEmpty }

    await appState.appStore.send(.collections(.deleteCollectionButtonTapped(Self.api))).finish()
    #expect(try items(database).isEmpty)
    #expect(undoManager.undoActionName == "Delete Collection")
    let toast = ToastCenter.shared.queue.toasts.last { $0.topic == .deletedSavedRequests }
    #expect(toast?.message == "Deleted “API” and 2 requests")

    undoManager.undo()
    try await wait { try items(database) == all }
    undoManager.redo()
    try await wait { try items(database).isEmpty }
    try await wait { undoManager.canUndo }
    undoManager.undo()
    try await wait { try items(database) == all }
  }

  @Test
  func `a request whose collection is gone says so and isn't tried again`() async throws {
    let (appState, database) = try makeAppState()
    let undoManager = UndoManager()
    appState.collectionsUndo.scopeChanged(to: Space.defaultID)
    appState.collectionsUndo.pageShown(UUID(), undoManager: undoManager)
    let loading = appState.appStore.send(.collections(.task))
    defer { loading.cancel() }
    try await wait { !appState.appStore.collections.library.requests.isEmpty }

    await appState.appStore.send(.collections(.deleteRequestButtonTapped(Self.orders))).finish()
    #expect(undoManager.undoActionName == "Delete Request")
    try await database.write { db in try SavedRequestCollection.delete().execute(db) }
    undoManager.undo()
    try await wait { appState.appStore.collections.alert != nil }
    #expect(!undoManager.canUndo)
  }
}
