import AppShellClient
import ComposableArchitecture
import Foundation
import LensDatabase
import LensFoundation
import ProxyEngine
import SQLiteData
import Testing
import WorkspaceStoreClient
@testable import SessionsFeature

@MainActor
struct SessionsFeatureTests {
  private let now: Date = .init(timeIntervalSinceReferenceDate: 1_000_000)
  private let other: Space = .init(id: UUID(900), name: "Other", sortOrder: 1)

  @Test
  func `the library lists this Space's sessions and every Space's archive`() async throws {
    let database = try LensDatabase.makeTemporary()
    let mine = record(1, name: "Mine")
    let archivedElsewhere = record(2, in: other.id, name: "Archived elsewhere", archivedAt: now)
    let elsewhere = record(3, in: other.id, name: "Elsewhere")
    try await database.write { [other] db in
      try SpaceRecord.insert { SpaceRecord(from: other) }.execute(db)
      try CaptureRunRecord.insert { [mine, archivedElsewhere, elsewhere] }.execute(db)
    }
    let store = makeStore { $0.defaultDatabase = database }

    let task = await store.send(.task)
    await store.receive(\.libraryLoaded) {
      $0.library = .init(
        runs: [CaptureRunSummary(record: mine)],
        archivedEverywhere: [CaptureRunSummary(record: archivedElsewhere)],
      )
    }
    await task.cancel()
  }

  @Test
  func `pinning, archiving and restoring write through and the library follows`() async throws {
    let database = try LensDatabase.makeTemporary()
    let run = record(10, name: "Checkout")
    try await database.write { db in try CaptureRunRecord.insert { run }.execute(db) }
    let store = makeStore(spaces: personal) { $0.defaultDatabase = database }
    var summary = CaptureRunSummary(record: run)

    let task = await store.send(.task)
    await store.receive(\.libraryLoaded) { $0.library.runs = [summary] }
    #expect(store.state.activeRunCount == 1)

    await store.send(.pinButtonTapped(run.id))
    summary.isPinned = true
    await store.receive(\.libraryLoaded) { $0.library.runs = [summary] }

    await store.send(.archiveButtonTapped(run.id))
    summary.archivedAt = now
    await store.receive(\.libraryLoaded) {
      $0.library = .init(runs: [summary], archivedEverywhere: [summary])
    }
    #expect(store.state.activeRunCount == 0)

    await store.send(.archiveButtonTapped(run.id))
    summary.archivedAt = nil
    await store.receive(\.libraryLoaded) { $0.library = .init(runs: [summary]) }
    #expect(store.state.activeRunCount == 1)
    await task.cancel()
  }

  @Test
  func `renaming edits the name in place and writes the trimmed name through`() async throws {
    let database = try LensDatabase.makeTemporary()
    let run = record(11, name: "Capture 2026-11-19 15:43")
    try await database.write { db in try CaptureRunRecord.insert { run }.execute(db) }
    let store = makeStore(spaces: personal) { $0.defaultDatabase = database }
    var summary = CaptureRunSummary(record: run)

    let task = await store.send(.task)
    await store.receive(\.libraryLoaded) { $0.library.runs = [summary] }

    await store.send(.renameButtonTapped(run.id)) {
      $0.selectedRunID = run.id
      $0.nameDraft = "Capture 2026-11-19 15:43"
      $0.renamingRunID = run.id
    }
    await store.send(.binding(.set(\.nameDraft, "  Login on iPhone \n"))) { $0.nameDraft = "  Login on iPhone \n" }
    summary.name = "Login on iPhone"
    await store.send(.renameCommitted) {
      $0.renamingRunID = nil
      $0.library.runs = [summary]
    }
    await store.receive(\.libraryLoaded)
    let saved = try await database.read { db in try CaptureRunRecord.find(run.id).fetchOne(db) }
    #expect(saved?.name == "Login on iPhone")
    await task.cancel()
  }

  @Test
  func `an empty, unchanged or cancelled name keeps the session's name`() async {
    let run = CaptureRunSummary(record: record(12, name: "Checkout"))
    var state = SessionsFeature.State()
    state.library = .init(runs: [run])
    let store = makeStore(state, spaces: personal)

    await store.send(.renameButtonTapped(run.id)) {
      $0.selectedRunID = run.id
      $0.nameDraft = "Checkout"
      $0.renamingRunID = run.id
    }
    await store.send(.binding(.set(\.nameDraft, "   "))) { $0.nameDraft = "   " }
    await store.send(.renameCommitted) { $0.renamingRunID = nil }

    await store.send(.renameButtonTapped(run.id)) {
      $0.nameDraft = "Checkout"
      $0.renamingRunID = run.id
    }
    await store.send(.renameCommitted) { $0.renamingRunID = nil }

    await store.send(.renameButtonTapped(run.id)) { $0.renamingRunID = run.id }
    await store.send(.binding(.set(\.nameDraft, "Discarded"))) { $0.nameDraft = "Discarded" }
    await store.send(.renameCancelled) { $0.renamingRunID = nil }
    #expect(store.state.run(run.id)?.name == "Checkout")
  }

  @Test
  func `selecting another session saves the name being edited`() async throws {
    let database = try LensDatabase.makeTemporary()
    let first = record(13, name: "First")
    let second = record(14, name: "Second")
    try await database.write { db in try CaptureRunRecord.insert { [first, second] }.execute(db) }
    var state = SessionsFeature.State()
    state.library = .init(runs: [first, second].map(CaptureRunSummary.init))
    let store = makeStore(state, spaces: personal) { $0.defaultDatabase = database }

    await store.send(.renameButtonTapped(first.id)) {
      $0.selectedRunID = first.id
      $0.nameDraft = "First"
      $0.renamingRunID = first.id
    }
    await store.send(.binding(.set(\.nameDraft, "Renamed"))) { $0.nameDraft = "Renamed" }
    await store.send(.binding(.set(\.selectedRunID, second.id))) {
      $0.selectedRunID = second.id
      $0.renamingRunID = nil
      $0.library.runs[0].name = "Renamed"
    }
    await store.finish()
    let saved = try await database.read { db in try CaptureRunRecord.find(first.id).fetchOne(db) }
    #expect(saved?.name == "Renamed")
  }

  @Test
  func `a failed rename takes the old name back and says why`() async {
    struct WriteFailed: LocalizedError {
      var errorDescription: String? {
        "The database is read-only."
      }
    }
    let run = CaptureRunSummary(record: record(15, name: "Checkout"))
    var state = SessionsFeature.State()
    state.library = .init(runs: [run])
    let store = makeStore(state, spaces: personal) {
      $0[WorkspaceStoreClient.self].write = { _ in throw WriteFailed() }
    }

    await store.send(.renameButtonTapped(run.id)) {
      $0.selectedRunID = run.id
      $0.nameDraft = "Checkout"
      $0.renamingRunID = run.id
    }
    await store.send(.binding(.set(\.nameDraft, "Payment"))) { $0.nameDraft = "Payment" }
    await store.send(.renameCommitted) {
      $0.renamingRunID = nil
      $0.library.runs[0].name = "Payment"
    }
    await store.receive(\.renameFailed) {
      $0.library.runs[0].name = "Checkout"
      $0.alert = .sessionsFailed("The database is read-only.")
    }

    await store.send(.alert(.dismiss)) { $0.alert = nil }
    var renamed = run
    renamed.name = "Refund"
    await store.send(.libraryLoaded(.init(runs: [renamed]))) { $0.library.runs = [renamed] }
    await store.send(.renameFailed(id: run.id, name: "Payment", previousName: "Checkout", message: "Late.")) {
      $0.alert = .sessionsFailed("Late.")
    }
  }

  @Test
  func `a selection moved by the command bar or an import saves the name being edited`() async throws {
    let database = try LensDatabase.makeTemporary()
    let first = record(18, name: "First")
    let second = record(19, name: "Second")
    try await database.write { db in try CaptureRunRecord.insert { [first, second] }.execute(db) }
    var state = SessionsFeature.State()
    state.library = .init(runs: [first, second].map(CaptureRunSummary.init))
    let store = makeStore(state, spaces: personal) { $0.defaultDatabase = database }

    await store.send(.renameButtonTapped(first.id)) {
      $0.selectedRunID = first.id
      $0.nameDraft = "First"
      $0.renamingRunID = first.id
    }
    await store.send(.binding(.set(\.nameDraft, "Renamed"))) { $0.nameDraft = "Renamed" }
    await store.send(.focusRun(second.id)) {
      $0.selectedRunID = second.id
      $0.revealingRunID = second.id
      $0.renamingRunID = nil
      $0.library.runs[0].name = "Renamed"
    }
    await store.finish()
    let saved = try await database.read { db in try CaptureRunRecord.find(first.id).fetchOne(db) }
    #expect(saved?.name == "Renamed")
  }

  @Test
  func `Edit Details hands a session Lens can change to the app's sheet`() async {
    let edited = LockIsolated<[UUID]>([])
    let mine = CaptureRunSummary(record: record(16, name: "Mine"))
    let readOnly = CaptureRunSummary(record: record(17, in: other.id, name: "Read-only", archivedAt: now))
    var state = SessionsFeature.State()
    state.library = .init(runs: [mine], archivedEverywhere: [readOnly])
    state.spaces = personal.merging([other.id: SessionSpace(name: "Other", access: .viewer)]) { $1 }
    let store = makeStore(state) {
      $0.appShell.editSessionDetails = { run in edited.withValue { $0.append(run.id) } }
    }

    await store.send(.editDetailsButtonTapped(mine.id))
    await store.send(.editDetailsButtonTapped(readOnly.id))
    await store.send(.renameButtonTapped(readOnly.id))
    #expect(edited.value == [mine.id])
  }

  @Test
  func `a session Lens can't change or reach is left alone`() async {
    let readOnly = record(20, name: "Read-only")
    let gone = record(21, in: UUID(999), name: "Space removed")
    let unreachable = record(22, in: other.id, name: "Unavailable")
    var state = SessionsFeature.State()
    state.library = .init(
      runs: [CaptureRunSummary(record: readOnly)],
      archivedEverywhere: [gone, unreachable].map(CaptureRunSummary.init),
    )
    state.spaces = [
      Space.defaultID: SessionSpace(name: "Default", access: .viewer),
      other.id: SessionSpace(name: "Other", access: .unavailable),
    ]
    let store = makeStore(state)

    await store.send(.pinButtonTapped(readOnly.id))
    await store.send(.archiveButtonTapped(readOnly.id))
    await store.send(.deleteButtonTapped(readOnly.id))
    await store.send(.openButtonTapped(gone.id)) { $0.selectedRunID = gone.id }
    await store.send(.openButtonTapped(unreachable.id)) { $0.selectedRunID = unreachable.id }
    #expect(store.state.canOpen(CaptureRunSummary(record: readOnly)))
    #expect(store.state.spaceName(for: CaptureRunSummary(record: gone)) == "Unavailable Space")
  }

  @Test
  func `opening a session hands it to the app, only in the active Space`() async {
    let opened = LockIsolated<[UUID]>([])
    let mine = CaptureRunSummary(record: record(30, name: "Mine"))
    let theirs = CaptureRunSummary(record: record(31, in: other.id, name: "Theirs", archivedAt: now))
    var state = SessionsFeature.State()
    state.library = .init(runs: [mine], archivedEverywhere: [theirs])
    state.spaces = personal.merging([other.id: SessionSpace(name: "Other", access: .personal)]) { $1 }
    let store = makeStore(state) {
      $0.appShell.openSession = { run in opened.withValue { $0.append(run.id) } }
    }

    await store.send(.openButtonTapped(mine.id)) { $0.selectedRunID = mine.id }
    await store.send(.openButtonTapped(theirs.id)) { $0.selectedRunID = theirs.id }
    #expect(opened.value == [mine.id])
  }

  @Test
  func `deleting a session asks nothing, closes its snapshot and offers Undo`() async throws {
    let database = try LensDatabase.makeTemporary()
    let checkout = record(40, name: "Checkout", completedAt: now)
    let login = record(41, name: "Login")
    try await database.write { db in try CaptureRunRecord.insert { [checkout, login] }.execute(db) }
    let deleted = LockIsolated<[UUID]>([])
    let offers = LockIsolated<[SessionChange]>([])
    var state = SessionsFeature.State()
    state.library = .init(runs: [checkout, login].map(CaptureRunSummary.init))
    state.selectedRunID = checkout.id
    let store = makeStore(state, spaces: personal) {
      $0.defaultDatabase = database
      $0.appShell.sessionDeleted = { id in deleted.withValue { $0.append(id) } }
      $0.sessionUndo = SessionUndoClient { change, _ in offers.withValue { $0.append(change) } }
    }

    await store.send(.deleteButtonTapped(checkout.id)) {
      $0.deletedRunIDs = [checkout.id]
      $0.selectedRunID = login.id
    }
    #expect(store.state.visibleRuns.map(\.id) == [login.id])
    #expect(store.state.activeRunCount == 1)
    #expect(store.state.run(checkout.id) == nil)
    await store.finish()

    #expect(deleted.value == [checkout.id])
    let change = SessionChange(.deleted, of: CaptureRunSummary(record: checkout), on: Space.defaultID)
    expectNoDifference(offers.value, [change])
    let left = try await database.read { db in try CaptureRunRecord.fetchAll(db) }
    expectNoDifference(left, [login])

    _ = try await WorkspaceStoreClient.writing(to: database).write(change.undo)
    let restored = try await database.read { db in try CaptureRunRecord.order { $0.name }.fetchAll(db) }
    expectNoDifference(restored, [checkout, login])
  }

  @Test
  func `what Undo brings back is selected where the list shows it`() async {
    let pinned = CaptureRunSummary(record: record(42, name: "Checkout", isPinned: true))
    let login = CaptureRunSummary(record: record(43, name: "Login"))
    let elsewhere = CaptureRunSummary(record: record(44, in: other.id, name: "Elsewhere", archivedAt: now))
    var state = SessionsFeature.State()
    state.library = .init(runs: [pinned, login], archivedEverywhere: [elsewhere])
    state.filter = .pinned
    state.deletedRunIDs = [pinned.id, login.id, elsewhere.id]
    let store = makeStore(state, spaces: personal)

    await store.send(.changeUndone(SessionChange(.deleted, of: pinned, on: Space.defaultID))) {
      $0.deletedRunIDs = [login.id, elsewhere.id]
      $0.selectedRunID = pinned.id
      $0.revealingRunID = pinned.id
    }
    await store.send(.binding(.set(\.searchText, "checkout"))) { $0.searchText = "checkout" }
    await store.send(.changeUndone(SessionChange(.deleted, of: login, on: Space.defaultID))) {
      $0.deletedRunIDs = [elsewhere.id]
      $0.filter = .all
      $0.searchText = ""
      $0.selectedRunID = login.id
      $0.revealingRunID = login.id
    }
    await store.send(.changeUndone(SessionChange(.deleted, of: elsewhere, on: Space.defaultID))) {
      $0.deletedRunIDs = []
      $0.filter = .archived
      $0.showsAllArchivedSpaces = true
      $0.selectedRunID = elsewhere.id
      $0.revealingRunID = elsewhere.id
    }
    #expect(store.state.visibleRuns.map(\.id) == [elsewhere.id])
  }

  @Test
  func `Redo takes it out of the list again`() async {
    let runs = [record(45, name: "Checkout", completedAt: now), record(46, name: "Login")].map(CaptureRunSummary.init)
    var state = SessionsFeature.State()
    state.library = .init(runs: runs)
    state.selectedRunID = runs[0].id
    let store = makeStore(state, spaces: personal)

    await store.send(.changeRedone(SessionChange(.deleted, of: runs[0], on: Space.defaultID))) {
      $0.deletedRunIDs = [runs[0].id]
      $0.selectedRunID = runs[1].id
    }
  }

  @Test
  func `archiving and restoring offer Undo, which puts back the day it was archived`() async throws {
    let database = try LensDatabase.makeTemporary()
    let lastWeek = now.addingTimeInterval(-7 * 86400)
    let active = record(47, name: "Active")
    let archived = record(48, name: "Archived", archivedAt: lastWeek)
    try await database.write { db in try CaptureRunRecord.insert { [active, archived] }.execute(db) }
    let summaries = [active, archived].map(CaptureRunSummary.init)
    let offers = LockIsolated<[SessionChange]>([])
    var state = SessionsFeature.State()
    state.library = .init(runs: summaries)
    let store = makeStore(state, spaces: personal) {
      $0.defaultDatabase = database
      $0.sessionUndo = SessionUndoClient { change, _ in offers.withValue { $0.append(change) } }
    }
    func archivedAt() async throws -> [Date?] {
      try await database.read { db in try CaptureRunRecord.order { $0.name }.fetchAll(db) }.map(\.archivedAt)
    }

    await store.send(.archiveButtonTapped(active.id)).finish()
    await store.send(.archiveButtonTapped(archived.id)).finish()
    expectNoDifference(offers.value, [
      SessionChange(.archived(now), of: summaries[0], on: Space.defaultID),
      SessionChange(.archived(nil), of: summaries[1], on: Space.defaultID),
    ])
    #expect(try await archivedAt() == [now, nil])

    for change in offers.value {
      _ = try await WorkspaceStoreClient.writing(to: database).write(change.undo)
    }
    #expect(try await archivedAt() == [nil, lastWeek])
  }

  @Test
  func `a session that is gone by then offers no Undo`() async throws {
    let gone = CaptureRunSummary(record: record(49, name: "Gone"))
    var state = SessionsFeature.State()
    state.library = .init(runs: [gone])
    let database = try LensDatabase.makeTemporary()
    let store = makeStore(state, spaces: personal) {
      $0.defaultDatabase = database
      $0.appShell.sessionDeleted = { _ in }
      $0.sessionUndo = SessionUndoClient { _, _ in Issue.record("Nothing was changed") }
    }

    await store.send(.archiveButtonTapped(gone.id)).finish()
    await store.send(.deleteButtonTapped(gone.id)) { $0.deletedRunIDs = [gone.id] }
    await store.finish()
  }

  @Test(arguments: [
    (0, 0, 1),
    (2, 2, 1),
    (0, 1, 0),
  ])
  func `the session that comes to the deleted one's place is selected`(selected: Int, deleted: Int, next: Int) async {
    let runs = (0 ..< 3).map { number in
      CaptureRunSummary(record: record(
        400 + number,
        name: "Session",
        completedAt: now.addingTimeInterval(-Double(number)),
      ))
    }
    var state = SessionsFeature.State()
    state.library = .init(runs: runs)
    state.selectedRunID = runs[selected].id
    let store = makeStore(state, spaces: personal) {
      $0[WorkspaceStoreClient.self].write = { _ in .captureRun(found: true) }
      $0.appShell.sessionDeleted = { _ in }
    }
    store.exhaustivity = .off

    await store.send(.archiveButtonTapped(runs[deleted].id)).finish()
    #expect(store.state.selectedRunID == runs[next].id)
    await store.send(.binding(.set(\.selectedRunID, runs[selected].id)))
    await store.send(.deleteButtonTapped(runs[deleted].id)).finish()
    #expect(store.state.selectedRunID == runs[next].id)
  }

  @Test
  func `a name that is being typed is saved before its session goes`() async throws {
    let database = try LensDatabase.makeTemporary()
    let run = record(410, name: "Capture")
    try await database.write { db in try CaptureRunRecord.insert { run }.execute(db) }
    let offers = LockIsolated<[SessionChange]>([])
    var state = SessionsFeature.State()
    state.library = .init(runs: [CaptureRunSummary(record: run)])
    state.selectedRunID = run.id
    state.renamingRunID = run.id
    state.nameDraft = "Checkout"
    let store = makeStore(state, spaces: personal) {
      $0.defaultDatabase = database
      $0.appShell.sessionDeleted = { _ in }
      $0.sessionUndo = SessionUndoClient { change, _ in offers.withValue { $0.append(change) } }
    }

    await store.send(.deleteButtonTapped(run.id)) {
      $0.library.runs[0].name = "Checkout"
      $0.renamingRunID = nil
      $0.selectedRunID = nil
      $0.deletedRunIDs = [run.id]
    }
    await store.finish()
    let change = try #require(offers.value.first)
    #expect(change.run.name == "Checkout")
    _ = try await WorkspaceStoreClient.writing(to: database).write(change.undo)
    let restored = try await database.read { db in try CaptureRunRecord.find(run.id).fetchOne(db) }
    #expect(restored?.name == "Checkout")
  }

  @Test
  func `a delete that fails brings the session back to the list and says why`() async {
    struct WriteFailed: LocalizedError {
      var errorDescription: String? {
        "The database is read-only."
      }
    }
    let run = CaptureRunSummary(record: record(411, name: "Checkout"))
    var state = SessionsFeature.State()
    state.library = .init(runs: [run])
    let store = makeStore(state, spaces: personal) {
      $0[WorkspaceStoreClient.self].write = { _ in throw WriteFailed() }
      $0.sessionUndo = SessionUndoClient { _, _ in Issue.record("Nothing was changed") }
    }

    await store.send(.deleteButtonTapped(run.id)) { $0.deletedRunIDs = [run.id] }
    await store.receive(\.deleteFailed) {
      $0.deletedRunIDs = []
      $0.alert = .sessionsFailed("The database is read-only.")
    }
    #expect(store.state.visibleRuns == [run])
  }

  @Test
  func `a recording and a session too large to keep are asked about, and go for good`() async throws {
    let database = try LensDatabase.makeTemporary()
    let recording = record(412, name: "Recording", completedAt: nil)
    var video = record(413, name: "Video")
    video.storedPayloadByteCount = 200 * 1024 * 1024 + 1
    let records = [recording, video]
    try await database.write { db in try CaptureRunRecord.insert { records }.execute(db) }
    let deleted = LockIsolated<[UUID]>([])
    var state = SessionsFeature.State()
    state.library = .init(runs: records.map(CaptureRunSummary.init))
    let store = makeStore(state, spaces: personal) {
      $0.defaultDatabase = database
      $0.appShell.sessionDeleted = { id in deleted.withValue { $0.append(id) } }
      $0.sessionUndo = SessionUndoClient { _, _ in Issue.record("It can't be brought back") }
    }
    store.exhaustivity = .off

    for run in state.library.runs {
      await store.send(.deleteButtonTapped(run.id)) { $0.alert = .deleteRun(run, digest: nil) }
      #expect(store.state.run(run.id) != nil)
      await store.send(.alert(.presented(.deleteRun(run.id)))).finish()
    }
    #expect(deleted.value == records.map(\.id))
    let (left, kept) = try await database.read { db in
      try (CaptureRunRecord.fetchCount(db), DeletedCaptureRuns.ids(db))
    }
    #expect(left == 0)
    #expect(kept.isEmpty)
  }

  @Test
  func `the delete question names as many requests as the row does`() async {
    var summary = CaptureRunSummary(record: record(414, name: "Video"))
    summary.storedPayloadByteCount = 300 * 1024 * 1024
    let digest = CaptureRunDigest(requestCount: 24, connectionCount: 276)
    var state = SessionsFeature.State()
    state.library = .init(runs: [summary])
    state.digests = [summary.id: digest]
    let store = makeStore(state, spaces: personal)

    await store.send(.deleteButtonTapped(summary.id)) { $0.alert = .deleteRun(summary, digest: digest) }
    let message = store.state.alert?.message.map { String(state: $0) }
    #expect(message == "24 captured requests will be permanently removed. This can't be undone.")
    #expect(SessionFormat.metaLabel(for: summary, digest: digest).contains(SessionFormat.countLabel(of: digest)))
  }

  @Test
  func `importing HAR saves into the active Space and selects the new session`() async {
    let file = URL(fileURLWithPath: "/tmp/checkout.har")
    let imported = LockIsolated<[UUID]>([])
    var state = SessionsFeature.State()
    state.spaces = personal
    state.filter = .pinned
    state.searchText = "old"
    let store = makeStore(state) {
      $0.harImport.importFile = { url, spaceID in
        #expect(url == file)
        imported.withValue { $0.append(spaceID) }
        return HARImportSummary(runID: UUID(60), requestCount: 12, skippedCount: 0)
      }
    }

    await store.send(.importButtonTapped) { $0.isChoosingHAR = true }
    await store.send(.binding(.set(\.isChoosingHAR, false))) { $0.isChoosingHAR = false }
    await store.send(.importFileChosen(file)) { $0.imports = [HARFileImport(file: file, spaceID: Space.defaultID)] }
    #expect(store.state.isImporting)
    await store.receive(\.importFinished) {
      $0.imports = []
      $0.filter = .all
      $0.searchText = ""
      $0.selectedRunID = UUID(60)
      $0.revealingRunID = UUID(60)
    }
    #expect(imported.value == [Space.defaultID])
    #expect(!store.state.isImporting)
  }

  @Test
  func `an import that skips entries or fails says so`() async {
    struct NotHAR: LocalizedError {
      var errorDescription: String? {
        "The file isn't a HAR file."
      }
    }
    var state = SessionsFeature.State()
    state.spaces = personal
    let calls = LockIsolated(0)
    let titles = LockIsolated<[String]>([])
    let store = makeStore(state) {
      $0.appShell.importHadProblems = { title in titles.withValue { $0.append(title) } }
      $0.harImport.importFile = { _, _ in
        calls.withValue { $0 += 1 }
        guard calls.value == 1 else { throw NotHAR() }
        return HARImportSummary(runID: UUID(61), requestCount: 3, skippedCount: 2)
      }
    }
    let summary = HARImportSummary(runID: UUID(61), requestCount: 3, skippedCount: 2)
    let files = ["a.har", "b.json"].map { URL(fileURLWithPath: "/tmp/\($0)") }

    await store.send(.importFileChosen(files[0])) {
      $0.imports = [HARFileImport(file: files[0], spaceID: Space.defaultID)]
    }
    await store.receive(\.importFinished) {
      $0.imports = []
      $0.selectedRunID = UUID(61)
      $0.revealingRunID = UUID(61)
      $0.alert = .importSkipped("a.har: \(summary.skippedMessage)")
    }
    await store.send(.alert(.dismiss)) { $0.alert = nil }

    await store.send(.importFileChosen(files[1])) {
      $0.imports = [HARFileImport(file: files[1], spaceID: Space.defaultID)]
    }
    await store.receive(\.importFailed) {
      $0.imports = []
      $0.alert = .importFailed("b.json: The file isn't a HAR file.")
    }
    await store.finish()
    #expect(titles.value == ["Some Requests Weren’t Imported", "Couldn’t Import HAR"])
  }

  @Test
  func `another Space takes a question about a session with it, and leaves what failed to be read`() async {
    var state = SessionsFeature.State()
    state.alert = .importFailed("a.har: The file isn't a HAR file.")
    let store = makeStore(state)
    await store.send(.activeSpaceChanged(UUID(7))) { $0.spaceId = UUID(7) }
    #expect(store.state.alert == .importFailed("a.har: The file isn't a HAR file."))

    var asking = SessionsFeature.State()
    asking.alert = .deleteRun(CaptureRunSummary(record: record(1, name: "Checkout")), digest: nil)
    let other = makeStore(asking)
    await other.send(.activeSpaceChanged(UUID(7))) {
      $0.spaceId = UUID(7)
      $0.alert = nil
    }
  }

  @Test
  func `a dialog names five of the files that failed, and counts the others`() {
    let problems = (1 ... 7).map { HARImportProblem(line: "\($0).har: Broken", isFailure: true) }
    #expect(HARImportProblem.message(of: Array(problems.prefix(5))).split(separator: "\n").count == 5)
    #expect(HARImportProblem.message(of: problems).hasSuffix("5.har: Broken\n+2 more"))
  }

  @Test
  func `a Team Space takes no sessions, also while it is out of reach`() async {
    let refusals = LockIsolated(0)
    let team = SessionSpace(name: "Squad", access: .editor, keepsSessions: false)
    let store = makeStore(spaces: [Space.defaultID: team]) {
      $0.appShell.importRefused = { refusals.withValue { $0 += 1 } }
    }
    #expect(!store.state.canImport)
    #expect(!store.state.keepsSessions)
    await store.send(.importButtonTapped)
    await store.send(.importFileChosen(URL(fileURLWithPath: "/tmp/a.har")))
    await store.finish()
    #expect(refusals.value == 2)

    let unreachable = [Space.defaultID: SessionSpace(name: "Squad", access: .unavailable, keepsSessions: false)]
    await store.send(.spacesChanged(unreachable)) { $0.spaces = unreachable }
    #expect(store.state.takesImports == false)
  }

  @Test
  func `a read-only Space says that it takes no import`() async {
    let refusals = LockIsolated(0)
    let store = makeStore(spaces: [Space.defaultID: SessionSpace(name: "Shared", access: .viewer)]) {
      $0.appShell.importRefused = { refusals.withValue { $0 += 1 } }
    }

    #expect(!store.state.canImport)
    await store.send(.importButtonTapped)
    await store.finish()
    #expect(refusals.value == 1)
    await store.send(.importFileChosen(URL(fileURLWithPath: "/tmp/a.har")))
    await store.finish()
    #expect(refusals.value == 2)
    #expect(!store.state.isImporting)
  }

  @Test
  func `files opened together go in one after another, and one that fails doesn't hold up the next`() async {
    struct NotHAR: LocalizedError {
      var errorDescription: String? {
        "The file isn't a HAR file."
      }
    }
    let imports = ["a", "b", "c"].map {
      HARFileImport(file: URL(fileURLWithPath: "/tmp/\($0).har"), spaceID: Space.defaultID)
    }
    let read = LockIsolated<[URL]>([])
    let (turns, turn) = AsyncStream.makeStream(of: Void.self)
    let titles = LockIsolated<[String]>([])
    let store = makeStore(spaces: personal) {
      $0.appShell.importHadProblems = { title in titles.withValue { $0.append(title) } }
      $0.harImport.importFile = { url, _ in
        read.withValue { $0.append(url) }
        for await _ in turns {
          break
        }
        guard url != imports[1].file else { throw NotHAR() }
        let skipped = url == imports[2].file ? 2 : 0
        return HARImportSummary(runID: UUID(62 + read.value.count), requestCount: 1, skippedCount: skipped)
      }
    }

    await store.send(.importFileChosen(imports[0].file)) { $0.imports = [imports[0]] }
    await store.send(.importFileChosen(imports[1].file)) { $0.imports = [imports[0], imports[1]] }
    await store.send(.importFileChosen(imports[2].file)) { $0.imports = imports }

    turn.yield()
    await store.receive(\.importFinished) {
      $0.imports = [imports[1], imports[2]]
      $0.selectedRunID = UUID(63)
      $0.revealingRunID = UUID(63)
    }
    turn.yield()
    await store.receive(\.importFailed) {
      $0.imports = [imports[2]]
      $0.importProblems = [HARImportProblem(line: "b.har: The file isn't a HAR file.", isFailure: true)]
    }
    turn.yield()
    await store.receive(\.importFinished) {
      $0.imports = []
      $0.selectedRunID = UUID(65)
      $0.revealingRunID = UUID(65)
      $0.importProblems = []
      let skipped = HARImportSummary(runID: UUID(65), requestCount: 1, skippedCount: 2).skippedMessage
      $0.alert = .importFailed("b.har: The file isn't a HAR file.\nc.har: \(skipped)")
    }
    await store.finish()
    #expect(titles.value == ["Couldn’t Import HAR"])
    expectNoDifference(read.value, imports.map(\.file))
  }

  @Test
  func `a file that comes before its Space is known waits for it`() async {
    let file = URL(fileURLWithPath: "/tmp/checkout.har")
    let unreachable = [Space.defaultID: SessionSpace(name: "Shared", access: .unavailable)]
    let store = makeStore {
      $0.harImport.importFile = { _, _ in HARImportSummary(runID: UUID(66), requestCount: 1, skippedCount: 0) }
    }

    let waiting = HARFileImport(file: file, spaceID: Space.defaultID)
    await store.send(.importFileChosen(file)) { $0.filesAheadOfSpace = [waiting] }
    #expect(store.state.isImporting)
    await store.send(.spacesChanged(unreachable)) { $0.spaces = unreachable }
    await store.send(.spacesChanged(personal)) {
      $0.spaces = personal
      $0.filesAheadOfSpace = []
      $0.imports = [waiting]
    }
    await store.receive(\.importFinished) {
      $0.imports = []
      $0.selectedRunID = UUID(66)
      $0.revealingRunID = UUID(66)
    }
  }

  @Test
  func `a file that has waited is refused by a Space that turns out to be read-only`() async {
    let refusals = LockIsolated(0)
    let file = URL(fileURLWithPath: "/tmp/checkout.har")
    let shared = [Space.defaultID: SessionSpace(name: "Shared", access: .viewer)]
    let store = makeStore {
      $0.appShell.importRefused = { refusals.withValue { $0 += 1 } }
    }

    await store.send(.importFileChosen(file)) {
      $0.filesAheadOfSpace = [HARFileImport(file: file, spaceID: Space.defaultID)]
    }
    await store.send(.spacesChanged(shared)) {
      $0.spaces = shared
      $0.filesAheadOfSpace = []
    }
    await store.finish()
    #expect(refusals.value == 1)
  }

  @Test
  func `a file that waits for a Space that is gone goes into Default, and into no other`() async {
    let file = URL(fileURLWithPath: "/tmp/checkout.har")
    let gone = UUID(901)
    var state = SessionsFeature.State()
    state.spaceId = gone
    state.spaces = personal
    state.spaces[gone] = SessionSpace(name: "Shared", access: .unavailable)
    state.spaces[other.id] = SessionSpace(name: "Other", access: .editor)
    let store = makeStore(state) {
      $0.harImport.importFile = { _, _ in HARImportSummary(runID: UUID(67), requestCount: 1, skippedCount: 0) }
    }

    await store.send(.importFileChosen(file)) {
      $0.filesAheadOfSpace = [HARFileImport(file: file, spaceID: gone)]
    }
    #expect(store.state.isImporting)
    await store.send(.activeSpaceChanged(other.id)) { $0.spaceId = other.id }
    #expect(!store.state.isImporting)
    await store.send(.activeSpaceChanged(Space.defaultID)) {
      $0.spaceId = Space.defaultID
      $0.filesAheadOfSpace = []
      $0.imports = [HARFileImport(file: file, spaceID: Space.defaultID)]
    }
    await store.receive(\.importFinished) {
      $0.imports = []
      $0.selectedRunID = UUID(67)
      $0.revealingRunID = UUID(67)
    }
  }

  @Test
  func `a file is saved to the Space it was opened in, and not selected in another one`() async {
    let file = URL(fileURLWithPath: "/tmp/checkout.har")
    let imported = LockIsolated<[UUID]>([])
    let (turns, turn) = AsyncStream.makeStream(of: Void.self)
    var spaces = personal
    spaces[other.id] = SessionSpace(name: "Other", access: .personal)
    let store = makeStore(spaces: spaces) {
      $0.harImport.importFile = { _, spaceID in
        for await _ in turns {
          break
        }
        imported.withValue { $0.append(spaceID) }
        return HARImportSummary(runID: UUID(68), requestCount: 1, skippedCount: 0)
      }
    }

    await store.send(.importFileChosen(file)) { $0.imports = [HARFileImport(file: file, spaceID: Space.defaultID)] }
    await store.send(.activeSpaceChanged(other.id)) { $0.spaceId = other.id }
    turn.yield()
    await store.receive(\.importFinished) { $0.imports = [] }
    #expect(imported.value == [Space.defaultID])
  }

  @Test
  func `an open panel that fails says so and leaves the files on their way alone`() async {
    var state = SessionsFeature.State()
    state.imports = [HARFileImport(file: URL(fileURLWithPath: "/tmp/checkout.har"), spaceID: Space.defaultID)]
    let store = makeStore(state)

    await store.send(.importPanelFailed("No access")) { $0.alert = .importFailed("No access") }
    #expect(store.state.isImporting)
  }

  @Test
  func `exporting HAR hands the file to the save panel and reports failures`() async {
    struct ReadError: LocalizedError {
      var errorDescription: String? {
        "disk unreadable"
      }
    }
    let saved = CaptureRunSummary(record: record(50, name: "Checkout"))
    let failing = CaptureRunSummary(record: record(51, name: "Broken"))
    let recording = CaptureRunSummary(record: record(52, name: "Recording", completedAt: nil))
    var state = SessionsFeature.State()
    state.library = .init(runs: [saved, failing, recording])
    let store = makeStore(state) {
      $0.harExport.export = { id in
        guard id == saved.id else { throw ReadError() }
        return Data("{}".utf8)
      }
    }
    let file = HARFile(name: "Checkout", data: Data("{}".utf8))

    await store.send(.exportButtonTapped(saved.id))
    await store.receive(\.exportLoaded) { $0.harFile = file }
    await store.send(.exportFinished(failure: nil)) { $0.harFile = nil }

    await store.send(.exportButtonTapped(saved.id))
    await store.receive(\.exportLoaded) { $0.harFile = file }
    await store.send(.exportFinished(failure: "The disk is full.")) {
      $0.harFile = nil
      $0.alert = .exportFailed("Lens couldn't save the HAR file: The disk is full.")
    }
    await store.send(.alert(.dismiss)) { $0.alert = nil }

    await store.send(.exportButtonTapped(failing.id))
    await store.receive(\.exportFailed) {
      $0.alert = .exportFailed("Lens couldn't read the session: disk unreadable")
    }
    await store.send(.exportButtonTapped(recording.id))
  }

  @Test
  func `filters and search narrow the list, and changing the filter clears the selection`() async {
    let today = CaptureRunSummary(record: record(60, name: "Login flow", tags: ["auth"], completedAt: now))
    let old = CaptureRunSummary(record: record(
      61,
      name: "Checkout",
      completedAt: now.addingTimeInterval(-30 * 86400),
      isPinned: true,
    ))
    let archived = CaptureRunSummary(record: record(62, name: "Old", archivedAt: now))
    let archivedElsewhere = CaptureRunSummary(record: record(63, in: other.id, name: "Elsewhere", archivedAt: now))
    var state = SessionsFeature.State()
    state.library = .init(runs: [today, old, archived], archivedEverywhere: [archived, archivedElsewhere])
    state.selectedRunID = today.id
    let store = makeStore(state)

    #expect(store.state.visibleRuns.map(\.id) == [today.id, old.id])
    await store.send(.binding(.set(\.filter, .pinned))) {
      $0.filter = .pinned
      $0.selectedRunID = nil
    }
    #expect(store.state.visibleRuns.map(\.id) == [old.id])
    await store.send(.binding(.set(\.filter, .all))) { $0.filter = .all }

    await store.send(.binding(.set(\.searchText, "AUTH"))) { $0.searchText = "AUTH" }
    #expect(store.state.visibleRuns.map(\.id) == [today.id])

    await store.send(.binding(.set(\.searchText, ""))) { $0.searchText = "" }
    await store.send(.binding(.set(\.filter, .archived))) { $0.filter = .archived }
    #expect(store.state.visibleRuns.map(\.id) == [archived.id])
    await store.send(.binding(.set(\.showsAllArchivedSpaces, true))) { $0.showsAllArchivedSpaces = true }
    #expect(store.state.visibleRuns.map(\.id) == [archived.id, archivedElsewhere.id])
  }

  @Test
  func `a session to show is selected with filters and search cleared, until it is in sight`() async {
    var state = SessionsFeature.State()
    state.filter = .archived
    state.searchText = "login"
    let store = makeStore(state)

    await store.send(.focusRun(UUID(70))) {
      $0.filter = .all
      $0.searchText = ""
      $0.selectedRunID = UUID(70)
      $0.revealingRunID = UUID(70)
    }
    await store.send(.runRevealed(UUID(71)))
    await store.send(.runRevealed(UUID(70))) { $0.revealingRunID = nil }
  }

  @Test
  func `an archived session to show is selected among the archived ones`() async {
    let archived = CaptureRunSummary(record: record(74, name: "Old", archivedAt: now))
    var state = SessionsFeature.State()
    state.library = .init(runs: [CaptureRunSummary(record: record(75, name: "Mine")), archived])
    let store = makeStore(state)

    await store.send(.focusRun(archived.id)) {
      $0.filter = .archived
      $0.selectedRunID = archived.id
      $0.revealingRunID = archived.id
    }
    #expect(store.state.visibleRuns.map(\.id) == [archived.id])
  }

  @Test
  func `picking another session ends the wait for the one to show`() async {
    let store = makeStore()

    await store.send(.focusRun(UUID(72))) {
      $0.selectedRunID = UUID(72)
      $0.revealingRunID = UUID(72)
    }
    await store.send(.binding(.set(\.selectedRunID, UUID(73)))) {
      $0.selectedRunID = UUID(73)
      $0.revealingRunID = nil
    }
  }

  @Test
  func `switching Space starts over with that Space's sessions`() async {
    var state = SessionsFeature.State()
    state.library = .init(runs: [CaptureRunSummary(record: record(80, name: "Mine"))])
    state.selectedRunID = UUID(80)
    state.showsAllArchivedSpaces = true
    state.digests = [UUID(80): CaptureRunDigest(requestCount: 1)]
    let store = makeStore(state)

    await store.send(.activeSpaceChanged(other.id)) {
      $0.spaceId = other.id
      $0.library = .init()
      $0.selectedRunID = nil
      $0.showsAllArchivedSpaces = false
    }
  }

  @Test
  func `Save Current Capture opens the app's sheet only with live traffic`() async {
    let saves = LockIsolated(0)
    let store = makeStore {
      $0.appShell.saveCapture = { saves.withValue { $0 += 1 } }
    }

    await store.send(.saveCaptureButtonTapped)
    await store.send(.liveCaptureChanged(true)) { $0.hasLiveCapture = true }
    await store.send(.saveCaptureButtonTapped)
    #expect(saves.value == 1)
  }

  @Test
  func `recent environments are distinct and most recent first`() {
    var state = SessionsFeature.State()
    state.library = .init(runs: [
      CaptureRunSummary(record: record(90, name: "a", environment: "staging")),
      CaptureRunSummary(record: record(91, name: "b", environment: " prod ")),
      CaptureRunSummary(record: record(92, name: "c", environment: "staging")),
      CaptureRunSummary(record: record(93, name: "d", environment: "")),
    ])
    #expect(state.recentEnvironments == ["staging", "prod"])
  }

  @Test
  func `archive retention label rounds partial days and handles expired sessions`() {
    let archivedAt = Date(timeIntervalSinceReferenceDate: 0)
    #expect(SessionFormat.retentionLabel(archivedAt: archivedAt, now: archivedAt) == "30 days left")
    #expect(SessionFormat.retentionLabel(archivedAt: archivedAt, now: archivedAt.addingTimeInterval(29.5 * 86400))
      == "1 day left")
    #expect(SessionFormat.retentionLabel(archivedAt: archivedAt, now: archivedAt.addingTimeInterval(30 * 86400))
      == "Removed soon")
  }

  @Test
  func `the sessions are read once the list is on screen, and found by their hosts`() async throws {
    let database = try LensDatabase.makeTemporary()
    let checkout = record(100, name: "Checkout", completedAt: now)
    let login = record(101, name: "Login")
    let recording = record(102, name: "Recording", completedAt: nil)
    let requests = try [
      request(1, in: checkout, host: "api.shop.example"),
      request(2, in: checkout, host: "api.shop.example", status: 500),
      request(3, in: checkout, host: "cdn.shop.example"),
      request(1, in: login, host: "auth.example"),
    ]
    try await database.write { db in
      try CaptureRunRecord.insert { [checkout, login, recording] }.execute(db)
      try HttpTransactionRecord.insert { requests }.execute(db)
    }
    let store = makeStore { $0.defaultDatabase = database }
    let library = SessionsRequest.Value(runs: [recording, checkout, login].map(CaptureRunSummary.init(record:)))

    await store.send(.libraryLoaded(library)) { $0.library = library }

    await store.send(.listAppeared) {
      $0.hasShownList = true
      $0.digestsUnderway = [checkout.id, login.id]
    }
    await store.send(.listAppeared)
    await store.receive(\.digestsRead) {
      $0.digestsUnderway = []
      $0.digests = [
        checkout.id: CaptureRunDigest(
          hosts: ["api.shop.example", "cdn.shop.example"],
          requestCount: 3,
          failedCount: 1,
          sender: .client(TrafficClient(id: .unknown, requestCount: 3)),
        ),
        login.id: CaptureRunDigest(
          hosts: ["auth.example"],
          requestCount: 1,
          sender: .client(TrafficClient(id: .unknown, requestCount: 1)),
        ),
      ]
    }

    await store.send(.binding(.set(\.searchText, "CDN.shop"))) { $0.searchText = "CDN.shop" }
    #expect(store.state.visibleRuns.map(\.id) == [checkout.id])

    let saved = CaptureRunSummary(record: record(102, name: "Recording", completedAt: now))
    let later = SessionsRequest.Value(runs: [saved] + library.runs.dropFirst())
    await store.send(.libraryLoaded(later)) {
      $0.library = later
      $0.digestsUnderway = [saved.id]
    }
    await store.receive(\.digestsRead) {
      $0.digestsUnderway = []
      $0.digests[saved.id] = CaptureRunDigest()
    }
  }

  @Test
  func `sessions that were still being read as the window closed are read when it is back`() async throws {
    let database = try LensDatabase.makeTemporary()
    let login = record(120, name: "Login")
    try await database.write { db in try CaptureRunRecord.insert { login }.execute(db) }
    var state = SessionsFeature.State()
    state.library = .init(runs: [CaptureRunSummary(record: login)])
    state.hasShownList = true
    state.digestsUnderway = [login.id]
    let store = makeStore(state) { $0.defaultDatabase = database }

    let task = await store.send(.task) { $0.digestsUnderway = [] }
    await store.receive(\.libraryLoaded) { $0.digestsUnderway = [login.id] }
    await store.receive(\.digestsRead) {
      $0.digestsUnderway = []
      $0.digests[login.id] = CaptureRunDigest()
    }
    await task.cancel()
  }

  @Test
  func `a session that is deleted before it was read isn't an empty one after Undo`() async throws {
    let database = try LensDatabase.makeTemporary()
    let checkout = record(121, name: "Checkout")
    let requests = try [request(1, in: checkout, host: "api.shop.example")]
    try await database.write { db in
      try CaptureRunRecord.insert { checkout }.execute(db)
      try HttpTransactionRecord.insert { requests }.execute(db)
      _ = try DeletedCaptureRuns.remove(checkout.id, db: db)
    }
    let run = CaptureRunSummary(record: checkout)
    var state = SessionsFeature.State()
    state.library = .init(runs: [run])
    state.deletedRunIDs = [run.id]
    let store = makeStore(state) { $0.defaultDatabase = database }

    await store.send(.listAppeared) {
      $0.hasShownList = true
      $0.digestsUnderway = [run.id]
    }
    await store.receive(\.digestsRead) { $0.digestsUnderway = [] }

    _ = try await database.write { db in try DeletedCaptureRuns.restore(checkout.id, db: db) }
    await store.send(.changeUndone(SessionChange(.deleted, of: run, on: Space.defaultID))) {
      $0.deletedRunIDs = []
      $0.selectedRunID = run.id
      $0.revealingRunID = run.id
      $0.digestsUnderway = [run.id]
    }
    await store.receive(\.digestsRead) {
      $0.digestsUnderway = []
      $0.digests[run.id] = CaptureRunDigest(
        hosts: ["api.shop.example"],
        requestCount: 1,
        sender: .client(TrafficClient(id: .unknown, requestCount: 1)),
      )
    }
  }

  @Test
  func `another Space's archived sessions are read once they are listed`() async throws {
    let database = try LensDatabase.makeTemporary()
    let elsewhere = record(110, in: other.id, name: "Elsewhere", archivedAt: now)
    try await database.write { [other] db in
      try SpaceRecord.insert { SpaceRecord(from: other) }.execute(db)
      try CaptureRunRecord.insert { elsewhere }.execute(db)
    }
    var state = SessionsFeature.State()
    state.library = .init(archivedEverywhere: [CaptureRunSummary(record: elsewhere)])
    let store = makeStore(state) { $0.defaultDatabase = database }

    await store.send(.listAppeared) { $0.hasShownList = true }
    await store.send(.binding(.set(\.showsAllArchivedSpaces, true))) {
      $0.showsAllArchivedSpaces = true
      $0.digestsUnderway = [elsewhere.id]
    }
    await store.receive(\.digestsRead) {
      $0.digestsUnderway = []
      $0.digests[elsewhere.id] = CaptureRunDigest()
    }
  }

  @Test
  func `sessions are listed by the day they were saved on`() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(secondsFromGMT: 9 * 3600))
    let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 9)))
    func run(_ number: Int, _ components: DateComponents) throws -> CaptureRunSummary {
      try CaptureRunSummary(record: record(number, name: "", completedAt: #require(calendar.date(from: components))))
    }
    let runs = try [
      run(120, DateComponents(year: 2026, month: 12, day: 28, hour: 8)),
      run(121, DateComponents(year: 2026, month: 12, day: 28, hour: 0)),
      run(122, DateComponents(year: 2026, month: 12, day: 27, hour: 23, minute: 59)),
      run(123, DateComponents(year: 2026, month: 12, day: 22, hour: 12)),
      run(124, DateComponents(year: 2025, month: 12, day: 22, hour: 12)),
    ]

    let days = SessionDay.days(of: runs, calendar: calendar)
    expectNoDifference(days.map { $0.runs.map(\.id) }, [
      [UUID(120), UUID(121)],
      [UUID(122)],
      [UUID(123)],
      [UUID(124)],
    ])
    let locale = Locale(identifier: "en_US")
    expectNoDifference(days.map { $0.title(now: now, calendar: calendar, locale: locale) }, [
      "Today",
      "Yesterday",
      "Tuesday, December 22",
      "Monday, December 22, 2025",
    ])
  }

  @Test
  func `a row says where the requests went and how many there are`() {
    #expect(SessionFormat.hostsLabel([]) == nil)
    #expect(SessionFormat.hostsLabel(["a.example"]) == "a.example")
    #expect(SessionFormat.hostsLabel(["a.example", "b.example", "c.example"]) == "a.example and 2 more")
    #expect(SessionFormat.countLabel(requests: 0, connections: 0) == "0 requests")
    #expect(SessionFormat.countLabel(requests: 1, connections: 9) == "1 request")
    #expect(SessionFormat.countLabel(requests: 0, connections: 1) == "1 connection")
    #expect(SessionFormat.countLabel(requests: 0, connections: 9) == "9 connections")
  }

  private func request(
    _ number: Int,
    in run: CaptureRunRecord,
    host: String,
    status: Int = 200,
  ) throws -> HttpTransactionRecord {
    let transaction = try HttpTransaction(
      sequenceNumber: number,
      startTime: now,
      method: "GET",
      url: #require(URL(string: "https://\(host)/")),
      host: host,
      requestHeaders: [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
      connectionState: .completed,
    )
    transaction.statusCode = status
    return HttpTransactionRecord(from: transaction, captureRunId: run.id)
  }

  private var personal: [UUID: SessionSpace] {
    [Space.defaultID: SessionSpace(name: "Default", access: .personal)]
  }

  private func makeStore(
    _ state: SessionsFeature.State = SessionsFeature.State(),
    spaces: [UUID: SessionSpace]? = nil,
    dependencies: @escaping (inout DependencyValues) -> Void = { _ in },
  ) -> TestStoreOf<SessionsFeature> {
    var state = state
    if let spaces {
      state.spaces = spaces
    }
    return TestStore(initialState: state) {
      SessionsFeature()
    } withDependencies: { [now] in
      $0.date.now = now
      dependencies(&$0)
    }
  }

  private func record(
    _ number: Int,
    in spaceId: UUID = Space.defaultID,
    name: String,
    tags: [String] = [],
    environment: String? = nil,
    completedAt: Date? = Date(timeIntervalSinceReferenceDate: 999_000),
    isPinned: Bool = false,
    archivedAt: Date? = nil,
  ) -> CaptureRunRecord {
    CaptureRunRecord(
      id: UUID(number),
      spaceId: spaceId,
      name: name,
      startedAt: Date(timeIntervalSinceReferenceDate: 998_000),
      completedAt: completedAt,
      isPinned: isPinned,
      tags: tags,
      environment: environment,
      archivedAt: archivedAt,
    )
  }
}
