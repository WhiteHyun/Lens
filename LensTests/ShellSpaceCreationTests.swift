import ComposableArchitecture
import Foundation
import LensCoreKit
import LensDatabase
import LensFoundation
import LensPersistence
import SpaceAccessClient
import SQLiteData
import StructuredQueries
import Testing
import ThemeUI
@testable import Lens

@MainActor
struct ShellSpaceCreationTests {
  @Test
  func `draft validates names without touching the live theme or spaces`() {
    let appState = AppState()
    let theme = ThemeManager()
    let initialTheme = theme.snapshot()
    let initialAppearance = theme.appearance
    let draft = ShellSpaceCreationDraft(sourceSpaceID: appState.activeSpaceId, appearance: .auto)
    draft.name = "  \n "
    #expect(!draft.beginSubmission(existingNames: ["Default"]))
    draft.name = "  default  "
    #expect(!draft.beginSubmission(existingNames: ["Default"]))
    draft.name = "  Research  "
    draft.theme.noise = 0.8
    draft.appearance = .dark
    #expect(draft.beginSubmission(existingNames: ["Default"]))
    #expect(!draft.beginSubmission(existingNames: ["Default"]))
    #expect(draft.trimmedName == "Research")
    #expect(appState.spaces.count == 1)
    #expect(theme.snapshot() == initialTheme)
    #expect(theme.appearance == initialAppearance)
  }

  @Test
  func `failed submission retains editable draft and ignores duplicate completion`() {
    let draft = ShellSpaceCreationDraft(sourceSpaceID: Space.defaultID, appearance: .auto)
    draft.name = "Research"
    #expect(draft.beginSubmission(existingNames: []))
    draft.submissionFailed("disk unavailable")
    #expect(draft.phase == .editing)
    #expect(draft.name == "Research")
    #expect(draft.failureMessage == "disk unavailable")
    #expect(!draft.finishSubmission())
    #expect(draft.beginSubmission(existingNames: []))
    #expect(draft.finishSubmission())
    #expect(!draft.finishSubmission())
  }

  @Test
  func `atomic creation persists metadata theme and private order before publication`() throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    let appState = AppState(persistence: persistence)
    let draft = ShellSpaceCreationDraft(sourceSpaceID: Space.defaultID, appearance: .auto)
    draft.theme.noise = 0.5
    let committed = try #require(appState.createSpaceIfCommitted(id: draft.id, name: "Research", themeSnapshot: draft.theme))
    #expect(appState.activeSpaceId == Space.defaultID)
    #expect(persistence.loadSpaces().last?.id == committed.id)
    #expect(appState.theme(for: committed.id) == draft.theme)
    #expect(try JSONDecoder().decode(
      ThemeManager.ThemeSnapshot.self,
      from: #require(persistence.loadSpaceThemes()[committed.id]),
    ) == draft.theme)
    #expect(appState.createSpaceIfCommitted(id: draft.id, name: "Again", themeSnapshot: draft.theme) == nil)
    #expect(persistence.loadSpaces().count == 2)
  }

  @Test
  func `theme insert failure rolls back metadata preferences and provenance`() throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    try database.write { db in
      try #sql("""
        CREATE TRIGGER "reject_new_space_theme" BEFORE INSERT ON "spaceThemeRecords"
        BEGIN SELECT RAISE(ABORT, 'injected theme failure'); END;
        """).execute(db)
    }
    let appState = AppState(persistence: persistence)
    let draft = ShellSpaceCreationDraft(sourceSpaceID: Space.defaultID, appearance: .auto)
    #expect(appState.createSpaceIfCommitted(id: draft.id, name: "Unsaved", themeSnapshot: draft.theme) == nil)
    #expect(persistence.loadSpaces().map(\.id) == [Space.defaultID])
    #expect(persistence.loadSpaceThemes()[draft.id] == nil)
    #expect(appState.activeSpaceId == Space.defaultID)
    #expect(appState.workspaceMutationNotice != nil)
    try database.read { db in
      let preference = try SpacePreferenceRecord.find(draft.id).fetchOne(db)
      let provenance = try LocalSpaceProvenanceRecord.find(draft.id).fetchOne(db)
      #expect(preference == nil)
      #expect(provenance == nil)
    }
  }

  @Test
  func `failure reload cannot mistake an existing space for the committed draft`() throws {
    let persistence = try PersistenceManager(database: LensDatabase.makeTemporary())
    persistence.ensureDefaultSpace()
    let existing = Space(name: "Existing", sortOrder: 1)
    persistence.saveSpace(existing)
    let appState = AppState(persistence: persistence)
    let draft = ShellSpaceCreationDraft(sourceSpaceID: Space.defaultID, appearance: .auto)

    let result = appState.createSpaceIfCommitted(id: existing.id, name: "Draft", themeSnapshot: draft.theme)

    #expect(result == nil)
    #expect(appState.spaces.first { $0.id == existing.id }?.name == "Existing")
    #expect(appState.workspaceMutationNotice != nil)
    #expect(persistence.loadSpaceThemes()[existing.id] == nil)
  }

  @Test
  func `page previews keep per space badges without changing live runtime`() throws {
    let persistence = try PersistenceManager(database: LensDatabase.makeTemporary())
    persistence.ensureDefaultSpace()
    let appState = AppState(persistence: persistence)
    let other = appState.createSpace(name: "Destination", colorHex: "ff0000")
    appState.toggleMute(host: "active.example")
    try persistence.persistMutedHosts(["destination.example"], forSpace: other.id)
    try persistence.captureStore.saveRun(CaptureRunRecord(spaceId: other.id, name: "Saved"))
    try persistence.captureStore.saveRun(CaptureRunRecord(spaceId: other.id, name: "Archived", archivedAt: Date()))

    let pages = appState.shellSpacePageSnapshots()

    #expect(pages[Space.defaultID]?.mutedHosts == ["active.example"])
    #expect(pages[Space.defaultID]?.sessionCount == 0)
    #expect(pages[other.id]?.mutedHosts == ["destination.example"])
    #expect(pages[other.id]?.sessionCount == 1)
    #expect(pages[other.id]?.accentHex == "ff0000")
    #expect(appState.activeSpaceId == Space.defaultID)
    #expect(appState.mutedHosts == ["active.example"])
    appState.toggleMute(host: "later.example")
    #expect(pages[Space.defaultID]?.mutedHosts == ["active.example"])
  }

  @Test
  func `newly created space respects recording confirmation and cancellation`() async throws {
    let persistence = try PersistenceManager(database: LensDatabase.makeTemporary())
    persistence.ensureDefaultSpace()
    let appState = AppState(persistence: persistence)
    let draft = ShellSpaceCreationDraft(sourceSpaceID: Space.defaultID, appearance: .auto)
    let space = try #require(appState.createSpaceIfCommitted(id: draft.id, name: "Destination", themeSnapshot: draft.theme))
    appState.startRecording(CaptureMetadata(name: "Source capture"))
    #expect(appState.captureRecorder.isRecording)
    appState.requestSpaceSwitch(to: space.id)
    #expect(appState.pendingSpaceSwitch == space.id)
    #expect(appState.activeSpaceId == Space.defaultID)
    appState.cancelPendingSpaceSwitch()
    #expect(appState.captureRecorder.isRecording)
    #expect(appState.activeSpaceId == Space.defaultID)
    await appState.captureRecorder.stop()
    appState.requestSpaceSwitch(to: space.id)
    #expect(appState.activeSpaceId == space.id)
  }

  @Test
  func `account recovery barrier prevents a new shell draft from being committed`() {
    let didWrite = LockIsolated(false)
    var persistence = SpacePersistenceClient.noop
    persistence.createPersonalSpace = { space, _ in didWrite.setValue(true); return space }
    let appState = AppState(
      spaceAccess: SpaceAccessClient(
        access: { _ in .unavailable },
        workspaceMutationsAllowed: { false },
        requestRefresh: { _ in },
      ),
      spacePersistence: persistence,
    )
    let draft = ShellSpaceCreationDraft(sourceSpaceID: Space.defaultID, appearance: .auto)
    #expect(appState.createSpaceIfCommitted(id: draft.id, name: "Blocked", themeSnapshot: draft.theme) == nil)
    #expect(!didWrite.value)
    #expect(appState.spaces.map(\.id) == [Space.defaultID])
  }
}
