import Foundation
import LensDatabase
import LensFoundation
import LensPersistence
import SQLiteData
import Testing
import ThemeUI
@testable import Lens

@MainActor
struct SpaceThemeOwnershipTests {
  @Test
  func `sync restoring the destination before the selection observer preserves both stored themes`() throws {
    let fixture = try Fixture()
    let baseline = fixture.theme.spaceSnapshot
    fixture.app.switchSpace(to: fixture.secondID)

    fixture.app.reloadWorkspaceAfterSync()
    fixture.theme.reconcileSpaceThemeAfterSync(
      fixture.secondID,
      snapshot: fixture.app.theme(for: fixture.secondID),
      baseline: baseline,
      canPersist: true,
      persist: fixture.app.storeTheme,
    )
    fixture.select(fixture.secondID)
    fixture.select(fixture.secondID)

    #expect(try fixture.stored(Space.defaultID) == fixture.firstTheme)
    #expect(try fixture.stored(fixture.secondID) == fixture.secondTheme)
    #expect(fixture.theme.snapshot() == fixture.secondTheme)
  }

  @Test
  func `a flush after selection changes still writes to the displayed owner`() throws {
    let fixture = try Fixture()
    fixture.theme.setAccent(hex: "#AB3456")
    let edited = fixture.theme.snapshot()
    fixture.app.switchSpace(to: fixture.secondID)

    fixture.theme.persistSpaceTheme(using: fixture.app.storeTheme)
    #expect(try fixture.stored(Space.defaultID) == edited)
    #expect(try fixture.stored(fixture.secondID) == fixture.secondTheme)
    fixture.select(fixture.secondID)
    #expect(fixture.theme.snapshot() == fixture.secondTheme)
  }

  @Test
  func `rapid switches and stale debounces cannot replace a newer theme`() throws {
    let fixture = try Fixture()
    let oldCapture = try #require(fixture.theme.spaceSnapshot)
    fixture.app.switchSpace(to: fixture.secondID)
    fixture.select(fixture.secondID)
    fixture.app.switchSpace(to: Space.defaultID)
    fixture.select(Space.defaultID)
    var staleWrites = 0
    fixture.theme.persistSpaceTheme(oldCapture) { _, _ in staleWrites += 1 }
    #expect(staleWrites == 0)

    let beforeEdit = try #require(fixture.theme.spaceSnapshot)
    fixture.theme.setAccent(hex: "#12A678")
    let latest = fixture.theme.snapshot()
    fixture.theme.persistSpaceTheme(beforeEdit, using: fixture.app.storeTheme)
    #expect(try fixture.stored(Space.defaultID) == fixture.firstTheme)
    try fixture.theme.persistSpaceTheme(#require(fixture.theme.spaceSnapshot), using: fixture.app.storeTheme)
    #expect(try fixture.stored(Space.defaultID) == latest)
  }

  @Test
  func `same Space sync accepts remote state only when the local theme has not changed`() throws {
    let fixture = try Fixture()
    let baseline = fixture.theme.spaceSnapshot
    let remote = makeTheme("#1234CD")
    fixture.app.storeTheme(remote, for: Space.defaultID)
    fixture.theme.reconcileSpaceThemeAfterSync(
      Space.defaultID,
      snapshot: remote,
      baseline: baseline,
      canPersist: true,
      persist: fixture.app.storeTheme,
    )
    #expect(fixture.theme.snapshot() == remote)
    try fixture.theme.persistSpaceTheme(#require(baseline), using: fixture.app.storeTheme)
    #expect(try fixture.stored(Space.defaultID) == remote)

    let nextBaseline = fixture.theme.spaceSnapshot
    fixture.theme.setAccent(hex: "#DD6734")
    let editedDuringSync = fixture.theme.snapshot()
    fixture.theme.reconcileSpaceThemeAfterSync(
      Space.defaultID,
      snapshot: fixture.firstTheme,
      baseline: nextBaseline,
      canPersist: true,
      persist: fixture.app.storeTheme,
    )
    #expect(fixture.theme.snapshot() == editedDuringSync)
    #expect(try fixture.stored(Space.defaultID) == editedDuringSync)
  }

  @Test
  func `switching during sync without editing accepts the destinations remote theme`() throws {
    let fixture = try Fixture()
    let baseline = fixture.theme.spaceSnapshot
    fixture.app.switchSpace(to: fixture.secondID)
    fixture.select(fixture.secondID)
    let remote = makeTheme("#1234CD")
    fixture.app.storeTheme(remote, for: fixture.secondID)
    fixture.theme.reconcileSpaceThemeAfterSync(
      fixture.secondID,
      snapshot: remote,
      baseline: baseline,
      canPersist: true,
      persist: fixture.app.storeTheme,
    )
    #expect(fixture.theme.snapshot() == remote)
    #expect(try fixture.stored(fixture.secondID) == remote)
    #expect(try fixture.stored(Space.defaultID) == fixture.firstTheme)
  }

  @Test
  func `an unsolicited sync keeps pending edits but revoked access restores authoritative state`() throws {
    let fixture = try Fixture()
    fixture.theme.setAccent(hex: "#DD6734")
    let edited = fixture.theme.snapshot()
    fixture.theme.reconcileSpaceThemeAfterSync(
      Space.defaultID,
      snapshot: fixture.firstTheme,
      baseline: nil,
      hasPendingLocalChanges: true,
      canPersist: true,
      persist: fixture.app.storeTheme,
    )
    #expect(fixture.theme.snapshot() == edited)
    #expect(try fixture.stored(Space.defaultID) == edited)

    var writes = 0
    fixture.theme.reconcileSpaceThemeAfterSync(
      Space.defaultID,
      snapshot: fixture.firstTheme,
      baseline: nil,
      hasPendingLocalChanges: true,
      canPersist: false,
      persist: { _, _ in writes += 1 },
    )
    #expect(fixture.theme.snapshot() == fixture.firstTheme)
    #expect(writes == 0)
  }

  @Test
  func `an absent stored theme is not a pending local edit`() {
    let theme = ThemeManager()
    let spaceID = UUID()
    theme.selectSpace(spaceID, snapshot: nil) { _, _ in }
    #expect(!theme.hasPendingSpaceThemeChanges(comparedTo: nil))
    let incoming = makeTheme("#1234CD")
    theme.reconcileSpaceThemeAfterSync(
      spaceID,
      snapshot: incoming,
      baseline: nil,
      hasPendingLocalChanges: theme.hasPendingSpaceThemeChanges(comparedTo: nil),
      canPersist: true,
      persist: { _, _ in Issue.record("Default rendering must not overwrite a new remote theme") },
    )
    #expect(theme.snapshot() == incoming)
  }

  @Test
  func `first binding preserves an onboarding pick while later absent themes reset`() {
    let theme = ThemeManager()
    theme.setAccent(hex: "#45BC89")
    let onboardingPick = theme.snapshot()
    var saved = [UUID: ThemeManager.ThemeSnapshot]()
    theme.selectSpace(Space.defaultID, snapshot: nil) { saved[$1] = $0 }
    #expect(theme.snapshot() == onboardingPick)
    #expect(saved.isEmpty)
    let emptySpace = UUID()
    theme.selectSpace(emptySpace, snapshot: nil) { saved[$1] = $0 }
    #expect(saved[Space.defaultID] == onboardingPick)
    #expect(theme.snapshot().dots.isEmpty)
    #expect(theme.displayedSpaceID == emptySpace)
  }

  @Test
  func `first binding uses a stored theme when one exists`() {
    let theme = ThemeManager()
    theme.setAccent(hex: "#45BC89")
    let stored = makeTheme("#DD6734")
    theme.selectSpace(Space.defaultID, snapshot: stored) { _, _ in
      Issue.record("Initial binding must not write an unowned theme")
    }
    #expect(theme.snapshot() == stored)
  }

  private func makeTheme(_ hex: String) -> ThemeManager.ThemeSnapshot {
    let theme = ThemeManager()
    theme.setAccent(hex: hex)
    return theme.snapshot()
  }

  @MainActor
  private struct Fixture {
    let persistence: PersistenceManager
    let app: AppState
    let theme: ThemeManager = .init()
    let secondID: UUID
    let firstTheme: ThemeManager.ThemeSnapshot
    let secondTheme: ThemeManager.ThemeSnapshot

    init() throws {
      persistence = try PersistenceManager(database: LensDatabase.makeTemporary())
      persistence.ensureDefaultSpace()
      app = AppState(persistence: persistence)
      secondID = app.createSpace(name: "Empty destination").id
      theme.setAccent(hex: "#DEFDEB")
      firstTheme = theme.snapshot()
      secondTheme = ThemeManager().snapshot()
      app.storeTheme(firstTheme, for: Space.defaultID)
      app.storeTheme(secondTheme, for: secondID)
      select(Space.defaultID)
    }

    func select(_ id: UUID) {
      theme.selectSpace(id, snapshot: app.theme(for: id), persist: app.storeTheme)
    }

    func stored(_ id: UUID) throws -> ThemeManager.ThemeSnapshot {
      let data = try #require(persistence.loadSpaceThemes()[id])
      return try JSONDecoder().decode(ThemeManager.ThemeSnapshot.self, from: data)
    }
  }
}
