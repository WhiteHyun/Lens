import ComposableArchitecture
import Foundation
import LensDatabase
import LensFoundation
import SQLiteData
import Testing
import WorkspaceStoreClient
@testable import RequestWindowFeature

@MainActor
struct VariablesEditorTests {
  @Test
  func `a draft's fields read empty once the draft is gone`() {
    var draft: VariablesEditor.Draft? = .init(id: UUID(0), isNew: true, name: "token", value: "a", isSecret: false)
    expectDifference(draft) {
      draft.name = "host"
      draft.value = "b"
      draft.isSecret = true
    } changes: {
      $0?.name = "host"
      $0?.value = "b"
      $0?.isSecret = true
    }

    draft = nil
    expectNoDifference(draft.name, "")
    expectNoDifference(draft.value, "")
    expectNoDifference(draft.isSecret, false)
    draft.name = "token"
    draft.value = "a"
    draft.isSecret = true
    expectNoDifference(draft, nil)
  }

  @Test
  func `a variable added in the popover is kept in the Space`() async throws {
    let database = try LensDatabase.makeTemporary()
    let store = makeStore(database: database)

    await store.send(.addButtonTapped) {
      $0.draft = VariablesEditor.Draft(id: UUID(0), isNew: true, name: "", value: "", isSecret: false)
    }
    #expect(store.state.draftProblem == .noName)
    await store.send(.binding(.set(\.draft, draft(name: "base url")))) { $0.draft = draft(name: "base url") }
    #expect(store.state.draftProblem == .invalidName)
    let filled = draft(name: "baseUrl", value: "https://api.example.com")
    await store.send(.binding(.set(\.draft, filled))) { $0.draft = filled }
    #expect(store.state.draftProblem == nil)

    await store.send(.saveDraftButtonTapped)
    await store.receive(\.writeFinished) { $0.draft = nil }

    let saved = try await database.read { db in try RequestVariableStore.variables(
      inSpace: Space.defaultID,
      environment: nil,
      db: db,
    ) }
    #expect(saved.map(\.name) == ["baseUrl"])
    #expect(saved.first?.value == "https://api.example.com")
    #expect(saved.first?.isSecret == false)
  }

  @Test
  func `a name the Space already uses can't be saved`() {
    var state = VariablesEditor.State()
    state.showSpace(Space.defaultID)
    state.variables = [record(UUID(9), name: "token")]
    state.draft = draft(name: "token")
    #expect(state.draftProblem == .nameInUse)

    state.draft = VariablesEditor.Draft(id: UUID(9), isNew: false, name: "token", value: "x", isSecret: true)
    #expect(state.draftProblem == nil)
  }

  @Test
  func `revealed values hide again when the popover closes`() async {
    var state = VariablesEditor.State()
    state.showSpace(Space.defaultID)
    state.variables = [record(UUID(9), name: "token")]
    state.isPresented = true
    let store = TestStore(initialState: state) { VariablesEditor() }

    await store.send(.revealButtonTapped(id: UUID(9))) { $0.revealed = [UUID(9)] }
    await store.send(.binding(.set(\.isPresented, false))) {
      $0.isPresented = false
      $0.revealed = []
    }
  }

  @Test
  func `another Space's variables are dropped until its own load`() {
    var state = VariablesEditor.State()
    state.showSpace(Space.defaultID)
    state.variables = [record(UUID(9), name: "token")]
    state.revealed = [UUID(9)]

    state.showSpace(UUID(70))

    #expect(state.spaceId == UUID(70))
    #expect(state.variables.isEmpty)
    #expect(state.revealed.isEmpty)
    #expect(state.values.isEmpty)
  }

  @Test
  func `what is typed in a row stays while the popover is closed, until Cancel`() async {
    let store = TestStore(initialState: devState()) {
      VariablesEditor()
    } withDependencies: {
      $0.uuid = .incrementing
    }
    await store.send(.addButtonTapped) {
      $0.draft = VariablesEditor.Draft(
        id: UUID(0),
        isNew: true,
        name: "",
        value: "",
        isSecret: false,
        environmentID: Self.dev.id,
      )
    }
    var typed = store.state.draft
    typed.name = "session"
    typed.isSecret = true
    await store.send(.binding(.set(\.draft, typed))) {
      $0.draft?.name = "session"
      $0.draft?.isSecret = true
    }
    await store.send(.binding(.set(\.isPresented, false))) { $0.isPresented = false }
    await store.send(.binding(.set(\.isPresented, true))) { $0.isPresented = true }

    #expect(!store.state.canOpenRow)
    await store.send(.addButtonTapped)
    await store.send(.editButtonTapped(id: UUID(7)))
    await store.send(.setForEnvironmentButtonTapped(id: UUID(8)))
    await store.send(.cancelDraftButtonTapped) { $0.draft = nil }
  }

  @Test
  func `a name that isn't set opens a row for it in the picked environment`() async {
    var state = devState()
    state.isPresented = false
    state.isLoaded = true
    let store = TestStore(initialState: state) {
      VariablesEditor()
    } withDependencies: {
      $0.uuid = .incrementing
    }
    await store.send(.setValueButtonTapped(name: "orderId")) {
      $0.isPresented = true
      $0.draft = VariablesEditor.Draft(
        id: UUID(0),
        isNew: true,
        name: "orderId",
        value: "",
        isSecret: false,
        environmentID: Self.dev.id,
      )
    }

    await store.send(.setValueButtonTapped(name: "userId")) {
      $0.draft = VariablesEditor.Draft(
        id: UUID(1),
        isNew: true,
        name: "userId",
        value: "",
        isSecret: false,
        environmentID: Self.dev.id,
      )
    }
    var typed = store.state.draft
    typed.value = "42"
    await store.send(.binding(.set(\.draft, typed))) { $0.draft?.value = "42" }
    await store.send(.binding(.set(\.isPresented, false))) { $0.isPresented = false }

    await store.send(.setValueButtonTapped(name: "orderId")) { $0.isPresented = true }
  }

  @Test
  func `a row nothing was typed in goes with the popover, or for another one`() async {
    let store = TestStore(initialState: devState()) {
      VariablesEditor()
    } withDependencies: {
      $0.uuid = .incrementing
    }
    store.exhaustivity = .off
    await store.send(.addButtonTapped)
    #expect(store.state.draft?.isNew == true)
    await store.send(.editButtonTapped(id: UUID(7)))
    #expect(store.state.draft?.id == UUID(7))
    #expect(store.state.draft?.isNew == false)
    await store.send(.binding(.set(\.isPresented, false)))
    #expect(store.state.draft == nil)
  }

  @Test
  func `what is typed while a row is being saved isn't lost with it`() async throws {
    var state = devState()
    let saved = VariablesEditor.Draft(
      id: UUID(0),
      isNew: true,
      name: "session",
      value: "a",
      isSecret: false,
      environmentID: Self.dev.id,
    )
    state.draft = saved
    state.draft?.value = "ab"
    let store = TestStore(initialState: state) { VariablesEditor() }

    var written = record(UUID(0), name: "session", environment: Self.dev.id)
    written.value = "a"
    written.isSecret = false
    let listed = state.environmentVariables + [written]
    let loaded = VariablesEditor.Loaded(
      environment: Self.dev,
      environmentVariables: listed,
      shared: state.variables,
    )
    await store.send(.loaded(loaded)) {
      $0.environmentVariables = listed
      $0.isLoaded = true
      $0.draft?.isNew = false
    }
    await store.send(.writeFinished(.variableSaved(saved), failure: nil))
    #expect(store.state.draft?.value == "ab")
    #expect(!store.state.canOpenRow)

    let rest = store.state.draft
    try await store.send(.writeFinished(.variableSaved(#require(rest)), failure: nil)) { $0.draft = nil }
  }

  @Test
  func `a field nothing was typed in follows what is stored meanwhile`() async {
    var state = devState()
    let stored = VariablesEditor.Draft(
      id: UUID(7),
      isNew: false,
      name: "token",
      value: "secret",
      isSecret: true,
      environmentID: Self.dev.id,
    )
    state.draft = stored
    state.draft?.name = "session"
    let store = TestStore(initialState: state) { VariablesEditor() }

    var refreshed = record(UUID(7), name: "token", environment: Self.dev.id)
    refreshed.value = "newer"
    var loaded = VariablesEditor.Loaded(
      environment: Self.dev,
      environmentVariables: [refreshed],
      shared: state.variables,
    )
    await store.send(.loaded(loaded)) {
      $0.environmentVariables = [refreshed]
      $0.isLoaded = true
      $0.draft?.value = "newer"
      $0.draft?.untouched.value = "newer"
    }

    var typed = store.state.draft
    typed?.value = "typed"
    await store.send(.binding(.set(\.draft, typed))) { $0.draft?.value = "typed" }
    refreshed.value = "newest"
    loaded.environmentVariables = [refreshed]
    await store.send(.loaded(loaded)) {
      $0.environmentVariables = [refreshed]
      $0.draft?.untouched.value = "newest"
    }
  }

  @Test
  func `a variable deleted elsewhere is a new one while something is typed in its row`() async {
    var state = devState()
    state.draft = VariablesEditor.Draft(
      id: UUID(7),
      isNew: false,
      name: "token",
      value: "secret",
      isSecret: true,
      environmentID: Self.dev.id,
    )
    let gone = VariablesEditor.Loaded(environment: Self.dev, shared: state.variables)

    let untouched = TestStore(initialState: state) { VariablesEditor() }
    await untouched.send(.loaded(gone)) {
      $0.environmentVariables = []
      $0.isLoaded = true
      $0.draft = nil
    }

    state.draft?.value = "newer"
    let touched = TestStore(initialState: state) { VariablesEditor() }
    await touched.send(.loaded(gone)) {
      $0.environmentVariables = []
      $0.isLoaded = true
      $0.draft?.isNew = true
    }
  }

  @Test
  func `Delete asks in the variable's row first, and pressed twice deletes once`() async throws {
    let database = try LensDatabase.makeTemporary()
    _ = try await save(source: UUID(1), named: "token", in: database)
    let variables = try await database.read { db in
      try RequestVariableStore.variables(inSpace: Space.defaultID, environment: nil, db: db)
    }
    var state = VariablesEditor.State()
    state.showSpace(Space.defaultID)
    state.isPresented = true
    state.variables = variables
    let store = makeStore(state, database: database)
    let id = try #require(variables.first?.id)
    let (gate, release) = AsyncStream.makeStream(of: Void.self)
    let writer = WorkspaceStoreClient.writing(to: database)
    let writes = LockIsolated(0)
    store.dependencies[WorkspaceStoreClient.self].write = { change in
      writes.withValue { $0 += 1 }
      for await _ in gate {
        break
      }
      return try await writer.write(change)
    }

    await store.send(.deleteButtonTapped(id: id)) { $0.deletingID = id }
    await store.send(.deleteCancelled) { $0.deletingID = nil }
    await store.send(.deleteConfirmed)
    #expect(try await stored(in: database) == ["token"])

    await store.send(.deleteButtonTapped(id: id)) { $0.deletingID = id }
    await store.send(.deleteConfirmed) { $0.isDeleting = true }
    await store.send(.deleteConfirmed)
    release.finish()
    await store.receive(\.writeFinished)
    #expect(writes.value == 1)
    #expect(try await stored(in: database).isEmpty)
    await store.send(.loaded(.init())) {
      $0.variables = []
      $0.isLoaded = true
      $0.deletingID = nil
      $0.isDeleting = false
    }
  }

  @Test
  func `a delete that fails says so and can be tried again`() async throws {
    let database = try LensDatabase.makeTemporary()
    var state = devState()
    state.deletingID = UUID(7)
    state.isDeleting = true
    let store = makeStore(state, database: database)

    await store.send(.writeFinished(.variableDeleted, failure: "The disk is full.")) {
      $0.alert = .variablesFailed("The disk is full.")
      $0.isDeleting = false
    }
    await store.receive(\.sourcesLoaded) { $0.areSourcesLoaded = true }
    #expect(store.state.deletingID == UUID(7))
  }

  @Test
  func `the question goes with the popover, and what is typed in another row stays`() async {
    var state = devState()
    state.draft = VariablesEditor.Draft(
      id: UUID(0),
      isNew: true,
      name: "",
      value: "",
      isSecret: false,
      environmentID: Self.dev.id,
    )
    state.draft?.name = "session"
    let store = TestStore(initialState: state) { VariablesEditor() }
    await store.send(.deleteButtonTapped(id: UUID(7))) { $0.deletingID = UUID(7) }
    await store.send(.binding(.set(\.isPresented, false))) {
      $0.isPresented = false
      $0.deletingID = nil
    }
  }

  private func stored(in database: any DatabaseWriter) async throws -> [String] {
    try await database.read { db in
      try RequestVariableStore.variables(inSpace: Space.defaultID, environment: nil, db: db).map(\.name)
    }
  }

  @Test
  func `a source without a value is a row of its own, and one with a value joins its variable`() {
    var state = VariablesEditor.State()
    state.showSpace(Space.defaultID)
    state.variables = [record(UUID(9), name: "token"), record(UUID(8), name: "base")]
    state.sources = [listed(UUID(1), "token", isOn: true), listed(UUID(2), "session", isOn: false)]

    #expect(state.rows.map(\.name) == ["base", "session", "token"])
    #expect(state.rows.map { $0.variable?.id } == [UUID(8), nil, UUID(9)])
    #expect(state.rows.map { $0.source?.source.id } == [nil, UUID(2), UUID(1)])

    state.showSpace(UUID(70))
    #expect(state.rows.isEmpty)
  }

  @Test
  func `the editors get names and layers: the picked environment's over the shared, and names traffic is to fill`() {
    var state = VariablesEditor.State()
    state.showSpace(Space.defaultID)
    state.variables = [record(UUID(9), name: "token"), record(UUID(8), name: "base")]
    state.sources = [
      listed(UUID(1), "token", isOn: true),
      listed(UUID(2), "session", isOn: true),
      listed(UUID(3), "csrf", isOn: false),
    ]

    #expect(state.templateVariables == nil)
    state.isLoaded = true
    #expect(state.templateVariables == nil)
    state.areSourcesLoaded = true

    #expect(state.templateVariables == TemplateVariables(
      layers: ["token": .shared, "base": .shared],
      pending: ["session"],
    ))

    state.environment = Self.dev
    state.environmentVariables = [record(UUID(7), name: "token", environment: UUID(40))]
    state.sources.append(listed(UUID(4), "userId", isOn: true, environment: UUID(40)))
    state.sources.append(listed(UUID(5), "tenant", isOn: true, environment: UUID(41)))

    #expect(state.templateVariables == TemplateVariables(
      environmentName: "Dev",
      layers: ["token": .environment("Dev"), "base": .shared],
      pending: ["session", "userId"],
    ))
  }

  @Test
  func `a source's switch is kept on this Mac`() async throws {
    let database = try LensDatabase.makeTemporary()
    let source = try await save(source: UUID(1), named: "token", in: database)
    let store = makeStore(database: database)
    store.exhaustivity = .off
    await store.send(.sourcesLoaded([.init(source: source, isOn: true)]))

    await store.send(.binding(.set(\.[sourceIsOn: UUID(1)], false)))
    await store.receive(\.writeFinished)

    let listed = try await database.read { db in
      try TrafficVariableSourceStore.sources(inSpace: Space.defaultID, db: db)
    }
    #expect(listed.map(\.isOn) == [false])
    await store.send(.sourcesLoaded([.init(source: source, isOn: true)]))
    await store.finish()
    let again = try await database.read { db in
      try TrafficVariableSourceStore.sources(inSpace: Space.defaultID, db: db)
    }
    #expect(again.map(\.isOn) == [false])
  }

  @Test
  func `Remove Source takes the source away and keeps the value`() async throws {
    let database = try LensDatabase.makeTemporary()
    _ = try await save(source: UUID(1), named: "token", in: database)
    let store = makeStore(database: database)
    store.exhaustivity = .off

    await store.send(.removeSourceButtonTapped(name: "token", environmentID: nil))
    await store.receive(\.writeFinished)

    let read = try await database.read { db in
      try (
        TrafficVariableSourceStore.sources(inSpace: Space.defaultID, db: db),
        RequestVariableStore.values(inSpace: Space.defaultID, environment: nil, db: db),
      )
    }
    #expect(read.0.isEmpty)
    #expect(read.1 == ["token": "abc"])
  }

  @Test
  func `a Space that can't be written keeps its sources`() async throws {
    let database = try LensDatabase.makeTemporary()
    _ = try await save(source: UUID(1), named: "token", in: database)
    let store = makeStore(database: database)
    await store.send(.binding(.set(\.canEditSources, false))) { $0.canEditSources = false }

    await store.send(.removeSourceButtonTapped(name: "token", environmentID: nil))

    let sources = try await database.read { db in
      try TrafficVariableSourceStore.sources(inSpace: Space.defaultID, db: db)
    }
    #expect(sources.count == 1)
  }

  private func listed(
    _ id: UUID,
    _ name: String,
    isOn: Bool,
    environment: UUID? = nil,
  ) -> TrafficVariableSourceStore.Listed {
    .init(
      source: TrafficVariableSource(
        id: id,
        variable: name,
        host: "api.acme.test",
        kind: .requestHeader,
        expression: "Authorization",
        scheme: "Bearer",
        environmentID: environment,
      ),
      isOn: isOn,
    )
  }

  private func save(
    source id: UUID,
    named name: String,
    environment: UUID? = nil,
    in database: any DatabaseWriter,
  ) async throws -> TrafficVariableSource {
    let source = listed(id, name, isOn: true, environment: environment).source
    try await database.write { db in
      try TrafficVariableSourceStore.save(
        name: name,
        value: "abc",
        fromHost: "api.acme.test",
        source: source,
        inSpace: Space.defaultID,
        environment: environment,
        at: 10,
        newID: environment == nil ? UUID(50) : UUID(49),
        db: db,
      )
    }
    return source
  }

  private func makeStore(
    _ initial: VariablesEditor.State? = nil,
    database: any DatabaseWriter,
  ) -> TestStoreOf<VariablesEditor> {
    var state = VariablesEditor.State()
    state.showSpace(Space.defaultID)
    state.isPresented = true
    return TestStore(initialState: initial ?? state) {
      VariablesEditor()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.date.now = Date(timeIntervalSinceReferenceDate: 100)
      $0.defaultDatabase = database
    }
  }

  private func draft(name: String, value: String = "") -> VariablesEditor.Draft {
    VariablesEditor.Draft(id: UUID(0), isNew: true, name: name, value: value, isSecret: false)
  }

  private func record(_ id: UUID, name: String, environment: UUID? = nil) -> RequestVariableRecord {
    var record = RequestVariableRecord(
      id: id,
      spaceId: Space.defaultID,
      name: name,
      value: "secret",
      isSecret: true,
      updatedAtTimeInterval: 0,
    )
    record.environmentId = environment
    return record
  }

  private nonisolated static let dev: RequestEnvironmentRecord = .init(id: UUID(40), spaceId: Space.defaultID, name: "Dev")

  private func devState() -> VariablesEditor.State {
    var state = VariablesEditor.State()
    state.showSpace(Space.defaultID)
    state.isPresented = true
    state.environment = Self.dev
    state.environmentVariables = [record(UUID(7), name: "token", environment: Self.dev.id)]
    state.variables = [record(UUID(8), name: "baseUrl"), record(UUID(9), name: "token")]
    return state
  }

  @Test
  func `with an environment picked, its values are the rows and the shared ones follow`() {
    var state = devState()
    state.sources = [
      listed(UUID(1), "token", isOn: true, environment: Self.dev.id),
      listed(UUID(2), "session", isOn: true),
      listed(UUID(3), "token", isOn: false),
    ]

    #expect(state.rows.map(\.name) == ["token"])
    #expect(state.rows.map { $0.variable?.id } == [UUID(7)])
    #expect(state.rows.map { $0.source?.source.id } == [UUID(1)])
    #expect(state.rows.map(\.environmentID) == [Self.dev.id])

    #expect(state.sharedRows.map(\.name) == ["baseUrl", "session", "token"])
    #expect(state.sharedRows.map { $0.variable?.id } == [UUID(8), nil, UUID(9)])
    #expect(state.sharedRows.map { $0.source?.source.id } == [nil, UUID(2), UUID(3)])
    #expect(state.sharedRows.map(\.isOverridden) == [false, false, true])
    #expect(Set((state.rows + state.sharedRows).map(\.id)).count == 4)
  }

  @Test
  func `with No Environment the shared values are the rows`() {
    var state = devState()
    state.environment = nil
    state.environmentVariables = []

    #expect(state.rows.map(\.name) == ["baseUrl", "token"])
    #expect(state.sharedRows.isEmpty)
  }

  @Test
  func `Add Variable under an environment saves the value in it`() async throws {
    let database = try LensDatabase.makeTemporary()
    try await database.write { db in
      try RequestEnvironmentStore.save(id: Self.dev.id, name: "Dev", inSpace: Space.defaultID, db: db)
    }
    var state = devState()
    state.environmentVariables = []
    let store = makeStore(state, database: database)

    let empty = VariablesEditor.Draft(
      id: UUID(0),
      isNew: true,
      name: "",
      value: "",
      isSecret: false,
      environmentID: Self.dev.id,
    )
    await store.send(.addButtonTapped) { $0.draft = empty }
    var filled = empty
    filled.name = "token"
    filled.value = "dev-token"
    await store.send(.binding(.set(\.draft, filled))) { $0.draft = filled }
    #expect(store.state.draftProblem == nil)
    await store.send(.saveDraftButtonTapped)
    await store.receive(\.writeFinished) { $0.draft = nil }

    let read = try await database.read { db in
      try (
        RequestVariableStore.variables(inSpace: Space.defaultID, environment: Self.dev.id, db: db),
        RequestVariableStore.variables(inSpace: Space.defaultID, environment: nil, db: db),
      )
    }
    #expect(read.0.map(\.name) == ["token"])
    #expect(read.0.first?.value == "dev-token")
    #expect(read.1.isEmpty)
  }

  @Test
  func `a name is used once in a layer`() {
    var state = devState()
    state.draft = VariablesEditor.Draft(
      id: UUID(0),
      isNew: true,
      name: "baseUrl",
      value: "",
      isSecret: false,
      environmentID: Self.dev.id,
    )
    #expect(state.draftProblem == nil)
    state.draft?.name = "token"
    #expect(state.draftProblem == .nameInUse)
  }

  @Test
  func `Set for the environment opens a value of the same name in it`() async {
    let store = TestStore(initialState: devState()) {
      VariablesEditor()
    } withDependencies: {
      $0.uuid = .incrementing
    }

    await store.send(.setForEnvironmentButtonTapped(id: UUID(8))) {
      $0.draft = VariablesEditor.Draft(
        id: UUID(0),
        isNew: true,
        name: "baseUrl",
        value: "",
        isSecret: true,
        environmentID: Self.dev.id,
      )
    }
    #expect(store.state.draftProblem == nil)
    await store.send(.cancelDraftButtonTapped) { $0.draft = nil }
    await store.send(.setForEnvironmentButtonTapped(id: UUID(9)))
  }

  @Test
  func `an environment's own value is edited in its layer`() async {
    let store = TestStore(initialState: devState()) { VariablesEditor() }

    await store.send(.editButtonTapped(id: UUID(7))) {
      $0.draft = VariablesEditor.Draft(
        id: UUID(7),
        isNew: false,
        name: "token",
        value: "secret",
        isSecret: true,
        environmentID: Self.dev.id,
      )
    }
    #expect(store.state.draftProblem == nil)
  }

  @Test
  func `picking another environment drops a value half typed`() async {
    var state = devState()
    state.draft = VariablesEditor.Draft(
      id: UUID(0),
      isNew: true,
      name: "x",
      value: "",
      isSecret: false,
      environmentID: Self.dev.id,
    )
    let store = TestStore(initialState: state) { VariablesEditor() }
    let shared = state.variables

    await store.send(.loaded(.init(
      environment: Self.dev,
      environmentVariables: state.environmentVariables,
      shared: shared,
    ))) {
      $0.isLoaded = true
    }
    await store.send(.loaded(.init(shared: shared, sendValues: ["token": "secret"]))) {
      $0.environment = nil
      $0.environmentVariables = []
      $0.values = ["token": "secret"]
      $0.draft = nil
    }
  }

  @Test
  func `Remove Source under an environment takes that environment's source`() async throws {
    let database = try LensDatabase.makeTemporary()
    try await database.write { db in
      try RequestEnvironmentStore.save(id: Self.dev.id, name: "Dev", inSpace: Space.defaultID, db: db)
    }
    _ = try await save(source: UUID(1), named: "token", in: database)
    _ = try await save(source: UUID(2), named: "token", environment: Self.dev.id, in: database)
    let store = makeStore(devState(), database: database)
    store.exhaustivity = .off

    await store.send(.removeSourceButtonTapped(name: "token", environmentID: Self.dev.id))
    await store.receive(\.writeFinished)

    let sources = try await database.read { db in
      try TrafficVariableSourceStore.sources(inSpace: Space.defaultID, db: db)
    }
    #expect(sources.map(\.source.id) == [UUID(1)])
  }

  @Test
  func `the popover lists the sources of the shared layer and the picked environment`() async throws {
    let database = try LensDatabase.makeTemporary()
    let prod = UUID(41)
    try await database.write { db in
      try RequestEnvironmentStore.save(id: Self.dev.id, name: "Dev", inSpace: Space.defaultID, db: db)
      try RequestEnvironmentStore.save(id: prod, name: "Prod", inSpace: Space.defaultID, db: db)
    }
    _ = try await save(source: UUID(1), named: "token", in: database)
    _ = try await save(source: UUID(2), named: "token", environment: Self.dev.id, in: database)

    let none = try await database.read { db in try SourcesRequest(spaceId: Space.defaultID).fetch(db) }
    try await database.write { db in try RequestEnvironmentStore.select(Self.dev.id, inSpace: Space.defaultID, db: db) }
    let dev = try await database.read { db in try SourcesRequest(spaceId: Space.defaultID).fetch(db) }
    try await database.write { db in try RequestEnvironmentStore.select(prod, inSpace: Space.defaultID, db: db) }
    let other = try await database.read { db in try SourcesRequest(spaceId: Space.defaultID).fetch(db) }

    #expect(none.map(\.source.id) == [UUID(1)])
    #expect(Set(dev.map(\.source.id)) == [UUID(1), UUID(2)])
    #expect(other.map(\.source.id) == [UUID(1)])
  }

  @Test
  func `the values a request is sent with are the picked environment's, then the shared ones`() async throws {
    let database = try LensDatabase.makeTemporary()
    let dev = UUID(50)
    try await database.write { db in
      try RequestEnvironmentStore.save(id: dev, name: "Dev", inSpace: Space.defaultID, db: db)
      for (id, name, value, environment) in [
        (UUID(51), "baseUrl", "https://api.example.com", UUID?.none),
        (UUID(52), "version", "v2", nil),
        (UUID(53), "baseUrl", "https://dev.example.com", dev),
      ] {
        try RequestVariableStore.set(
          id: id,
          name: name,
          value: value,
          isSecret: false,
          inSpace: Space.defaultID,
          environment: environment,
          at: 0,
          db: db,
        )
      }
    }

    let shared = try await database.read { db in try VariablesRequest(spaceId: Space.defaultID).fetch(db) }
    try await database.write { db in try RequestEnvironmentStore.select(dev, inSpace: Space.defaultID, db: db) }
    let picked = try await database.read { db in try VariablesRequest(spaceId: Space.defaultID).fetch(db) }

    #expect(shared.sendValues == ["baseUrl": "https://api.example.com", "version": "v2"])
    #expect(picked.sendValues == ["baseUrl": "https://dev.example.com", "version": "v2"])
    #expect(shared.environment == nil)
    #expect(shared.environmentVariables.isEmpty)
    #expect(picked.environment?.name == "Dev")
    #expect(picked.environmentVariables.map(\.value) == ["https://dev.example.com"])
    #expect(picked.shared.map(\.name) == ["baseUrl", "version"])
    #expect(picked.shared == shared.shared)
  }
}
