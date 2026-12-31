import ComposableArchitecture
import Foundation
import LensDatabase
import LensFoundation
import SQLiteData
import Testing
import WorkspaceStoreClient
@testable import TrafficFeature

@MainActor
struct SaveTrafficVariableTests {
  private let space: UUID = Space.defaultID

  private func pick(
    _ kind: TrafficVariableSource.Kind = .requestHeader,
    name: String = "Authorization",
    value: String = "Bearer abc",
    expression: String?? = nil,
    isSentByLens: Bool = false,
    completedAt: Double? = 40,
  ) -> TrafficVariablePick {
    var selection = TrafficValueSelection(kind: kind, name: name, value: value)
    if let expression {
      selection.expression = expression
    }
    return TrafficVariablePick(
      id: UUID(100),
      selection: selection,
      host: "api.acme.test",
      path: "/v1/auth/login",
      isSentByLens: isSentByLens,
      completedAt: completedAt,
    )
  }

  private func state(_ pick: TrafficVariablePick, canEditSources: Bool = true) -> SaveTrafficVariable.State {
    SaveTrafficVariable.State(pick: pick, spaceID: space, canEditSources: canEditSources)
  }

  private func makeStore(
    _ state: SaveTrafficVariable.State,
    database: any DatabaseWriter,
  ) -> TestStoreOf<SaveTrafficVariable> {
    let store = TestStore(initialState: state) {
      SaveTrafficVariable()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.date.now = Date(timeIntervalSinceReferenceDate: 100)
      $0.defaultDatabase = database
    }
    store.exhaustivity = .off
    return store
  }

  @Test
  func `Authorization starts as token, Token Only, and any path`() {
    let state = state(pick())
    #expect(state.name == "token")
    #expect(state.value == "abc")
    #expect(!state.keepsUpdated)
    #expect(!state.onThisPathOnly)
    #expect(state.offersKeepUpdated)
    #expect(state.nameProblem == nil)
  }

  @Test
  func `Whole Value keeps the scheme, and a value without one has no choice`() {
    var state = state(pick())
    state.keepsTokenOnly = false
    #expect(state.value == "Bearer abc")
    #expect(self.state(pick(value: "abc")).value == "abc")
    #expect(self.state(pick(.requestCookie, name: "sid", value: "Bearer abc")).value == "Bearer abc")
  }

  @Test
  func `A value in a body starts on its path`() {
    #expect(state(pick(.responseJSON, name: "$.data.token", value: "abc")).onThisPathOnly)
    #expect(!state(pick(.query, name: "token", value: "abc")).onThisPathOnly)
  }

  @Test
  func `Keeping updated isn't offered for a request Lens sent, a read-only Space or a value no path reaches`() {
    #expect(!state(pick(isSentByLens: true)).offersKeepUpdated)
    #expect(!state(pick(), canEditSources: false).offersKeepUpdated)
    #expect(!state(pick(.responseJSON, value: "abc", expression: .some(nil))).offersKeepUpdated)
  }

  @Test
  func `A name needs a variable name's characters`() {
    var state = state(pick())
    state.name = "  "
    #expect(state.nameProblem == .empty)
    state.name = "my token"
    #expect(state.nameProblem == .invalid)
    state.name = " admin.token "
    #expect(state.nameProblem == nil)
  }

  @Test
  func `Saving once keeps the value and makes no source`() async throws {
    let database = try LensDatabase.makeTemporary()
    let store = makeStore(state(pick()), database: database)

    await store.send(.saveButtonTapped)
    await store.receive(\.saveFinished)
    #expect(store.state.saved == "token")

    let read = try await read(database)
    #expect(read.variables.map(\.name) == ["token"])
    #expect(read.variables.first?.value == "abc")
    #expect(read.variables.first?.isSecret == true)
    #expect(read.variables.first?.sourceHost == "api.acme.test")
    #expect(read.variables.first?.updatedAtTimeInterval == 100)
    #expect(read.sources.isEmpty)
  }

  @Test
  func `Keeping updated makes a source that is on and starts from the transaction's end`() async throws {
    let database = try LensDatabase.makeTemporary()
    var state = state(pick())
    state.keepsUpdated = true
    state.onThisPathOnly = true
    let store = makeStore(state, database: database)

    await store.send(.saveButtonTapped)
    await store.receive(\.saveFinished)

    let read = try await read(database)
    #expect(read.variables.first?.updatedAtTimeInterval == 40)
    let listed = try #require(read.sources.first)
    #expect(listed.isOn)
    #expect(listed.source.variable == "token")
    #expect(listed.source.host == "api.acme.test")
    #expect(listed.source.path == "/v1/auth/login")
    #expect(listed.source.kind == .requestHeader)
    #expect(listed.source.expression == "Authorization")
    #expect(listed.source.scheme == "Bearer")
  }

  @Test
  func `Whole Value makes a source without a scheme`() async throws {
    let database = try LensDatabase.makeTemporary()
    var state = state(pick())
    state.keepsUpdated = true
    state.keepsTokenOnly = false
    let store = makeStore(state, database: database)

    await store.send(.saveButtonTapped)
    await store.receive(\.saveFinished)

    let read = try await read(database)
    #expect(read.variables.first?.value == "Bearer abc")
    #expect(read.sources.first?.source.scheme == nil)
    #expect(read.sources.first?.source.path == nil)
  }

  @Test
  func `A name with another source says what it replaces, and the same source keeps its id`() async throws {
    let database = try LensDatabase.makeTemporary()
    var first = state(pick())
    first.keepsUpdated = true
    let firstStore = makeStore(first, database: database)
    await firstStore.send(.saveButtonTapped)
    await firstStore.receive(\.saveFinished)
    let made = try #require(try await read(database).sources.first?.source)

    var same = state(pick())
    same.keepsUpdated = true
    let sameStore = makeStore(same, database: database)
    await sameStore.send(.task)
    await sameStore.receive(\.loaded)
    #expect(sameStore.state.replacesValue)
    #expect(sameStore.state.replacedSource == nil)
    await sameStore.send(.saveButtonTapped)
    await sameStore.receive(\.saveFinished)
    #expect(try await read(database).sources.map(\.source.id) == [made.id])

    var other = state(pick(.requestCookie, name: "sid", value: "xyz"))
    other.name = "token"
    other.keepsUpdated = true
    let otherStore = makeStore(other, database: database)
    await otherStore.send(.task)
    await otherStore.receive(\.loaded)
    #expect(otherStore.state.replacedSource?.id == made.id)
    await otherStore.send(.saveButtonTapped)
    await otherStore.receive(\.saveFinished)
    let sources = try await read(database).sources
    #expect(sources.map(\.source.kind) == [.requestCookie])
    #expect(sources.first?.source.expression == "sid")
  }

  @Test
  func `A second Save waits for the first`() async throws {
    let database = try LensDatabase.makeTemporary()
    var state = state(pick())
    state.keepsUpdated = true
    let store = makeStore(state, database: database)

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

    await store.send(.saveButtonTapped)
    #expect(store.state.isSaving)
    await store.send(.saveButtonTapped)
    release.finish()
    await store.receive(\.saveFinished)
    await store.finish()
    #expect(writes.value == 1)

    #expect(store.state.saved == "token")
    #expect(!store.state.isSaving)
    #expect(try await read(database).sources.map(\.source.id) == [UUID(0)])
  }

  @Test
  func `A name that can't be used isn't saved`() async throws {
    let database = try LensDatabase.makeTemporary()
    var state = state(pick())
    state.name = "my token"
    let store = makeStore(state, database: database)

    await store.send(.saveButtonTapped)
    await store.finish()

    #expect(store.state.saved == nil)
    #expect(try await read(database).variables.isEmpty)
  }

  @Test
  func `The sheet starts in the environment picked, and the value and its source go there`() async throws {
    let database = try LensDatabase.makeTemporary()
    let dev = UUID(70)
    try await database.write { [space] db in
      try RequestEnvironmentStore.save(id: dev, name: "Dev", inSpace: space, db: db)
      try RequestEnvironmentStore.select(dev, inSpace: space, db: db)
      try RequestVariableStore.set(
        id: UUID(71),
        name: "token",
        value: "shared",
        isSecret: true,
        inSpace: space,
        environment: nil,
        at: 0,
        db: db,
      )
    }
    var state = state(pick())
    state.keepsUpdated = true
    let store = makeStore(state, database: database)

    await store.send(.task)
    await store.receive(\.loaded)
    #expect(store.state.environments.map(\.name) == ["Dev"])
    #expect(store.state.environmentID == dev)
    #expect(!store.state.replacesValue)
    await store.send(.binding(.set(\.environmentID, nil)))
    #expect(store.state.replacesValue)
    await store.send(.binding(.set(\.environmentID, dev)))

    await store.send(.saveButtonTapped)
    await store.receive(\.saveFinished)

    let read = try await read(database, environment: dev)
    #expect(read.variables.map(\.value) == ["abc"])
    #expect(read.sources.map(\.source.environmentID) == [dev])
    #expect(try await self.read(database).variables.map(\.value) == ["shared"])
  }

  @Test
  func `A source is replaced only in the layer the value goes in`() async throws {
    let database = try LensDatabase.makeTemporary()
    let dev = UUID(70)
    try await database.write { [space] db in
      try RequestEnvironmentStore.save(id: dev, name: "Dev", inSpace: space, db: db)
    }
    var first = state(pick())
    first.keepsUpdated = true
    let firstStore = makeStore(first, database: database)
    await firstStore.send(.saveButtonTapped)
    await firstStore.receive(\.saveFinished)

    var other = state(pick(.requestCookie, name: "sid", value: "xyz"))
    other.name = "token"
    other.keepsUpdated = true
    let store = makeStore(other, database: database)
    store.dependencies.uuid = .constant(UUID(90))
    await store.send(.task)
    await store.receive(\.loaded)
    #expect(store.state.environmentID == nil)
    #expect(store.state.replacedSource != nil)

    await store.send(.binding(.set(\.environmentID, dev)))
    #expect(store.state.replacedSource == nil)
    #expect(!store.state.replacesValue)
    await store.send(.saveButtonTapped)
    await store.receive(\.saveFinished)
    #expect(store.state.failure == nil)

    #expect(try await read(database).sources.map(\.source.kind) == [.requestHeader])
    #expect(try await read(database, environment: dev).sources.map(\.source.kind) == [.requestCookie])
  }

  private func read(
    _ database: any DatabaseWriter,
    environment: UUID? = nil,
  ) async throws -> (variables: [RequestVariableRecord], sources: [TrafficVariableSourceStore.Listed]) {
    try await database.read { [space] db in
      try (
        RequestVariableStore.variables(inSpace: space, environment: environment, db: db),
        TrafficVariableSourceStore.sources(inSpace: space, db: db).filter { $0.source.environmentID == environment },
      )
    }
  }
}
