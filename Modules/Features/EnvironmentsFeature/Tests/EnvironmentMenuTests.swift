import ComposableArchitecture
import Foundation
import LensDatabase
import LensFoundation
import SpaceAccessClient
import SQLiteData
import Testing
import WorkspaceStoreClient
@testable import EnvironmentsFeature

@MainActor
struct EnvironmentMenuTests {
  @Test
  func `a name field reads empty once its draft is gone`() {
    var draft: EnvironmentMenu.NameDraft? = .init(id: UUID(0), isNew: true, name: "Dev")
    expectDifference(draft) {
      draft.name = "Prod"
    } changes: {
      $0?.name = "Prod"
    }

    draft = nil
    expectNoDifference(draft.name, "")
    draft.name = "Dev"
    expectNoDifference(draft, nil)
  }

  @Test
  func `a new environment is kept in the Space and becomes the one picked`() async throws {
    let database = try LensDatabase.makeTemporary()
    let store = makeStore(database: database)

    await store.send(.newEnvironmentButtonTapped) {
      $0.draft = EnvironmentMenu.NameDraft(id: UUID(0), isNew: true, name: "")
    }
    #expect(store.state.isDialogPresented)
    #expect(store.state.nameProblem == .empty)
    let named = EnvironmentMenu.NameDraft(id: UUID(0), isNew: true, name: "Dev")
    await store.send(.binding(.set(\.draft, named))) { $0.draft = named }
    #expect(store.state.nameProblem == nil)

    await store.send(.saveNameButtonTapped) { $0.isSaving = true }
    await store.receive(.writeFinished(.created, in: Space.defaultID, failure: nil)) {
      $0.isSaving = false
      $0.draft = nil
    }
    #expect(!store.state.isDialogPresented)

    let loaded = try await database.read { db in try EnvironmentsRequest(spaceId: Space.defaultID).fetch(db) }
    #expect(loaded.environments == [.init(id: UUID(0), name: "Dev", valueCount: 0)])
    #expect(loaded.selectedID == UUID(0))
  }

  @Test
  func `a name is needed, fits in 40 characters and is used once in the Space`() {
    var state = EnvironmentMenu.State(spaceId: Space.defaultID)
    state.environments = [.init(id: UUID(1), name: "Dev", valueCount: 0)]

    state.draft = .init(id: UUID(2), isNew: true, name: "  ")
    #expect(state.nameProblem == .empty)
    state.draft?.name = String(repeating: "a", count: 41)
    #expect(state.nameProblem == .tooLong)
    state.draft?.name = " dev "
    #expect(state.nameProblem == .inUse)
    state.draft?.name = "Prod"
    #expect(state.nameProblem == nil)

    state.draft = .init(id: UUID(1), isNew: false, name: "DEV")
    #expect(state.nameProblem == nil)
  }

  @Test
  func `picking an environment in the menu is kept on this Mac`() async throws {
    let database = try LensDatabase.makeTemporary()
    try await seed(database)
    let store = makeStore(database: database)
    store.exhaustivity = .off
    await store.send(.loaded(.init(environments: Self.listed, selectedID: nil)))

    await store.send(.binding(.set(\.selectedID, Self.dev))) { $0.selectedID = Self.dev }
    await store.receive(\.writeFinished)
    #expect(try await selected(in: database) == Self.dev)
    #expect(store.state.selected?.name == "Dev")

    await store.send(.binding(.set(\.selectedID, nil))) { $0.selectedID = nil }
    await store.receive(\.writeFinished)
    #expect(try await selected(in: database) == nil)
  }

  @Test
  func `the menu's switch says whether the picked environment asks, also in a read-only Space`() async throws {
    let database = try LensDatabase.makeTemporary()
    try await seed(database)
    let store = makeStore(database: database, canEdit: false)
    store.exhaustivity = .off
    #expect(!store.state.asksBeforeSending)
    await store.send(.loaded(.init(environments: Self.listed, selectedID: Self.dev)))
    #expect(!store.state.asksBeforeSending)

    await store.send(.binding(.set(\.asksBeforeSending, true))) { $0.asksBeforeSending = true }
    await store.receive(\.writeFinished)
    let loaded = try await database.read { db in try EnvironmentsRequest(spaceId: Space.defaultID).fetch(db) }
    #expect(loaded.environments.first { $0.id == Self.dev }?.asks == true)
  }

  @Test
  func `a pick that can't be kept goes back to what the Space has`() async throws {
    let database = try LensDatabase.makeTemporary()
    try await seed(database)
    let store = makeStore(database: database)
    store.exhaustivity = .off
    await store.send(.loaded(.init(environments: Self.listed, selectedID: nil)))

    await store.send(.binding(.set(\.selectedID, UUID(99)))) { $0.selectedID = UUID(99) }
    await store.receive(\.writeFinished)
    await store.receive(\.loaded) { $0.selectedID = nil }
  }

  @Test
  func `an environment is renamed in Manage Environments`() async throws {
    let database = try LensDatabase.makeTemporary()
    try await seed(database)
    try await database.write { db in try RequestEnvironmentStore.select(Self.dev, inSpace: Space.defaultID, db: db) }
    let store = makeStore(database: database)
    await store.send(.loaded(.init(environments: Self.listed, selectedID: Self.dev))) {
      $0.environments = Self.listed
      $0.selectedID = Self.dev
    }

    await store.send(.manageButtonTapped) { $0.isManaging = true }
    await store.send(.renameButtonTapped(id: Self.dev)) {
      $0.draft = .init(id: Self.dev, isNew: false, name: "Dev")
    }
    await store.send(.saveNameButtonTapped) { $0.draft = nil }

    await store.send(.renameButtonTapped(id: Self.dev)) {
      $0.draft = .init(id: Self.dev, isNew: false, name: "Dev")
    }
    let renamed = EnvironmentMenu.NameDraft(id: Self.dev, isNew: false, name: "Staging")
    await store.send(.binding(.set(\.draft, renamed))) { $0.draft = renamed }
    await store.send(.saveNameButtonTapped) { $0.isSaving = true }
    await store.receive(\.writeFinished) {
      $0.isSaving = false
      $0.draft = nil
    }
    #expect(store.state.isManaging)

    let loaded = try await database.read { db in try EnvironmentsRequest(spaceId: Space.defaultID).fetch(db) }
    #expect(loaded.environments.map(\.name) == ["Prod", "Staging"])
    #expect(loaded.selectedID == Self.dev)
  }

  @Test
  func `an environment added while managing leaves the pick where it is`() async throws {
    let database = try LensDatabase.makeTemporary()
    try await seed(database)
    try await database.write { db in try RequestEnvironmentStore.select(Self.dev, inSpace: Space.defaultID, db: db) }
    let store = makeStore(database: database)
    store.exhaustivity = .off
    await store.send(.loaded(.init(environments: Self.listed, selectedID: Self.dev)))
    await store.send(.manageButtonTapped)

    await store.send(.newEnvironmentButtonTapped)
    await store.send(.binding(.set(\.draft, .init(id: UUID(0), isNew: true, name: "Staging"))))
    await store.send(.saveNameButtonTapped)
    await store.receive(\.writeFinished)

    #expect(store.state.isManaging)
    #expect(store.state.draft == nil)
    #expect(try await names(in: database) == ["Dev", "Prod", "Staging"])
    #expect(try await selected(in: database) == Self.dev)
  }

  @Test
  func `deleting an environment asks first, then takes its values with it`() async throws {
    let database = try LensDatabase.makeTemporary()
    try await seed(database)
    let store = makeStore(database: database)
    await store.send(.loaded(.init(environments: Self.listed, selectedID: Self.dev))) {
      $0.environments = Self.listed
      $0.selectedID = Self.dev
    }
    await store.send(.manageButtonTapped) { $0.isManaging = true }

    await store.send(.deleteButtonTapped(id: Self.dev)) { $0.deletingID = Self.dev }
    #expect(store.state.deleting?.valueCount == 2)
    await store.send(.deleteCancelled) { $0.deletingID = nil }
    #expect(try await names(in: database) == ["Dev", "Prod"])

    await store.send(.deleteButtonTapped(id: Self.dev)) { $0.deletingID = Self.dev }
    await store.send(.deleteConfirmed) { $0.isSaving = true }
    await store.receive(\.writeFinished) {
      $0.isSaving = false
      $0.deletingID = nil
    }

    let loaded = try await database.read { db in try EnvironmentsRequest(spaceId: Space.defaultID).fetch(db) }
    #expect(loaded.environments == [.init(id: Self.prod, name: "Prod", valueCount: 0, asks: true)])
    #expect(loaded.selectedID == nil)
    let left = try await database.read { db in try RequestVariableStore.allVariables(inSpace: Space.defaultID, db: db) }
    #expect(left.map(\.name) == ["version"])
  }

  @Test
  func `Esc leaves what is open in Manage Environments before it closes the dialog`() async {
    var state = EnvironmentMenu.State(spaceId: Space.defaultID)
    state.environments = Self.listed
    state.isManaging = true
    state.deletingID = Self.dev
    let store = TestStore(initialState: state) { EnvironmentMenu() }

    await store.send(.escapePressed) { $0.deletingID = nil }
    await store.send(.renameButtonTapped(id: Self.prod)) {
      $0.draft = .init(id: Self.prod, isNew: false, name: "Prod")
    }
    await store.send(.escapePressed) { $0.draft = nil }
    await store.send(.escapePressed) { $0.isManaging = false }
    #expect(!store.state.isDialogPresented)
  }

  @Test
  func `a Space that can't be written keeps its environments as they are`() async {
    var state = EnvironmentMenu.State(spaceId: Space.defaultID)
    state.environments = Self.listed
    state.canEdit = false
    let store = TestStore(initialState: state) { EnvironmentMenu() }

    await store.send(.newEnvironmentButtonTapped)
    await store.send(.manageButtonTapped)
    await store.send(.renameButtonTapped(id: Self.dev))
    await store.send(.deleteButtonTapped(id: Self.dev))
    #expect(!store.state.isDialogPresented)
  }

  @Test
  func `a write that settles after the Space changed leaves the new Space's menu alone`() async {
    var state = EnvironmentMenu.State(spaceId: UUID(70))
    state.isSaving = true
    state.draft = .init(id: UUID(1), isNew: true, name: "Dev")
    let store = TestStore(initialState: state) { EnvironmentMenu() }

    await store.send(.writeFinished(.saved, in: Space.defaultID, failure: nil))
    await store.send(.writeFinished(.deleted, in: Space.defaultID, failure: "Couldn't delete."))
  }

  @Test
  func `a dialog open when the Space turns read-only closes`() {
    var state = EnvironmentMenu.State(spaceId: Space.defaultID)
    state.environments = Self.listed
    state.isManaging = true
    state.deletingID = Self.dev

    state.allowEditing(false)

    #expect(!state.isDialogPresented)
    #expect(state.deletingID == nil)
  }

  @Test
  func `another Space's environments are dropped until its own load`() {
    var state = EnvironmentMenu.State(spaceId: Space.defaultID)
    state.canEdit = false
    state.environments = Self.listed
    state.selectedID = Self.dev
    state.isManaging = true

    state.showSpace(UUID(70))

    #expect(state.spaceId == UUID(70))
    #expect(state.environments.isEmpty)
    #expect(state.selectedID == nil)
    #expect(!state.isDialogPresented)
    #expect(!state.canEdit)
  }

  @Test
  func `the menu counts each environment's values on this Mac`() async throws {
    let database = try LensDatabase.makeTemporary()
    try await seed(database)

    let loaded = try await database.read { db in try EnvironmentsRequest(spaceId: Space.defaultID).fetch(db) }

    #expect(loaded.environments == Self.listed)
    #expect(loaded.selectedID == nil)
  }

  private nonisolated static let dev: UUID = .init(50)
  private nonisolated static let prod: UUID = .init(51)
  private static let listed: [EnvironmentMenu.Listed] = [
    .init(id: dev, name: "Dev", valueCount: 2),
    .init(id: prod, name: "Prod", valueCount: 0, asks: true),
  ]

  private func seed(_ database: any DatabaseWriter) async throws {
    try await database.write { db in
      try RequestEnvironmentStore.save(id: Self.dev, name: "Dev", inSpace: Space.defaultID, db: db)
      try RequestEnvironmentStore.save(id: Self.prod, name: "Prod", inSpace: Space.defaultID, db: db)
      for (id, name, environment) in [
        (UUID(60), "baseUrl", UUID?.some(Self.dev)),
        (UUID(61), "token", Self.dev),
        (UUID(62), "version", nil),
      ] {
        try RequestVariableStore.set(
          id: id,
          name: name,
          value: "x",
          isSecret: false,
          inSpace: Space.defaultID,
          environment: environment,
          at: 0,
          db: db,
        )
      }
    }
  }

  private func selected(in database: any DatabaseWriter) async throws -> UUID? {
    try await database.read { db in try RequestEnvironmentStore.selected(inSpace: Space.defaultID, db: db) }
  }

  private func names(in database: any DatabaseWriter) async throws -> [String] {
    try await database.read { db in
      try RequestEnvironmentStore.environments(inSpace: Space.defaultID, db: db).map(\.name)
    }
  }

  private func makeStore(database: any DatabaseWriter, canEdit: Bool = true) -> TestStoreOf<EnvironmentMenu> {
    var state = EnvironmentMenu.State(spaceId: Space.defaultID)
    state.canEdit = canEdit
    return TestStore(initialState: state) {
      EnvironmentMenu()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.defaultDatabase = database
    }
  }
}
