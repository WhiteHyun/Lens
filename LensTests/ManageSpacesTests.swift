import CloudKit
import CustomDump
import Dependencies
import Foundation
import LensCoreKit
import LensDatabase
import LensFoundation
import LensPersistence
import LensSync
import SpaceAccessClient
import SpaceManagementClient
import SQLiteData
import StructuredQueries
import Testing
import ThemeUI
@testable import Lens
@testable import ProxyEngine

@MainActor
struct ManageSpacesTests {
  private func makeManager() throws -> PersistenceManager {
    try PersistenceManager(database: LensDatabase.makeTemporary())
  }

  @Test
  func `role chrome routes every access state without widening mutations`() {
    let accesses: [SpaceAccess] = [
      .personal,
      .owner,
      .editor,
      .viewer,
      .unavailable,
      .setupIncomplete,
    ]

    expectNoDifference(
      accesses.map { RoleChromeSnapshot(SpaceRolePresentation(access: $0)) },
      [
        RoleChromeSnapshot(
          access: .personal,
          showsSharedGlyph: false,
          rolePillLabel: nil,
          sharingAction: .share,
          sharingActionLabel: "Share with iCloud…",
          sharingActionSymbol: "icloud",
          canEditIdentity: true,
          canDelete: true,
          canReorder: true,
          statusLabel: "Private · synced",
          accessibilityDescription: "Personal Space",
        ),
        RoleChromeSnapshot(
          access: .owner,
          showsSharedGlyph: true,
          rolePillLabel: "Owner",
          sharingAction: .manage,
          sharingActionLabel: "Manage Sharing…",
          sharingActionSymbol: "person.2",
          canEditIdentity: true,
          canDelete: false,
          canReorder: true,
          statusLabel: "Shared · Owner",
          accessibilityDescription: "Shared Space, Owner",
        ),
        RoleChromeSnapshot(
          access: .editor,
          showsSharedGlyph: true,
          rolePillLabel: "Editor",
          sharingAction: .details,
          sharingActionLabel: "Shared Space Details…",
          sharingActionSymbol: "person.2",
          canEditIdentity: true,
          canDelete: false,
          canReorder: true,
          statusLabel: "Shared · Editor",
          accessibilityDescription: "Shared Space, Editor",
        ),
        RoleChromeSnapshot(
          access: .viewer,
          showsSharedGlyph: true,
          rolePillLabel: "Viewer",
          sharingAction: .details,
          sharingActionLabel: "Shared Space Details…",
          sharingActionSymbol: "person.2",
          canEditIdentity: false,
          canDelete: false,
          canReorder: true,
          statusLabel: "Shared · Viewer · Read only",
          accessibilityDescription: "Shared Space, Viewer, read only",
        ),
        RoleChromeSnapshot(
          access: .unavailable,
          showsSharedGlyph: true,
          rolePillLabel: "Unavailable",
          sharingAction: nil,
          sharingActionLabel: nil,
          sharingActionSymbol: nil,
          canEditIdentity: false,
          canDelete: false,
          canReorder: true,
          statusLabel: "Shared · Access unavailable",
          accessibilityDescription: "Shared Space, access unavailable",
        ),
        RoleChromeSnapshot(
          access: .setupIncomplete,
          showsSharedGlyph: true,
          rolePillLabel: "Setup incomplete",
          sharingAction: .retry,
          sharingActionLabel: "Retry Share Setup…",
          sharingActionSymbol: "arrow.clockwise",
          canEditIdentity: true,
          canDelete: false,
          canReorder: true,
          statusLabel: "Shared · Setup incomplete",
          accessibilityDescription: "Shared Space, share setup incomplete",
        ),
      ],
    )
  }

  @Test
  func `default space cannot be deleted even while another space is active`() throws {
    let persistence = try makeManager()
    persistence.ensureDefaultSpace()
    let appState = AppState(persistence: persistence)
    let other = appState.createSpace(name: "Work").id
    appState.switchSpace(to: other)

    appState.deleteSpace(Space.defaultID)

    #expect(appState.spaces.map(\.id) == [Space.defaultID, other])
    #expect(persistence.loadSpaces().map(\.id) == [Space.defaultID, other])
    #expect(appState.activeSpaceId == other)
  }

  @Test
  func `deleting a space cascades its rules and saved sessions, leaving default untouched`() throws {
    let persistence = try makeManager()
    persistence.ensureDefaultSpace()
    let appState = AppState(persistence: persistence)
    let doomed = appState.createSpace(name: "Doomed").id

    persistence.saveBreakpointRules([BreakpointRule(name: "B")], forSpace: doomed)
    persistence.saveMapLocalRules([MapLocalRule(name: "M", localPath: "/tmp/m.json")], forSpace: doomed)
    persistence.saveRewriteRules([RewriteRule(name: "W")], forSpace: doomed)
    try persistence.captureStore.saveRun(CaptureRunRecord(spaceId: doomed, name: "Doomed Run"))
    persistence.saveBreakpointRules([BreakpointRule(name: "KeepB")], forSpace: Space.defaultID)
    try persistence.captureStore.saveRun(CaptureRunRecord(spaceId: Space.defaultID, name: "Keep Run"))

    appState.deleteSpace(doomed)

    #expect(persistence.loadBreakpointRules(forSpace: doomed).isEmpty)
    #expect(persistence.loadMapLocalRules(forSpace: doomed).isEmpty)
    #expect(persistence.loadRewriteRules(forSpace: doomed).isEmpty)
    #expect(try persistence.captureStore.loadRuns(forSpace: doomed).isEmpty)
    #expect(persistence.loadBreakpointRules(forSpace: Space.defaultID).map(\.name) == ["KeepB"])
    #expect(try persistence.captureStore.loadRuns(forSpace: Space.defaultID).map(\.name) == ["Keep Run"])
    #expect(!appState.spaces.contains { $0.id == doomed })
  }

  @Test
  func `what goes with a space is counted by kind, archived sessions too`() async throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    let appState = AppState(persistence: persistence)
    let doomed = appState.createSpace(name: "Doomed").id
    #expect(appState.contents(ofSpace: doomed) == SpaceContents())

    persistence.saveBreakpointRules([BreakpointRule(name: "B")], forSpace: doomed)
    persistence.saveMapLocalRules([MapLocalRule(name: "M", localPath: "/tmp/m.json")], forSpace: doomed)
    persistence.saveRewriteRules([RewriteRule(name: "W1"), RewriteRule(name: "W2")], forSpace: doomed)
    try persistence.persistMutedHosts(["a.example", "b.example"], forSpace: doomed)
    try persistence.captureStore.saveRun(CaptureRunRecord(spaceId: doomed, name: "Saved"))
    try persistence.captureStore.saveRun(CaptureRunRecord(spaceId: doomed, name: "Archived", archivedAt: Date()))
    persistence.saveRewriteRules([RewriteRule(name: "Keep")], forSpace: Space.defaultID)
    try persistence.captureStore.saveRun(CaptureRunRecord(spaceId: Space.defaultID, name: "Keep"))
    try await database.write { db in
      for (space, count) in [(doomed, 3), (Space.defaultID, 1)] {
        let collection = SavedRequestCollection(
          id: UUID(),
          spaceId: space,
          name: "Orders",
          sortOrder: 0,
          createdAtTimeInterval: 0,
        )
        try SavedRequestCollection.insert { collection }.execute(db)
        for index in 0 ..< count {
          try SavedRequest.insert {
            SavedRequest(
              id: UUID(),
              collectionId: collection.id,
              name: "Request \(index)",
              method: "GET",
              urlString: "https://example.com",
              headersData: Data(),
              bodyData: nil,
              sortOrder: index,
              createdAtTimeInterval: 0,
            )
          }
          .execute(db)
        }
      }
    }

    #expect(appState.contents(ofSpace: doomed) == SpaceContents(savedSessions: 2, savedRequests: 3, rules: 4, mutedHosts: 2))
  }

  @Test
  func `the active space's muted hosts are counted before they are written`() throws {
    let persistence = try makeManager()
    persistence.ensureDefaultSpace()
    let appState = AppState(persistence: persistence)
    let work = appState.createSpace(name: "Work").id
    appState.switchSpace(to: work)

    appState.toggleMute(host: "a.example")

    #expect(appState.contents(ofSpace: work) == SpaceContents(mutedHosts: 1))
  }

  @Test
  func `deleting an owned synced personal space does not require local provenance`() async throws {
    let database = try LensDatabase.makeTemporary()
    let syncManager = PersonalSyncManager()
    let syncEngine = try withDependencies {
      $0.context = .test
    } operation: {
      try PersonalSyncEngine.make(database: database, delegate: syncManager)
    }
    syncManager.attach(syncEngine: syncEngine, database: database)
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    let owned = Space(name: "Synced on another Mac", sortOrder: 1)
    persistence.saveSpace(owned)
    let root = SpaceRecord(from: owned)

    try await database.write { db in
      try LocalSpaceProvenanceRecord.find(owned.id).delete().execute(db)
      try #sql("""
        UPDATE sqlitedata_icloud.sqlitedata_icloud_metadata
        SET "ownerName" = \(bind: CKCurrentUserDefaultName),
            "zoneName" = \(bind: PersonalSyncEngine.defaultZoneName)
        WHERE "recordPrimaryKey" = \(bind: owned.id.uuidString.lowercased())
          AND "recordType" = 'spaceRecords'
        """)
      .execute(db)
    }
    let metadata = try await database.read { db in
      try SyncMetadata.find(root.syncMetadataID).fetchOne(db)
    }
    #expect(metadata?.ownerName == CKCurrentUserDefaultName)
    #expect(metadata?.share == nil)

    let remainingSpaces = try persistence.deletePersonalSpace(owned.id)

    #expect(!remainingSpaces.contains { $0.id == owned.id })
    #expect(!persistence.loadSpaces().contains { $0.id == owned.id })
  }

  @Test
  func `reorder rewrites sort orders and persists through reload`() throws {
    let persistence = try makeManager()
    persistence.ensureDefaultSpace()
    let appState = AppState(persistence: persistence)
    let spaceB = appState.createSpace(name: "B").id
    let spaceC = appState.createSpace(name: "C").id

    appState.reorderSpaces([Space.defaultID, spaceC, spaceB])

    #expect(appState.spaces.map(\.id) == [Space.defaultID, spaceC, spaceB])
    #expect(persistence.loadSpaces().map(\.id) == [Space.defaultID, spaceC, spaceB])
    #expect(persistence.loadSpaces().map(\.sortOrder) == [0, 1, 2])
  }

  @Test
  func `reorder with a partial or unknown id set is a no-op`() throws {
    let persistence = try makeManager()
    persistence.ensureDefaultSpace()
    let appState = AppState(persistence: persistence)
    let spaceB = appState.createSpace(name: "B").id
    let spaceC = appState.createSpace(name: "C").id
    let original = appState.spaces.map(\.id)

    appState.reorderSpaces([Space.defaultID, spaceB])
    appState.reorderSpaces([Space.defaultID, spaceC, UUID()])

    #expect(appState.spaces.map(\.id) == original)
    #expect(persistence.loadSpaces().map(\.id) == original)
  }

  @Test
  func `reorder preserves a temporarily missing shared Space preference slot`() throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    let spaceA = Space(id: UUID(-1), name: "A", sortOrder: 2)
    let spaceB = Space(id: UUID(-2), name: "B", sortOrder: 3)
    let orphanedSpace = Space(id: UUID(-3), name: "Missing Shared", sortOrder: 1)
    persistence.saveSpace(spaceA)
    persistence.saveSpace(spaceB)
    try database.write { db in
      try SpacePreferenceRecord.upsert {
        [
          SpacePreferenceRecord(spaceId: Space.defaultID, sortOrder: 0),
          SpacePreferenceRecord(spaceId: orphanedSpace.id, sortOrder: 1),
          SpacePreferenceRecord(spaceId: spaceA.id, sortOrder: 2),
          SpacePreferenceRecord(spaceId: spaceB.id, sortOrder: 3),
        ]
      }
      .execute(db)
    }

    let reordered = try persistence.reorderSpacePreferences([
      Space.defaultID,
      spaceB.id,
      spaceA.id,
    ])
    let preferences = try database.read { db in
      try SpacePreferenceRecord.order { ($0.sortOrder, $0.id) }.fetchAll(db)
    }

    expectNoDifference(reordered.map(\.id), [Space.defaultID, spaceB.id, spaceA.id])
    expectNoDifference(
      preferences,
      [
        SpacePreferenceRecord(spaceId: Space.defaultID, sortOrder: 0),
        SpacePreferenceRecord(spaceId: orphanedSpace.id, sortOrder: 1),
        SpacePreferenceRecord(spaceId: spaceB.id, sortOrder: 2),
        SpacePreferenceRecord(spaceId: spaceA.id, sortOrder: 3),
      ],
    )

    try database.write { db in
      try SpaceRecord.insert { SpaceRecord(from: orphanedSpace) }.execute(db)
    }
    try expectNoDifference(
      persistence.reloadSpaces().map(\.id),
      [Space.defaultID, orphanedSpace.id, spaceB.id, spaceA.id],
    )
  }

  @Test
  func `a rename persists through updateSpace and reload, and keeps the stored color`() throws {
    let persistence = try makeManager()
    persistence.ensureDefaultSpace()
    let appState = AppState(persistence: persistence)
    var space = appState.createSpace(name: "Before", colorHex: "#1A8580")

    space.name = "After"
    appState.updateSpace(space)

    let reloaded = try #require(persistence.loadSpaces().first { $0.id == space.id })
    #expect(reloaded.name == "After")
    #expect(reloaded.colorHex == "#1A8580")
    #expect(appState.spaces.first { $0.id == space.id }?.name == "After")
  }

  @Test
  func `new space creation stores the selected theme and derives identity color`() throws {
    let persistence = try makeManager()
    persistence.ensureDefaultSpace()
    let appState = AppState(persistence: persistence)
    let snapshot = ThemeManager.ThemeSnapshot(
      coordinateSpace: "centered",
      dots: [
        .init(baseHex: "#EF8C62", x: -0.2, y: 0.1, shade: 1, mode: nil),
        .init(baseHex: "#1A8580", x: 0.2, y: -0.1, shade: 0.8, mode: nil),
      ],
      intensity: 0.7,
      noise: 0.2,
      activeDotIndex: 1,
    )

    let space = appState.createSpace(name: "API Lab", themeSnapshot: snapshot)

    let reloaded = try #require(persistence.loadSpaces().first { $0.id == space.id })
    #expect(reloaded.name == "API Lab")
    #expect(reloaded.colorHex == ThemeManager.shaded("#1A8580", shade: 0.8))
    #expect(appState.theme(for: space.id) == snapshot)
    let themeData = try #require(persistence.loadSpaceThemes()[space.id])
    let persistedSnapshot = try JSONDecoder().decode(ThemeManager.ThemeSnapshot.self, from: themeData)
    #expect(persistedSnapshot == snapshot)
  }

  @Test
  func `new space creation with empty default theme keeps cobalt identity`() throws {
    let persistence = try makeManager()
    persistence.ensureDefaultSpace()
    let appState = AppState(persistence: persistence)
    let snapshot = ThemeManager.ThemeSnapshot(
      coordinateSpace: "centered",
      dots: [],
      intensity: 0.5,
      noise: 0,
      activeDotIndex: nil,
    )

    let space = appState.createSpace(name: "Default Theme", themeSnapshot: snapshot)

    #expect(space.colorHex == Space.defaultColorHex)
    #expect(persistence.loadSpaces().first { $0.id == space.id }?.colorHex == Space.defaultColorHex)
    #expect(appState.theme(for: space.id) == snapshot)
  }

  @Test
  func `rule counts aggregate all three rule tables per space`() throws {
    let persistence = try makeManager()
    persistence.ensureDefaultSpace()
    let spaceA = UUID()
    let spaceB = UUID()
    persistence.saveSpace(Space(id: spaceA, name: "A", sortOrder: 1))
    persistence.saveSpace(Space(id: spaceB, name: "B", sortOrder: 2))

    #expect(persistence.ruleCountsBySpace().isEmpty)

    persistence.saveBreakpointRules(
      [BreakpointRule(name: "A1"), BreakpointRule(name: "A2")],
      forSpace: spaceA,
    )
    persistence.saveMapLocalRules([MapLocalRule(name: "A3", localPath: "/tmp/a.json")], forSpace: spaceA)
    persistence.saveRewriteRules([RewriteRule(name: "B1")], forSpace: spaceB)

    let counts = persistence.ruleCountsBySpace()
    #expect(counts[spaceA] == 3)
    #expect(counts[spaceB] == 1)
    #expect(counts[Space.defaultID] == nil)
  }

  @Test
  func `manager rule snapshot uses active in-memory rules before debounce`() throws {
    let persistence = try makeManager()
    persistence.ensureDefaultSpace()
    let appState = AppState(
      breakpointRules: [BreakpointRule(name: "Breakpoint draft")],
      mapLocalRules: [MapLocalRule(name: "Local draft", localPath: "/tmp/local.json")],
      rewriteRules: [RewriteRule(name: "Rewrite draft")],
      persistence: persistence,
    )

    #expect(persistence.ruleCountsBySpace()[Space.defaultID] == nil)
    #expect(appState.ruleCountsBySpace()[Space.defaultID] == 3)
    #expect(appState.ruleDigests(forSpace: Space.defaultID) == [
      SpaceRuleDigest(kind: .mapLocal, name: "Local draft"),
      SpaceRuleDigest(kind: .rewrite, name: "Rewrite draft"),
      SpaceRuleDigest(kind: .breakpoint, name: "Breakpoint draft"),
    ])
  }

  @Test
  func `pure snapshot render state matches a manager after restore`() {
    let snapshot = ThemeManager.ThemeSnapshot(
      coordinateSpace: "centered",
      dots: [
        .init(baseHex: "#E8634A", x: -0.2, y: 0.1, shade: 0.8, mode: "explicit-lightness"),
        .init(baseHex: "#5E9DAE", x: 0.25, y: -0.3, shade: 1.0, mode: nil),
      ],
      intensity: 0.7,
      noise: 0.3,
      activeDotIndex: 1,
      harmony: "complementary",
      lightness: 40,
    )

    let manager = ThemeManager()
    manager.restore(snapshot)
    let restored = manager.renderState
    let pure = ThemeManager.renderState(from: snapshot)

    #expect(pure.intensity == restored.intensity)
    #expect(pure.noise == restored.noise)
    #expect(pure.usesThemedMesh == restored.usesThemedMesh)
    #expect(pure.dots.count == restored.dots.count)
    for (pureDot, restoredDot) in zip(pure.dots, restored.dots) {
      #expect(pureDot.baseHex == restoredDot.baseHex)
      #expect(pureDot.x == restoredDot.x)
      #expect(pureDot.y == restoredDot.y)
      #expect(pureDot.shade == restoredDot.shade)
      #expect(pureDot.wheelMode == restoredDot.wheelMode)
      #expect(pureDot.hex == restoredDot.hex)
    }
  }

  @Test
  func `pure render state for a missing snapshot matches the reset default`() {
    let manager = ThemeManager()
    manager.restore(nil)

    let pure = ThemeManager.renderState(from: nil)

    #expect(pure == manager.renderState)
    #expect(pure.dots.isEmpty)
    #expect(pure.intensity == 0.5)
    #expect(!pure.usesThemedMesh)
  }

  @Test
  func `session counts group by space and exclude archived runs`() throws {
    let persistence = try makeManager()
    persistence.ensureDefaultSpace()
    let spaceA = UUID()
    let spaceB = UUID()
    persistence.saveSpace(Space(id: spaceA, name: "A", sortOrder: 1))
    persistence.saveSpace(Space(id: spaceB, name: "B", sortOrder: 2))
    let store = persistence.captureStore

    try store.saveRun(CaptureRunRecord(spaceId: spaceA, name: "A1"))
    try store.saveRun(CaptureRunRecord(spaceId: spaceA, name: "A2"))
    try store.saveRun(CaptureRunRecord(spaceId: spaceA, name: "A archived", archivedAt: Date()))
    try store.saveRun(CaptureRunRecord(spaceId: spaceB, name: "B1"))

    let counts = try store.activeRunCountsBySpace()
    #expect(counts[spaceA] == 2)
    #expect(counts[spaceB] == 1)
    #expect(counts[Space.defaultID] == nil)
  }
}

private struct RoleChromeSnapshot: Equatable {
  var access: SpaceAccess
  var showsSharedGlyph: Bool
  var rolePillLabel: String?
  var sharingAction: SpaceRolePresentation.SharingAction?
  var sharingActionLabel: String?
  var sharingActionSymbol: String?
  var canEditIdentity: Bool
  var canDelete: Bool
  var canReorder: Bool
  var statusLabel: String
  var accessibilityDescription: String

  init(_ presentation: SpaceRolePresentation) {
    self.init(
      access: presentation.access,
      showsSharedGlyph: presentation.showsSharedGlyph,
      rolePillLabel: presentation.rolePillLabel,
      sharingAction: presentation.sharingAction,
      sharingActionLabel: presentation.sharingActionLabel,
      sharingActionSymbol: presentation.sharingActionSymbol,
      canEditIdentity: presentation.canEditIdentity,
      canDelete: presentation.canDelete,
      canReorder: presentation.canReorder,
      statusLabel: presentation.statusLabel,
      accessibilityDescription: presentation.accessibilityDescription,
    )
  }

  init(
    access: SpaceAccess,
    showsSharedGlyph: Bool,
    rolePillLabel: String?,
    sharingAction: SpaceRolePresentation.SharingAction?,
    sharingActionLabel: String?,
    sharingActionSymbol: String?,
    canEditIdentity: Bool,
    canDelete: Bool,
    canReorder: Bool,
    statusLabel: String,
    accessibilityDescription: String,
  ) {
    self.access = access
    self.showsSharedGlyph = showsSharedGlyph
    self.rolePillLabel = rolePillLabel
    self.sharingAction = sharingAction
    self.sharingActionLabel = sharingActionLabel
    self.sharingActionSymbol = sharingActionSymbol
    self.canEditIdentity = canEditIdentity
    self.canDelete = canDelete
    self.canReorder = canReorder
    self.statusLabel = statusLabel
    self.accessibilityDescription = accessibilityDescription
  }
}
