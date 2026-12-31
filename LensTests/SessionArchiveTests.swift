import ComposableArchitecture
import Foundation
import LensDatabase
import LensFoundation
import LensPersistence
import SQLiteData
import Testing
@testable import Lens
@testable import ProxyEngine

@MainActor
struct SessionArchiveTests {
  private func makeLibrary() throws -> (CaptureRunLibrary, CaptureStore) {
    let database = try LensDatabase.makeTemporary()
    SpaceStore(database: database).ensureDefaultSpace()
    let store = CaptureStore(database: database)
    return (CaptureRunLibrary(captureStore: store), store)
  }

  private func makeTransaction() throws -> HttpTransaction {
    try HttpTransaction(
      sequenceNumber: 1,
      method: "GET",
      url: #require(URL(string: "https://api.example.com/v1/users")),
      host: "api.example.com",
      requestHeaders: [],
      requestBody: Data("hello".utf8),
      requestSize: 5,
      isHTTPS: true,
      clientAddress: "127.0.0.1",
    )
  }

  @Test
  func `purge removes only runs archived past the retention window`() throws {
    let (library, store) = try makeLibrary()
    let fresh = try #require(library.saveCapture(
      metadata: CaptureMetadata(name: "Fresh"),
      transactions: [makeTransaction()],
      spaceId: Space.defaultID,
    ))
    let stale = try #require(library.saveCapture(
      metadata: CaptureMetadata(name: "Stale"),
      transactions: [makeTransaction()],
      spaceId: Space.defaultID,
    ))

    try store.setArchived(id: fresh.id, archivedAt: Date())
    try store.setArchived(id: stale.id, archivedAt: Date().addingTimeInterval(-40 * 86400))

    let removed = library.purgeExpiredArchives(retentionDays: 30)
    #expect(removed == 1)

    let remainingIDs = try Set(store.loadRuns(forSpace: Space.defaultID).map(\.id))
    #expect(remainingIDs.contains(fresh.id))
    #expect(!remainingIDs.contains(stale.id))
  }

  @Test
  func `what was deleted before the launch is dropped, and what was deleted since stays for Undo`() async throws {
    let database = try LensDatabase.makeTemporary()
    SpaceStore(database: database).ensureDefaultSpace()
    let store = CaptureStore(database: database)
    let lastLaunch = CaptureRunLibrary(captureStore: store)
    let ids = try ["Earlier", "Since"].map { name in
      try #require(lastLaunch.saveCapture(
        metadata: CaptureMetadata(name: name),
        transactions: [makeTransaction()],
        spaceId: Space.defaultID,
      )).id
    }
    _ = try await database.write { db in try DeletedCaptureRuns.remove(ids[0], db: db) }

    let library = CaptureRunLibrary(captureStore: store)
    _ = try await database.write { db in try DeletedCaptureRuns.remove(ids[1], db: db) }
    await library.purgeEarlierDeletions()
    #expect(try store.deletedRunIDs() == [ids[1]])
  }

  @Test
  func `sessions deleted before the launch are dropped one by one`() async throws {
    let database = try LensDatabase.makeTemporary()
    SpaceStore(database: database).ensureDefaultSpace()
    let lastLaunch = CaptureRunLibrary(captureStore: CaptureStore(database: database))
    let ids = try ["First", "Second"].map { name in
      try #require(lastLaunch.saveCapture(
        metadata: CaptureMetadata(name: name),
        transactions: [makeTransaction()],
        spaceId: Space.defaultID,
      )).id
    }
    try await database.write { db in
      for id in ids {
        _ = try DeletedCaptureRuns.remove(id, db: db)
      }
    }

    let writes = LockIsolated<[[UUID]]>([])
    let route = StoreRoute()
    route.set { command in
      if case let .capturePurgeDeletedRuns(ids) = command {
        writes.withValue { $0.append(ids) }
      }
      return .done
    }
    let library = CaptureRunLibrary(captureStore: CaptureStore(database: database, route: route))
    await library.purgeEarlierDeletions()
    #expect(Set(writes.value) == Set(ids.map { [$0] }))
    #expect(writes.value.count == 2)
  }

  @Test
  func `reopening loads no bodies until a transaction is hydrated`() throws {
    let (library, _) = try makeLibrary()
    let live = try makeTransaction()
    live.responseBody = Data(#"{"ok":true}"#.utf8)
    live.statusCode = 200
    let run = try #require(library.saveCapture(
      metadata: CaptureMetadata(name: "Lazy"),
      transactions: [live],
      spaceId: Space.defaultID,
    ))

    library.openRun(run)
    let snapshot = try #require(library.snapshotTransactions.first)
    #expect(snapshot.requestBody == nil)
    #expect(snapshot.responseBody == nil)

    library.hydrate(transactionId: snapshot.id)
    #expect(snapshot.requestBody == Data("hello".utf8))
    #expect(snapshot.responseBody == Data(#"{"ok":true}"#.utf8))
  }
}
