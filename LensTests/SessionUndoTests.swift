import AppFeature
import ComposableArchitecture
import Foundation
import LensDatabase
import LensFoundation
import LensPersistence
import SessionsFeature
import SQLiteData
import Testing
import WorkspaceStoreClient
@testable import Lens
@testable import ProxyEngine
@testable import ToastUI

@MainActor
@Suite(.serialized)
struct SessionUndoTests {
  private let undoManager: UndoManager = .init()
  private let writesOnMain: LockIsolated<[Bool]> = .init([])

  private func makeAppState() throws -> (AppState, CaptureRunSummary) {
    let persistence = try PersistenceManager(database: LensDatabase.makeTemporary())
    persistence.ensureDefaultSpace()
    let writer = WorkspaceStoreClient.writing(to: persistence.database)
    let appState = withDependencies { [writesOnMain] in
      $0.defaultDatabase = persistence.database
      $0.defaultAppStorage = .inMemory
      $0[WorkspaceStoreClient.self] = WorkspaceStoreClient { change in
        writesOnMain.withValue { $0.append(isMainThread()) }
        return try await writer.write(change)
      }
      $0.date.now = Date()
    } operation: {
      AppState(persistence: persistence)
    }
    try appState.captureRunLibrary.saveCapture(
      metadata: CaptureMetadata(name: "Checkout"),
      transactions: [transaction()],
      spaceId: Space.defaultID,
    )
    let run = try #require(appState.captureRunLibrary.runs(forSpace: Space.defaultID).first)
    appState.appStore.send(.sessions(.spacesChanged([Space.defaultID: SessionSpace(name: "Default", access: .personal)])))
    appState.sessionsUndo.scopeChanged(to: Space.defaultID)
    appState.sessionsUndo.pageShown(UUID(), undoManager: undoManager)
    appState.openSession(run)
    return (appState, run)
  }

  private func transaction() throws -> HttpTransaction {
    try HttpTransaction(
      sequenceNumber: 1,
      method: "POST",
      url: #require(URL(string: "https://api.example.com/orders")),
      host: "api.example.com",
      requestHeaders: [],
      requestBody: Data("hello".utf8),
      requestSize: 5,
      isHTTPS: true,
      clientAddress: "127.0.0.1",
    )
  }

  private func wait(until isDone: () throws -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(10)
    while try !isDone(), ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(5))
    }
    try #require(try isDone())
  }

  private var toast: Toast? {
    ToastCenter.shared.queue.toasts.last { $0.topic == .changedSessions }
  }

  @Test
  func `a deleted session closes, comes back whole with ⌘Z, and Redo deletes it again`() async throws {
    let (appState, run) = try makeAppState()
    let library = appState.captureRunLibrary
    let loading = appState.appStore.send(.sessions(.task))
    defer { loading.cancel() }
    try await wait { appState.appStore.sessions.run(run.id) != nil }
    try #require(library.openedRun?.id == run.id)

    await appState.appStore.send(.sessions(.deleteButtonTapped(run.id))).finish()
    #expect(library.openedRun == nil)
    #expect(library.runs(forSpace: Space.defaultID).isEmpty)
    #expect(undoManager.undoActionName == "Delete Session")
    #expect(toast?.message == "Deleted “Checkout”")
    #expect(toast?.actionTitle == "Undo")

    undoManager.undo()
    try await wait { appState.appStore.sessions.visibleRuns.map(\.id) == [run.id] }
    #expect(appState.appStore.sessions.selectedRunID == run.id)
    #expect(library.openedRun == nil)
    #expect(library.runs(forSpace: Space.defaultID) == [run])
    #expect(try library.loadTransactions(runID: run.id).map(\.requestBody) == [Data("hello".utf8)])

    #expect(toast == nil)
    undoManager.redo()
    try await wait { toast != nil }
    #expect(library.runs(forSpace: Space.defaultID).isEmpty)
    #expect(appState.appStore.sessions.visibleRuns.isEmpty)
    undoManager.undo()
    try await wait { appState.appStore.sessions.visibleRuns.map(\.id) == [run.id] }
    #expect(library.runs(forSpace: Space.defaultID) == [run])
  }

  @Test
  func `Undo and Redo don't hold up the main thread`() async throws {
    let (appState, run) = try makeAppState()
    let loading = appState.appStore.send(.sessions(.task))
    defer { loading.cancel() }
    try await wait { appState.appStore.sessions.run(run.id) != nil }

    await appState.appStore.send(.sessions(.deleteButtonTapped(run.id))).finish()
    undoManager.undo()
    try await wait { appState.appStore.sessions.visibleRuns.map(\.id) == [run.id] }
    undoManager.redo()
    try await wait { toast != nil }
    #expect(writesOnMain.value == [false, false, false])
  }

  @Test
  func `an open session that is archived stays open, also after Undo`() async throws {
    let (appState, run) = try makeAppState()
    let library = appState.captureRunLibrary
    let loading = appState.appStore.send(.sessions(.task))
    defer { loading.cancel() }
    try await wait { appState.appStore.sessions.run(run.id) != nil }

    await appState.appStore.send(.sessions(.archiveButtonTapped(run.id))).finish()
    #expect(library.openedRun?.id == run.id)
    #expect(library.runs(forSpace: Space.defaultID).first?.archivedAt != nil)
    #expect(undoManager.undoActionName == "Archive Session")
    #expect(toast?.message == "Archived “Checkout”")

    undoManager.undo()
    try await wait { library.runs(forSpace: Space.defaultID) == [run] }
    #expect(library.openedRun?.id == run.id)

    try await wait { appState.appStore.sessions.run(run.id)?.archivedAt == nil }
    undoManager.redo()
    try await wait { toast != nil && appState.appStore.sessions.run(run.id)?.archivedAt != nil }
    await appState.appStore.send(.sessions(.archiveButtonTapped(run.id))).finish()
    #expect(undoManager.undoActionName == "Restore Session")
    #expect(toast?.message == "Restored “Checkout”")
    #expect(library.runs(forSpace: Space.defaultID) == [run])
  }

  @Test
  func `a session that someone else deleted stays away, and its Undo is over`() async throws {
    let (appState, run) = try makeAppState()
    let loading = appState.appStore.send(.sessions(.task))
    defer { loading.cancel() }
    try await wait { appState.appStore.sessions.run(run.id) != nil }
    await appState.appStore.send(.sessions(.archiveButtonTapped(run.id))).finish()
    try CaptureStore(database: #require(appState.persistence).database).deleteRun(id: run.id)

    undoManager.undo()
    try await Task.sleep(for: .milliseconds(200))
    #expect(!undoManager.canUndo)
    #expect(appState.captureRunLibrary.runs(forSpace: Space.defaultID).isEmpty)
    #expect(appState.appStore.sessions.alert == nil)
  }
}

private nonisolated func isMainThread() -> Bool {
  Thread.isMainThread
}
