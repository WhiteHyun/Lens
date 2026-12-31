import ComposableArchitecture
import Foundation
import LensDatabase
import LensFoundation
import SpaceAccessClient
import SQLiteData
import Testing
@testable import SaveRequestFeature

@MainActor
struct SaveRequestFeatureTests {
  @Test
  func `saves go to the chip's pick, else the selected, else the last used collection`() {
    var state = SaveRequestFeature.State()
    state.collections = [collection(1, name: "Chosen"), collection(2, name: "Selected"), collection(3, name: "Last")]
    #expect(state.destinationID == nil)
    #expect(state.destinationName == "Untitled Collection")

    state.lastUsedCollectionID = UUID(3)
    #expect(state.destinationID == UUID(3))
    state.selectedCollectionID = UUID(2)
    #expect(state.destinationID == UUID(2))
    state.chosenCollectionID = UUID(1)
    #expect(state.destinationID == UUID(1))
    #expect(state.destinationName == "Chosen")

    state.collections.removeFirst()
    #expect(state.destinationID == UUID(2))
    state.collections.removeFirst()
    #expect(state.destinationID == UUID(3))
    state.collections.removeFirst()
    #expect(state.destinationID == nil)
  }

  @Test
  func `selecting another collection in Collections replaces the chip's pick`() async {
    var state = SaveRequestFeature.State()
    state.collections = [collection(1, name: "A"), collection(2, name: "B")]
    let store = makeStore(state)

    await store.send(.destinationChosen(UUID(1))) { $0.chosenCollectionID = UUID(1) }
    await store.send(.selectedCollectionChanged(nil))
    await store.send(.selectedCollectionChanged(UUID(2))) {
      $0.selectedCollectionID = UUID(2)
      $0.chosenCollectionID = nil
    }
  }

  @Test
  func `with nowhere to save, a request goes into a new Untitled Collection named for its path`() async throws {
    let database = try LensDatabase.makeTemporary()
    let defaults = try #require(UserDefaults(suiteName: "SaveRequestFeatureTests.\(UUID().uuidString)"))
    let request = RepeatableRequest(
      id: UUID(100),
      source: .transaction,
      name: "  ",
      method: "PATCH",
      urlString: "https://api.example.com/orders/1",
      headers: [OrderedRequestHeader(name: "X-Trace", value: "one")],
      body: Data([0x00, 0x01]),
    )
    let store = makeStore {
      $0.defaultDatabase = database
      $0.defaultAppStorage = defaults
    }

    await store.send(.saveRequested(request, origin: .traffic))
    let saved = SaveRequestFeature.Saved(
      sourceRequestID: request.id,
      requestID: UUID(0),
      requestName: "PATCH /orders/1",
      collectionID: UUID(1),
      collectionName: "Untitled Collection",
      origin: .traffic,
    )
    await store.receive(\.saveWritten) {
      $0.collections = [untitled(UUID(1))]
      $0.lastUsedCollectionID = UUID(1)
      $0.lastSaved = saved
    }
    await store.receive(\.delegate, .finished(.traffic, didSave: true))

    let stored = try await database.read { db in
      try (SavedRequestCollection.find(UUID(1)).fetchOne(db), SavedRequest.find(UUID(0)).fetchOne(db))
    }
    #expect(stored.0?.name == "Untitled Collection")
    #expect(stored.1?.name == "PATCH /orders/1")
    #expect(stored.1?.collectionId == UUID(1))
    #expect(stored.1?.bodyData == request.body)

    let next = makeStore {
      $0.defaultDatabase = database
      $0.defaultAppStorage = defaults
    }
    next.exhaustivity = .off(showSkippedAssertions: false)
    let task = await next.send(.task) { $0.lastUsedCollectionID = UUID(1) }
    await task.cancel()
  }

  @Test
  func `a request saves into the selected collection under its own name`() async throws {
    let database = try LensDatabase.makeTemporary()
    let api = collection(200, name: "API")
    try await database.write { db in try SavedRequestCollection.insert { api }.execute(db) }
    var state = SaveRequestFeature.State()
    state.collections = [api]
    state.selectedCollectionID = api.id
    let store = makeStore(state) { $0.defaultDatabase = database }

    await store.send(.saveRequested(request(name: " Create order "), origin: .requestWindow))
    await store.receive(\.saveWritten) {
      $0.lastUsedCollectionID = api.id
      $0.lastSaved = .init(
        sourceRequestID: UUID(50),
        requestID: UUID(0),
        requestName: "Create order",
        collectionID: api.id,
        collectionName: "API",
        origin: .requestWindow,
      )
    }
    await store.receive(\.delegate, .finished(.requestWindow, didSave: true))
    let names = try await database.read { db in try SavedRequest.fetchAll(db).map(\.name) }
    #expect(names == ["Create order"])
  }

  @Test
  func `a viewer can't save and Lens asks for fresh access`() async throws {
    let database = try LensDatabase.makeTemporary()
    let refreshes = LockIsolated<[UUID]>([])
    var state = SaveRequestFeature.State()
    state.access = .viewer
    let store = makeStore(state) {
      $0.defaultDatabase = database
      $0.spaceAccess = SpaceAccessClient(
        access: { _ in .viewer },
        requestRefresh: { id in refreshes.withValue { $0.append(id) } },
      )
    }

    await store.send(.saveRequested(request(), origin: .traffic)) {
      $0.alert = .saveFailed(WorkspaceMutationError.readOnly.localizedDescription)
    }
    await store.receive(\.delegate, .finished(.traffic, didSave: false))
    await store.send(.newCollectionMenuItemTapped)

    #expect(refreshes.value == [Space.defaultID, Space.defaultID])
    let counts = try await database.read { db in try (SavedRequestCollection.fetchCount(db), SavedRequest.fetchCount(db)) }
    #expect(counts == (0, 0))
  }

  @Test
  func `a shared save discloses credentials before it writes`() async throws {
    let database = try LensDatabase.makeTemporary()
    var state = SaveRequestFeature.State()
    state.access = .owner
    let store = makeStore(state) {
      $0.defaultDatabase = database
      $0.spaceAccess = .personal
    }

    await store.send(.saveRequested(request(), origin: .requestWindow)) {
      $0.awaitingDisclosure = .init(request: request(), origin: .requestWindow)
      $0.alert = .sharedSaveDisclosure
    }
    await store.send(.alert(.dismiss)) {
      $0.awaitingDisclosure = nil
      $0.alert = nil
    }
    await store.receive(\.delegate, .finished(.requestWindow, didSave: false))

    await store.send(.saveRequested(request(), origin: .requestWindow)) {
      $0.awaitingDisclosure = .init(request: request(), origin: .requestWindow)
      $0.alert = .sharedSaveDisclosure
    }
    await store.send(.alert(.presented(.sharedSaveConfirmed))) {
      $0.awaitingDisclosure = nil
      $0.alert = nil
    }
    await store.receive(\.saveWritten) {
      $0.collections = [untitled(UUID(1))]
      $0.lastUsedCollectionID = UUID(1)
      $0.lastSaved = .init(
        sourceRequestID: UUID(50),
        requestID: UUID(0),
        requestName: "Orders",
        collectionID: UUID(1),
        collectionName: "Untitled Collection",
        origin: .requestWindow,
      )
    }
    await store.receive(\.delegate, .finished(.requestWindow, didSave: true))
  }

  @Test
  func `a save a shared Space refused reports it and is not remembered`() async throws {
    let database = try LensDatabase.makeTemporary()
    var state = SaveRequestFeature.State()
    state.access = .editor
    state.awaitingDisclosure = .init(request: request(), origin: .traffic)
    state.alert = .sharedSaveDisclosure
    let store = makeStore(state) {
      $0.defaultDatabase = database
      $0.spaceAccess = SpaceAccessClient(
        access: { _ in .editor },
        requestRefresh: { _ in },
        workspaceMutationSettlement: { _ in .synchronized(.viewer) },
      )
    }

    await store.send(.alert(.presented(.sharedSaveConfirmed))) {
      $0.awaitingDisclosure = nil
      $0.alert = nil
    }
    await store.receive(\.saveWritten) {
      $0.alert = .saveFailed(WorkspaceMutationError.readOnly.localizedDescription)
      $0.refusedSaves = [UUID(50): .init(requestID: UUID(0), newCollectionID: UUID(1), createdAt: 0)]
    }
    await store.receive(\.delegate, .finished(.traffic, didSave: false))

    store.dependencies.spaceAccess = SpaceAccessClient(
      access: { _ in .editor },
      requestRefresh: { _ in },
      workspaceMutationSettlement: { _ in .synchronized(.editor) },
    )
    await store.send(.saveRequested(request(), origin: .traffic)) {
      $0.awaitingDisclosure = .init(request: request(), origin: .traffic)
      $0.alert = .sharedSaveDisclosure
    }
    await store.send(.alert(.presented(.sharedSaveConfirmed))) {
      $0.awaitingDisclosure = nil
      $0.alert = nil
    }
    await store.receive(\.saveWritten) {
      $0.refusedSaves = [:]
      $0.collections = [untitled(UUID(1))]
      $0.lastUsedCollectionID = UUID(1)
      $0.lastSaved = .init(
        sourceRequestID: UUID(50),
        requestID: UUID(0),
        requestName: "Orders",
        collectionID: UUID(1),
        collectionName: "Untitled Collection",
        origin: .traffic,
      )
    }
    await store.receive(\.delegate, .finished(.traffic, didSave: true))
    let counts = try await database.read { db in try (SavedRequestCollection.fetchCount(db), SavedRequest.fetchCount(db)) }
    #expect(counts == (1, 1))
  }

  @Test
  func `a shared save still waiting to sync counts as saved and says so`() async throws {
    let database = try LensDatabase.makeTemporary()
    let pending = "The change was saved on this Mac but has not synchronized yet. The network is unavailable."
    var state = SaveRequestFeature.State()
    state.access = .editor
    state.awaitingDisclosure = .init(request: request(), origin: .requestWindow)
    state.alert = .sharedSaveDisclosure
    let store = makeStore(state) {
      $0.defaultDatabase = database
      $0.spaceAccess = SpaceAccessClient(
        access: { _ in .editor },
        requestRefresh: { _ in },
        workspaceMutationSettlement: { _ in .pending("The network is unavailable.") },
      )
    }

    await store.send(.alert(.presented(.sharedSaveConfirmed))) {
      $0.awaitingDisclosure = nil
      $0.alert = nil
    }
    await store.receive(\.saveWritten) {
      $0.alert = .saveFailed(pending)
      $0.collections = [untitled(UUID(1))]
      $0.lastUsedCollectionID = UUID(1)
      $0.lastSaved = .init(
        sourceRequestID: UUID(50),
        requestID: UUID(0),
        requestName: "Orders",
        collectionID: UUID(1),
        collectionName: "Untitled Collection",
        origin: .requestWindow,
      )
    }
    await store.receive(\.delegate, .finished(.requestWindow, didSave: true))
  }

  @Test
  func `losing edit access or switching Space drops a save waiting on the disclosure`() async {
    var state = SaveRequestFeature.State()
    state.access = .owner
    state.awaitingDisclosure = .init(request: request(), origin: .requestWindow)
    state.alert = .sharedSaveDisclosure
    state.chosenCollectionID = UUID(9)
    let store = makeStore(state)

    await store.send(.workspaceAccessChanged(.viewer)) {
      $0.access = .viewer
      $0.awaitingDisclosure = nil
      $0.alert = nil
    }
    await store.receive(\.delegate, .finished(.requestWindow, didSave: false))

    await store.send(.activeSpaceChanged(UUID(10))) {
      $0.spaceId = UUID(10)
      $0.chosenCollectionID = nil
    }
  }

  @Test
  func `New Collection in the chip asks Collections to name a row`() async {
    var state = SaveRequestFeature.State()
    state.chosenCollectionID = UUID(1)
    let store = makeStore(state)

    await store.send(.newCollectionMenuItemTapped) { $0.chosenCollectionID = nil }
    await store.receive(\.delegate, .newCollectionRequested)
  }

  @Test
  func `first save keeps the URL template instead of the local environment value`() async throws {
    let database = try LensDatabase.makeTemporary()
    let store = makeStore { $0.defaultDatabase = database }
    store.exhaustivity = .off
    var draft = request()
    draft.urlString = "{{baseURL}}/orders?page={{page}}"
    await store.send(.saveRequested(draft, origin: .collections))
    await store.receive(\.saveWritten)
    let stored = try await database.read { db in try SavedRequest.find(UUID(0)).fetchOne(db) }
    #expect(stored?.urlString == draft.urlString)
  }

  @Test
  func `a request without a valid URL is not saved`() async {
    let store = makeStore()
    var noHost = request()
    noHost.urlString = "https://"

    await store.send(.saveRequested(noHost, origin: .requestWindow)) {
      $0.alert = .saveFailed(CollectionsError.invalidRequest.localizedDescription)
    }
    await store.receive(\.delegate, .finished(.requestWindow, didSave: false))
  }

  @Test
  func `a second save goes into the collection the first one made before the library lists it`() async throws {
    let database = try LensDatabase.makeTemporary()
    let store = makeStore { $0.defaultDatabase = database }
    store.exhaustivity = .off(showSkippedAssertions: false)

    await store.send(.saveRequested(request(name: "One"), origin: .traffic))
    await store.receive(\.saveWritten)
    let second = RepeatableRequest(
      id: UUID(51),
      source: .transaction,
      name: "Two",
      method: "GET",
      urlString: "https://api.example.com/orders",
    )
    await store.send(.saveRequested(second, origin: .traffic))
    await store.receive(\.saveWritten)

    let counts = try await database.read { db in try (SavedRequestCollection.fetchCount(db), SavedRequest.fetchCount(db)) }
    #expect(counts == (1, 2))
  }

  @Test
  func `a failed request insert rolls back its new collection`() async throws {
    let database = try LensDatabase.makeTemporary()
    let existing = collection(352, name: "Existing")
    let blocking = SavedRequest(
      id: UUID(0),
      collectionId: existing.id,
      name: "Blocking",
      method: "GET",
      urlString: "https://example.com",
      headersData: Data("[]".utf8),
      sortOrder: 0,
      createdAtTimeInterval: 0,
    )
    try await database.write { db in
      try SavedRequestCollection.insert { existing }.execute(db)
      try SavedRequest.insert { blocking }.execute(db)
    }
    let store = makeStore { $0.defaultDatabase = database }
    store.exhaustivity = .off(showSkippedAssertions: false)

    await store.send(.saveRequested(request(), origin: .traffic))
    await store.receive(\.saveFailed)
    #expect(store.state.alert != nil)
    let names = try await database.read { db in try SavedRequestCollection.fetchAll(db).map(\.name) }
    #expect(names == ["Existing"])
  }

  @Test
  func `a selection saves in order into one new Untitled Collection`() async throws {
    let database = try LensDatabase.makeTemporary()
    let api = collection(400, name: "API")
    try await database.write { db in try SavedRequestCollection.insert { api }.execute(db) }
    var state = SaveRequestFeature.State()
    state.collections = [api]
    state.selectedCollectionID = api.id
    let store = makeStore(state) { $0.defaultDatabase = database }
    let first = request(name: "")
    var second = request(name: "Second")
    second.urlString = "https://api.example.com/users"

    await store.send(.selectionSaveRequested([first, second]))
    await store.receive(\.selectionWritten) {
      $0.collections = [api, untitled(UUID(0))]
      $0.lastUsedCollectionID = UUID(0)
    }
    await store.receive(\.delegate, .collectionCreated(UUID(0)))

    let stored = try await database.read { db in
      try (
        SavedRequestCollection.find(UUID(0)).fetchOne(db),
        SavedRequest.where { $0.collectionId.eq(UUID(0)) }.order { $0.sortOrder }.fetchAll(db),
      )
    }
    #expect(stored.0?.name == "Untitled Collection")
    #expect(stored.0?.parentCollectionId == nil)
    #expect(stored.1.map(\.name) == ["GET /orders", "Second"])
    #expect(stored.1.map(\.id) == [UUID(1), UUID(2)])
  }

  @Test
  func `rows Lens couldn't send are left out of a selection, not the whole selection`() async throws {
    let database = try LensDatabase.makeTemporary()
    let store = makeStore { $0.defaultDatabase = database }
    var socket = request(name: "Socket")
    socket.urlString = "wss://api.example.com/live"

    await store.send(.selectionSaveRequested([socket, request()]))
    await store.receive(\.selectionWritten) {
      $0.collections = [untitled(UUID(0))]
      $0.lastUsedCollectionID = UUID(0)
    }
    await store.receive(\.delegate, .collectionCreated(UUID(0)))
    let names = try await database.read { db in try SavedRequest.fetchAll(db).map(\.name) }
    #expect(names == ["Orders"])

    await store.send(.selectionSaveRequested([socket])) {
      $0.alert = .saveFailed(CollectionsError.invalidRequest.localizedDescription)
    }
    await store.receive(\.delegate, .finished(.trafficSelection, didSave: false))
  }

  @Test
  func `a selection that fails part way leaves no collection behind`() async throws {
    let database = try LensDatabase.makeTemporary()
    let existing = collection(450, name: "Existing")
    let blocking = SavedRequest(
      id: UUID(2),
      collectionId: existing.id,
      name: "Blocking",
      method: "GET",
      urlString: "https://example.com",
      headersData: Data("[]".utf8),
      sortOrder: 0,
      createdAtTimeInterval: 0,
    )
    try await database.write { db in
      try SavedRequestCollection.insert { existing }.execute(db)
      try SavedRequest.insert { blocking }.execute(db)
    }
    let store = makeStore { $0.defaultDatabase = database }
    store.exhaustivity = .off(showSkippedAssertions: false)

    await store.send(.selectionSaveRequested([request(name: "One"), request(name: "Two")]))
    await store.receive(\.saveFailed)
    let rows = try await database.read { db in
      try (SavedRequestCollection.fetchAll(db).map(\.name), SavedRequest.fetchAll(db).map(\.name))
    }
    #expect(rows.0 == ["Existing"])
    #expect(rows.1 == ["Blocking"])
  }

  @Test
  func `a shared selection save asks first, and a viewer's is refused`() async {
    let refreshes = LockIsolated<[UUID]>([])
    var state = SaveRequestFeature.State()
    state.access = .owner
    let store = makeStore(state) {
      $0.spaceAccess = SpaceAccessClient(
        access: { _ in .owner },
        requestRefresh: { id in refreshes.withValue { $0.append(id) } },
      )
    }

    await store.send(.selectionSaveRequested([request()])) {
      $0.awaitingDisclosure = .init(selection: [request()])
      $0.alert = .sharedSaveDisclosure
    }
    await store.send(.alert(.dismiss)) {
      $0.awaitingDisclosure = nil
      $0.alert = nil
    }
    await store.receive(\.delegate, .finished(.trafficSelection, didSave: false))

    await store.send(.workspaceAccessChanged(.viewer)) { $0.access = .viewer }
    await store.send(.selectionSaveRequested([request()])) {
      $0.alert = .saveFailed(WorkspaceMutationError.readOnly.localizedDescription)
    }
    await store.receive(\.delegate, .finished(.trafficSelection, didSave: false))
    #expect(refreshes.value == [Space.defaultID])
  }

  private func untitled(_ id: UUID) -> SavedRequestCollection {
    SavedRequestCollection(
      id: id,
      spaceId: Space.defaultID,
      name: "Untitled Collection",
      sortOrder: .max,
      createdAtTimeInterval: 0,
    )
  }

  private func makeStore(
    _ state: SaveRequestFeature.State = SaveRequestFeature.State(),
    dependencies: @escaping (inout DependencyValues) -> Void = { _ in },
  ) -> TestStoreOf<SaveRequestFeature> {
    TestStore(initialState: state) {
      SaveRequestFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.date.now = Date(timeIntervalSinceReferenceDate: 0)
      $0.spaceAccess = .personal
      $0.defaultAppStorage = UserDefaults(suiteName: "SaveRequestFeatureTests.\(UUID().uuidString)")!
      dependencies(&$0)
    }
  }

  private func request(name: String = "Orders") -> RepeatableRequest {
    RepeatableRequest(
      id: UUID(50),
      source: .transaction,
      name: name,
      method: "GET",
      urlString: "https://api.example.com/orders",
    )
  }

  private func collection(_ number: Int, name: String) -> SavedRequestCollection {
    SavedRequestCollection(
      id: UUID(number),
      spaceId: Space.defaultID,
      name: name,
      sortOrder: number,
      createdAtTimeInterval: 0,
    )
  }
}
