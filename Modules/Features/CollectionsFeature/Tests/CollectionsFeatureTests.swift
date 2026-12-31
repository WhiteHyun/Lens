import AppShellClient
import ComposableArchitecture
import CustomDump
import EnvironmentsFeature
import Foundation
import LensDatabase
import LensFoundation
import ProxyControlClient
import ProxyEngine
import RequestSenderClient
import SpaceAccessClient
import SQLiteData
import TabStripUI
import Testing
import WorkspaceStoreClient
@testable import CollectionsFeature

@MainActor
struct CollectionsFeatureTests {
  @Test
  func `the library lists one Space's collections and requests and follows changes`() async throws {
    let database = try LensDatabase.makeTemporary()
    let other = Space(id: UUID(200), name: "Other", sortOrder: 1)
    let mine = collection(201, name: "Mine")
    let theirs = collection(202, in: other.id, name: "Theirs")
    let first = savedRequest(211, in: mine.id, name: "First")
    let theirsRequest = savedRequest(212, in: theirs.id, name: "Theirs")
    try await database.write { db in
      try SpaceRecord.insert { SpaceRecord(from: other) }.execute(db)
      try SavedRequestCollection.insert { [mine, theirs] }.execute(db)
      try SavedRequest.insert { [first, theirsRequest] }.execute(db)
      try RequestVariableRecord.insert {
        [
          RequestVariableRecord(
            id: UUID(221),
            spaceId: Space.defaultID,
            name: "token",
            value: "a",
            isSecret: true,
            updatedAtTimeInterval: 0,
          ),
          RequestVariableRecord(
            id: UUID(222),
            spaceId: other.id,
            name: "theirToken",
            value: "b",
            isSecret: true,
            updatedAtTimeInterval: 0,
          ),
        ]
      }
      .execute(db)
    }
    let preview = try await database.read { db in
      try CollectionsRequest(spaceId: other.id).sidebarPreview(db)
    }
    #expect(preview.collections == [theirs])
    #expect(preview.requests.map(\.name) == ["Theirs"])
    #expect(preview.requests.first?.urlString == "")
    #expect(preview.requests.first?.headersData.isEmpty == true)
    #expect(preview.templateVariables == nil)
    let store = makeStore { $0.defaultDatabase = database }

    let task = await store.send(.task)
    await store.receive(\.libraryLoaded) {
      $0.library = .init(
        collections: [mine],
        requests: [summary(first)],
        templateVariables: TemplateVariables(layers: ["token": .shared]),
      )
    }

    let second = savedRequest(213, in: mine.id, name: "Second", sortOrder: 1)
    try await database.write { db in try SavedRequest.insert { second }.execute(db) }
    await store.receive(\.libraryLoaded) {
      $0.library.requests = [summary(first), summary(second)]
    }
    await task.cancel()
  }

  @Test
  func `a click on a saved request opens it beside the list, and Open in New Window in the window`() async throws {
    let database = try LensDatabase.makeTemporary()
    let api = collection(301, name: "API")
    let stored = savedRequest(302, in: api.id, name: "Orders")
    try await database.write { db in
      try SavedRequestCollection.insert { api }.execute(db)
      try SavedRequest.insert { stored }.execute(db)
    }
    let store = makeStore(library: [api], [stored]) { $0.defaultDatabase = database }
    let request = try RepeatableRequest(savedRequest: stored)

    await store.send(.selectionChanged(.request(stored.id))) { $0.selection = .request(stored.id) }
    await store.receive(\.savedRequestLoaded)
    await store.receive(\.delegate, .openRequest(request, savedRequestSpaceId: Space.defaultID))

    await store.send(.openRequestButtonTapped(stored.id))
    await store.receive(\.savedRequestLoaded)
    await store.receive(\.delegate, .openRequest(request, savedRequestSpaceId: Space.defaultID))

    await store.send(.selectionChanged(nil)) { $0.selection = nil }
    await store.send(.selectionRestored(.request(stored.id))) {
      $0.selection = .request(stored.id)
      $0.rowToShow = .request(stored.id)
    }
    await store.finish()
    await store.send(.selectionRestored(.request(UUID(399)))) {
      $0.selection = nil
      $0.rowToShow = nil
    }

    await store.send(.openInNewWindowButtonTapped(stored.id))
    await store.receive(\.savedRequestLoadedForWindow)
    await store.receive(\.delegate, .openRequestInWindow(request, savedRequestSpaceId: Space.defaultID))
  }

  @Test
  func `a row that is still being read doesn't open over the tab chosen after it`() async throws {
    let database = try LensDatabase.makeTemporary()
    let api = collection(303, name: "API")
    let clicked = savedRequest(304, in: api.id, name: "Orders")
    let open = savedRequest(305, in: api.id, name: "Users", sortOrder: 1)
    try await database.write { db in
      try SavedRequestCollection.insert { api }.execute(db)
      try SavedRequest.insert { [clicked, open] }.execute(db)
    }
    let store = makeStore(library: [api], [clicked, open]) { $0.defaultDatabase = database }
    let reads = await holdReads(of: database)

    await store.send(.selectionChanged(.request(clicked.id))) { $0.selection = .request(clicked.id) }
    await store.send(.selectionRestored(.request(open.id))) {
      $0.selection = .request(open.id)
      $0.rowToShow = .request(open.id)
    }
    reads.signal()
    await store.finish()
  }

  @Test
  func `the row of a tab is shown again when it comes back after another one was opened`() async throws {
    let database = try LensDatabase.makeTemporary()
    let api = collection(306, name: "API")
    let orders = savedRequest(307, in: api.id, name: "Orders")
    let users = savedRequest(308, in: api.id, name: "Users", sortOrder: 1)
    try await database.write { db in
      try SavedRequestCollection.insert { api }.execute(db)
      try SavedRequest.insert { [orders, users] }.execute(db)
    }
    let store = makeStore(library: [api], [orders, users]) { $0.defaultDatabase = database }

    await store.send(.selectionRestored(.request(users.id))) {
      $0.selection = .request(users.id)
      $0.rowToShow = .request(users.id)
    }
    await store.send(.openRequestButtonTapped(orders.id)) {
      $0.selection = .request(orders.id)
      $0.rowToShow = nil
    }
    await store.receive(\.savedRequestLoaded)
    await store.receive(\.delegate.openRequest)
    await store.send(.selectionRestored(.request(users.id))) {
      $0.selection = .request(users.id)
      $0.rowToShow = .request(users.id)
    }
  }

  @Test
  func `a request selected while its Space couldn't be used opens once it can`() async throws {
    let database = try LensDatabase.makeTemporary()
    let api = collection(311, name: "API")
    let stored = savedRequest(312, in: api.id, name: "Orders")
    try await database.write { db in
      try SavedRequestCollection.insert { api }.execute(db)
      try SavedRequest.insert { stored }.execute(db)
    }
    var state = CollectionsFeature.State()
    state.access = .unavailable
    state.library = .init(collections: [api], requests: [summary(stored)])
    let store = makeStore(state) { $0.defaultDatabase = database }
    store.exhaustivity = .off

    await store.send(.selectionChanged(.request(stored.id)))
    await store.finish()

    await store.send(.workspaceAccessChanged(.personal))
    try await store.receive(
      \.delegate,
      .openRequest(RepeatableRequest(savedRequest: stored), savedRequestSpaceId: Space.defaultID),
    )
  }

  @Test
  func `Paste cURL opens the command as a new request, with its collection still selected`() async throws {
    let api = collection(321, name: "API")
    let stored = savedRequest(322, in: api.id, name: "Orders")
    var state = CollectionsFeature.State()
    state.library = .init(collections: [api], requests: [summary(stored)])
    state.selection = .collection(api.id)
    let store = makeStore(state)
    let curl = try CurlCommandParser.parse("curl -X POST https://example.com/users")

    await store.send(.curlPasted(curl))
    await store.receive(\.delegate, .openCurl(curl))

    store.exhaustivity = .off
    await store.send(.workspaceAccessChanged(.unavailable))
    await store.send(.curlPasted(curl)) {
      $0.alert = .collectionsFailed(WorkspaceMutationError.unavailable.localizedDescription)
    }
    await store.finish()
  }

  @Test
  func `an opened saved request brings its Save from Response rules`() async throws {
    let database = try LensDatabase.makeTemporary()
    let api = collection(301, name: "API")
    let stored = savedRequest(302, in: api.id, name: "Login")
    let rules = [VariableCapture(id: UUID(303), variable: "token", kind: .jsonPath, expression: "$.token")]
    try await database.write { db in
      try SavedRequestCollection.insert { api }.execute(db)
      try SavedRequest.insert { stored }.execute(db)
      try RequestVariableStore.setCaptures(rules, forRequest: stored.id, db: db)
    }
    let store = makeStore(library: [api], [stored]) { $0.defaultDatabase = database }

    await store.send(.openRequestButtonTapped(stored.id)) { $0.selection = .request(stored.id) }
    await store.receive(\.savedRequestLoaded)
    try await store.receive(
      \.delegate,
      .openRequest(RepeatableRequest(savedRequest: stored, captures: rules), savedRequestSpaceId: Space.defaultID),
    )
  }

  @Test
  func `New Request opens an empty request that belongs to no collection`() async {
    var state = CollectionsFeature.State()
    state.selection = .collection(UUID(1))
    let store = makeStore(state)
    let draft = RepeatableRequest(id: UUID(0), source: .new, name: "", method: "GET", urlString: "https://")

    await store.send(.newRequestButtonTapped)
    await store.receive(\.delegate, .openRequest(draft, savedRequestSpaceId: nil))
  }

  @Test
  func `New Request in a collection's menu opens there, whatever is selected`() async {
    let api = collection(331, name: "API")
    let users = collection(332, name: "Users", sortOrder: 1)
    let stored = savedRequest(333, in: api.id, name: "Orders")
    var state = CollectionsFeature.State()
    state.library = .init(collections: [api, users], requests: [summary(stored)])
    state.selection = .request(stored.id)
    let store = makeStore(state)
    let draft = RepeatableRequest(id: UUID(0), source: .new, name: "", method: "GET", urlString: "https://")

    await store.send(.newRequestInsideButtonTapped(users.id)) {
      $0.selection = .collection(users.id)
      $0.headersCollectionID = users.id
    }
    await store.receive(\.delegate, .openRequest(draft, savedRequestSpaceId: nil, destination: users.id))

    await store.send(.newRequestInsideButtonTapped(UUID(399)))
  }

  @Test
  func `capture drop saves and undoes exactly its own rows`() async throws {
    let db = try LensDatabase.makeTemporary()
    let parent = collection(441, name: "Parent")
    let original = savedRequest(440, in: parent.id, name: "Existing")
    try await db.write { db in
      try SavedRequestCollection.insert { parent }.execute(db)
      try SavedRequest.insert { original }.execute(db)
    }
    let store = makeStore(library: [parent], [original]) { $0.defaultDatabase = db }
    let rows = [450, 451].map { index in
      RepeatableRequest(
        id: UUID(index),
        source: .transaction,
        name: "POST /items",
        method: "POST",
        urlString: "https://example.org/items",
        headers: [.init(name: "X-ID", value: "\(index)")],
        body: Data("hello".utf8),
      )
    }
    await store.send(.dropRequests(rows, folder: parent.id, space: UUID(8), undo: false))
    await store.send(.dropRequests(rows, folder: parent.id, space: Space.defaultID, undo: false))
    await store.receive(\.mutationFinished) {
      $0.completedDrop = rows[0].id
      $0.expandedCollectionIDs = [parent.id]
    }
    let saved = try await db.read { db in try SavedRequest.fetchAll(db) }
    #expect(saved.count == 3)
    #expect(saved.first { $0.id == rows[1].id }?.bodyData == rows[1].body)
    await store.send(.dropRequests(rows, folder: parent.id, space: Space.defaultID, undo: true))
    await store.receive(\.mutationFinished)
    let remaining = try await db.read { db in try SavedRequest.fetchAll(db) }
    #expect(remaining == [original])
  }

  @Test
  func `undo preserves every copy when another editor has changed one`() async throws {
    let db = try LensDatabase.makeTemporary()
    let parent = collection(460, name: "Drops")
    let rows = [461, 462].map {
      RepeatableRequest(
        id: UUID($0),
        source: .transaction,
        name: "GET /items",
        method: "GET",
        urlString: "https://example.org/items",
        headers: [],
        body: nil,
      )
    }
    try await db.write { db in
      try SavedRequestCollection.insert { parent }.execute(db)
    }
    let store = makeStore(library: [parent], []) { $0.defaultDatabase = db }
    await store.send(.dropRequests(rows, folder: parent.id, space: Space.defaultID, undo: false))
    await store.receive(\.mutationFinished) {
      $0.completedDrop = rows[0].id
      $0.expandedCollectionIDs = [parent.id]
    }
    try await db.write { db in
      try SavedRequest.find(rows[1].id).update { $0.name = "Changed" }.execute(db)
    }
    await store.send(.dropRequests(rows, folder: parent.id, space: Space.defaultID, undo: true))
    await store.receive(\.mutationFailed) {
      $0.alert = .collectionsFailed(String(localized: "The saved requests have changed."))
    }
    let saved = try await db.read { db in try SavedRequest.fetchAll(db) }
    #expect(saved.count == 2)
    #expect(saved.first { $0.id == rows[1].id }?.name == "Changed")
  }

  @Test
  func `reveal expands the entire path and clears search`() async {
    let parent = collection(441, name: "Parent")
    var child = collection(442, name: "Child")
    child.parentCollectionId = parent.id
    let item = savedRequest(443, in: child.id, name: "GET /443")
    var state = CollectionsFeature.State()
    state.library = .init(collections: [parent, child], requests: [summary(item)])
    state.selection = .request(item.id)
    #expect(state.outline.collapsedAncestor(of: item.id) == parent.id)
    #expect(summary(item).outlineName == "/443")
    #expect(summary(savedRequest(444, in: child.id, name: "GET orders")).outlineName == "GET orders")
    state.expandedCollectionIDs = [parent.id]
    #expect(state.outline.collapsedAncestor(of: item.id) == child.id)
    state.searchText = "hidden"
    let store = makeStore(state)
    await store.send(.focusSavedRequest(item.id)) {
      $0.searchText = ""
      $0.expandedCollectionIDs = [parent.id, child.id]
    }
    #expect(store.state.outline.collapsedAncestor(of: item.id) == nil)
  }

  @Test
  func `a saved request opened from the command bar waits for the library to list it`() async throws {
    let database = try LensDatabase.makeTemporary()
    let api = collection(401, name: "API")
    let stored = savedRequest(402, in: api.id, name: "Orders")
    try await database.write { db in
      try SavedRequestCollection.insert { api }.execute(db)
      try SavedRequest.insert { stored }.execute(db)
    }
    let store = makeStore { $0.defaultDatabase = database }

    await store.send(.focusSavedRequest(stored.id)) { $0.pendingFocus = stored.id }
    await store.send(.libraryLoaded(.init(collections: [api], requests: [summary(stored)]))) {
      $0.library = .init(collections: [api], requests: [summary(stored)])
      $0.pendingFocus = nil
      $0.expandedCollectionIDs = [api.id]
      $0.selection = .request(stored.id)
    }
    await store.receive(\.savedRequestLoaded)
    await store.receive(\.delegate.openRequest)
  }

  @Test
  func `a saved request shown from the save toast is selected, which opens it`() async throws {
    let database = try LensDatabase.makeTemporary()
    let api = collection(411, name: "API")
    let stored = savedRequest(412, in: api.id, name: "Orders")
    try await database.write { db in
      try SavedRequestCollection.insert { api }.execute(db)
      try SavedRequest.insert { stored }.execute(db)
    }
    let store = makeStore(library: [api], [stored]) { $0.defaultDatabase = database }

    await store.send(.focusSavedRequest(stored.id)) {
      $0.expandedCollectionIDs = [api.id]
      $0.selection = .request(stored.id)
    }
    await store.receive(\.savedRequestLoaded)
    await store.receive(\.delegate.openRequest)
  }

  @Test
  func `back to the list deselects, and a collection selected stops a request being read`() async {
    let api = collection(421, name: "API")
    let stored = savedRequest(422, in: api.id, name: "Orders")
    var state = CollectionsFeature.State()
    state.library = .init(collections: [api], requests: [summary(stored)])
    state.selection = .collection(api.id)
    let store = makeStore(state)

    await store.send(.backButtonTapped) { $0.selection = nil }
    await store.finish()
  }

  @Test
  func `a selected request deleted elsewhere closes in the Request window`() async {
    let api = collection(501, name: "API")
    let stored = savedRequest(502, in: api.id, name: "Orders")
    var state = CollectionsFeature.State()
    state.library = .init(collections: [api], requests: [summary(stored)])
    state.selection = .request(stored.id)
    let store = makeStore(state)

    await store.send(.libraryLoaded(.init(collections: [api]))) {
      $0.library.requests = []
      $0.selection = nil
    }
    await store.receive(\.delegate.requestDeleted, stored.id)
  }

  @Test
  func `switching Space starts over with that Space's library`() async {
    let api = collection(601, name: "API")
    var state = CollectionsFeature.State()
    state.library = .init(collections: [api])
    state.selection = .collection(api.id)
    state.searchText = "orders"
    state.detailTab = .headers
    state.expandedCollectionIDs = [api.id]
    state.collectionEditor = CollectionEditor(id: api.id, mode: .rename, name: "API", originalName: "API")
    let store = makeStore(state)
    let other = UUID(602)

    await store.send(.activeSpaceChanged(other)) {
      $0.spaceId = other
      $0.environments.showSpace(other)
      $0.library = .init()
      $0.selection = nil
      $0.searchText = ""
      $0.detailTab = .auth
      $0.expandedCollectionIDs = []
      $0.collectionEditor = nil
    }
  }

  @Test
  func `a request or collection from another Space can't be opened, sent, copied or deleted`() async throws {
    let database = try LensDatabase.makeTemporary()
    let other = Space(id: UUID(700), name: "Other", sortOrder: 1)
    let api = collection(701, name: "API")
    let stored = savedRequest(702, in: api.id, name: "Orders")
    try await database.write { db in
      try SpaceRecord.insert { SpaceRecord(from: other) }.execute(db)
      try SavedRequestCollection.insert { api }.execute(db)
      try SavedRequest.insert { stored }.execute(db)
    }
    var state = CollectionsFeature.State()
    state.spaceId = other.id
    state.library = .init(collections: [api], requests: [summary(stored)])
    let store = makeStore(state) { $0.defaultDatabase = database }
    let unavailable = CollectionsError.collectionUnavailable.localizedDescription

    await store.send(.openRequestButtonTapped(stored.id)) { $0.selection = .request(stored.id) }
    await store.receive(\.savedRequestFailed) { $0.alert = .collectionsFailed(unavailable) }

    await store.send(.sendButtonTapped(stored.id)) { $0.sendingRequestID = stored.id }
    await store.receive(\.sendFinished) {
      $0.sendingRequestID = nil
      $0.alert = .sendFailed(unavailable)
    }

    await store.send(.copyAsCURLButtonTapped(stored.id))
    await store.receive(\.savedRequestFailed) { $0.alert = .collectionsFailed(unavailable) }

    await store.send(.deleteRequestButtonTapped(stored.id)) { $0.deletedItem = .request(stored.id) }
    await store.receive(\.mutationFailed) { $0.deletedItem = nil }

    await store.send(.deleteCollectionButtonTapped(api.id)) { $0.deletedItem = .collection(api.id) }
    await store.receive(\.mutationFailed) { $0.deletedItem = nil }

    let stillThere = try await database.read { db in
      try (SavedRequestCollection.find(api.id).fetchOne(db), SavedRequest.find(stored.id).fetchOne(db))
    }
    #expect(stillThere.0 != nil)
    #expect(stillThere.1 != nil)
  }

  @Test
  func `an unavailable Space refuses to open, send or copy a request before reading it`() async {
    let refreshes = LockIsolated<[UUID]>([])
    let api = collection(801, name: "API")
    let stored = savedRequest(802, in: api.id, name: "Credential")
    var state = CollectionsFeature.State()
    state.access = .unavailable
    state.library = .init(collections: [api], requests: [summary(stored)])
    let store = makeStore(state) {
      $0.spaceAccess = SpaceAccessClient(
        access: { _ in .unavailable },
        requestRefresh: { id in refreshes.withValue { $0.append(id) } },
      )
    }

    await store.send(.selectionChanged(.request(stored.id))) { $0.selection = .request(stored.id) }
    await store.send(.openRequestButtonTapped(stored.id)) {
      $0.alert = .collectionsFailed(WorkspaceMutationError.unavailable.localizedDescription)
    }
    await store.send(.sendButtonTapped(stored.id))
    await store.send(.startProxyAndSendButtonTapped(stored.id))
    await store.send(.copyAsCURLButtonTapped(stored.id))
    #expect(refreshes.value == [Space.defaultID, Space.defaultID, Space.defaultID, Space.defaultID])
  }

  @Test
  func `a read-only Space refuses every change before writing`() async {
    let refreshes = LockIsolated<[UUID]>([])
    let api = collection(901, name: "API")
    let stored = savedRequest(902, in: api.id, name: "Orders")
    var state = CollectionsFeature.State()
    state.access = .viewer
    state.library = .init(collections: [api], requests: [summary(stored)])
    state.collectionEditor = CollectionEditor(id: UUID(903), mode: .create, name: "")
    let store = makeStore(state) {
      $0.spaceAccess = SpaceAccessClient(
        access: { _ in .viewer },
        requestRefresh: { id in refreshes.withValue { $0.append(id) } },
        workspaceMutationCommitted: { _ in
          Issue.record("Nothing was written, so nothing should settle")
          return .viewer
        },
      )
    }
    let readOnly = WorkspaceMutationError.readOnly.localizedDescription

    await store.send(.collectionNameCommitted(id: UUID(903), name: "Blocked")) {
      $0.alert = .collectionsFailed(readOnly)
      $0.collectionEditor = nil
    }
    await store.send(.newCollectionButtonTapped)
    await store.send(.renameCollectionButtonTapped(api.id))
    await store.send(.renameRequestButtonTapped(stored.id))
    await store.send(.deleteCollectionButtonTapped(api.id))
    await store.send(.deleteRequestButtonTapped(stored.id))
    await store.send(.moveRequested(.request(stored.id), .init(collectionID: nil, index: 0)))
    #expect(refreshes.value.count == 7)

    await store.send(.newRequestButtonTapped)
    await store.receive(\.delegate.openRequest)
    #expect(refreshes.value.count == 7)
  }

  @Test
  func `losing edit access ends naming but keeps Send and Copy as cURL`() async throws {
    let database = try LensDatabase.makeTemporary()
    let api = collection(1001, name: "API")
    let stored = savedRequest(1002, in: api.id, name: "Orders")
    try await database.write { db in
      try SavedRequestCollection.insert { api }.execute(db)
      try SavedRequest.insert { stored }.execute(db)
    }
    var state = CollectionsFeature.State()
    state.library = .init(collections: [api], requests: [summary(stored)])
    state.collectionEditor = CollectionEditor(id: api.id, mode: .rename, name: "API", originalName: "API")
    let sent = LockIsolated<[RepeatableRequest]>([])
    let notices = LockIsolated<[SentNotice]>([])
    let copies = LockIsolated<[RepeatableRequest]>([])
    let store = makeStore(state) {
      $0.defaultDatabase = database
      $0.requestSender.send = { request, appliesRules, _ in
        #expect(appliesRules)
        sent.withValue { $0.append(request) }
        return nil
      }
      $0.requestSender.response = { _ in nil }
      $0.appShell.savedRequestSent = SentNotice.recorder(notices)
      $0.appShell.copyCURL = { request, _ in copies.withValue { $0.append(request) } }
    }

    await store.send(.workspaceAccessChanged(.viewer)) {
      $0.access = .viewer
      $0.environments.allowEditing(false)
      $0.collectionEditor = nil
    }
    await store.send(.sendButtonTapped(stored.id)) { $0.sendingRequestID = stored.id }
    await store.receive(\.sendLoaded)
    await store.receive(\.sendFinished) { $0.sendingRequestID = nil }
    await store.finish()
    #expect(try sent.value == [RepeatableRequest(savedRequest: stored)])
    expectNoDifference(notices.value, [SentNotice(name: "Orders", statusCode: nil, transactionID: UUID(0))])

    await store.send(.copyAsCURLButtonTapped(stored.id))
    await store.finish()
    expectNoDifference(copies.value, sent.value)
  }

  @Test
  func `Send fills the Space's variables and keeps what the response's rules find`() async throws {
    let database = try LensDatabase.makeTemporary()
    let api = collection(1201, name: "Auth")
    let stored = SavedRequest(
      id: UUID(1202),
      collectionId: api.id,
      name: "Login",
      method: "POST",
      urlString: "{{baseUrl}}/login",
      headersData: Data("[]".utf8),
      sortOrder: 0,
      createdAtTimeInterval: 0,
    )
    let rule = VariableCapture(id: UUID(1203), variable: "token", kind: .header, expression: "X-Token")
    try await database.write { db in
      try SavedRequestCollection.insert { api }.execute(db)
      try SavedRequest.insert { stored }.execute(db)
      try RequestVariableStore.setCaptures([rule], forRequest: stored.id, db: db)
      try RequestVariableStore.set(
        id: UUID(1204),
        name: "baseUrl",
        value: "https://api.example.com",
        isSecret: false,
        inSpace: Space.defaultID,
        environment: nil,
        at: 0,
        db: db,
      )
    }
    let sent = LockIsolated<[RepeatableRequest]>([])
    let notices = LockIsolated<[SentNotice]>([])
    var state = CollectionsFeature.State()
    state.library = .init(collections: [api], requests: [summary(stored)])
    let store = makeStore(state) {
      $0.defaultDatabase = database
      $0.requestSender.send = { request, _, _ in
        sent.withValue { $0.append(request) }
        return nil
      }
      $0.requestSender.response = { _ in
        CapturedResponse(statusCode: 200, headers: [OrderedRequestHeader(name: "X-Token", value: "abc123")], body: nil)
      }
      $0.appShell.savedRequestSent = SentNotice.recorder(notices)
    }

    await store.send(.sendButtonTapped(stored.id)) { $0.sendingRequestID = stored.id }
    await store.receive(\.sendLoaded)
    await store.receive(\.sendFinished) { $0.sendingRequestID = nil }
    await store.finish()

    expectNoDifference(notices.value, [SentNotice(name: "Login", statusCode: 200, transactionID: UUID(0))])
    #expect(sent.value.map(\.urlString) == ["https://api.example.com/login"])
    let token = try await database.read { db in
      try RequestVariableStore.variables(inSpace: Space.defaultID, environment: nil, db: db).first { $0.name == "token" }
    }
    #expect(token?.value == "abc123")
    #expect(token?.sourceRequestName == "Login")
  }

  @Test
  func `Send tells of the last send when a 401 was refreshed`() async throws {
    let database = try LensDatabase.makeTemporary()
    let api = collection(1251, name: "API")
    let refresh = savedRequest(1252, in: api.id, name: "Refresh")
    let orders = savedRequest(1253, in: api.id, name: "Orders", sortOrder: 1)
    let rule = VariableCapture(id: UUID(1254), variable: "token", kind: .header, expression: "X-Token")
    try await database.write { db in
      try SavedRequestCollection.insert { api }.execute(db)
      try SavedRequest.insert { [refresh, orders] }.execute(db)
      try CollectionHeaderStore.setHeaders(
        [OrderedRequestHeader(name: "Authorization", value: "Bearer {{token}}")],
        forCollection: api.id,
        db: db,
      )
      try CollectionRefreshStore.setRequest(refresh.id, forCollection: api.id, db: db)
      try RequestVariableStore.setCaptures([rule], forRequest: refresh.id, db: db)
    }
    let sent = LockIsolated<[UUID: RepeatableRequest]>([:])
    let order = LockIsolated<[UUID]>([])
    let notices = LockIsolated<[SentNotice]>([])
    let store = makeStore(library: [api], [refresh, orders]) {
      $0.defaultDatabase = database
      $0.requestSender.send = { request, _, id in
        sent.withValue { $0[id] = request }
        order.withValue { $0.append(id) }
        return nil
      }
      $0.requestSender.response = { id in
        let request = sent.value[id]
        if request?.urlString == refresh.urlString {
          return CapturedResponse(statusCode: 200, headers: [OrderedRequestHeader(name: "X-Token", value: "new")], body: nil)
        }
        let isAccepted = request?.headers.first?.value == "Bearer new"
        return CapturedResponse(statusCode: isAccepted ? 200 : 401, headers: [], body: nil)
      }
      $0.appShell.savedRequestSent = SentNotice.recorder(notices)
    }

    let isResent = { @Sendable (action: CollectionsFeature.Action) in
      guard case let .sendFinished(nil, refresh?) = action else { return false }
      return refresh.outcome == .resent
    }
    await store.send(.sendButtonTapped(orders.id)) { $0.sendingRequestID = orders.id }
    await store.receive(\.sendLoaded)
    await store.receive(isResent) { $0.sendingRequestID = nil }
    await store.finish()

    expectNoDifference(
      order.value.compactMap { sent.value[$0]?.urlString },
      [orders.urlString, refresh.urlString, orders.urlString],
    )
    let last = try #require(order.value.last)
    expectNoDifference(notices.value, [SentNotice(name: "Orders", statusCode: 200, transactionID: last)])
  }

  @Test
  func `a send that failed says why, and nothing says that it went out`() async throws {
    let (database, api, stored) = try await savedOrders()
    let store = makeStore(library: [api], [stored]) {
      $0.defaultDatabase = database
      $0.requestSender.send = { _, _, _ in "The connection was refused." }
      $0.appShell.savedRequestSent = { _, _, _ in Issue.record("It didn't go out") }
    }

    await store.send(.sendButtonTapped(stored.id)) { $0.sendingRequestID = stored.id }
    await store.receive(\.sendLoaded)
    await store.receive(\.sendFinished) {
      $0.sendingRequestID = nil
      $0.alert = .sendFailed("The connection was refused.")
    }
    await store.finish()
  }

  @Test
  func `Start Proxy and Send sends once the proxy runs`() async throws {
    let (database, api, stored) = try await savedOrders()
    let steps = LockIsolated<[String]>([])
    let store = makeStore(library: [api], [stored]) {
      $0.defaultDatabase = database
      $0.proxyControl.start = {
        steps.withValue { $0.append("start") }
        return nil
      }
      $0.requestSender.send = { _, _, _ in
        steps.withValue { $0.append("send") }
        return nil
      }
      $0.requestSender.response = { _ in nil }
      $0.appShell.savedRequestSent = { name, _, _ in steps.withValue { $0.append("tell of \(name)") } }
    }

    await store.send(.startProxyAndSendButtonTapped(stored.id)) { $0.sendingRequestID = stored.id }
    await store.receive(\.sendLoaded)
    await store.receive(\.proxyStartFinished)
    await store.receive(\.sendFinished) { $0.sendingRequestID = nil }
    await store.finish()
    expectNoDifference(steps.value, ["start", "send", "tell of Orders"])
  }

  @Test
  func `Start Proxy and Send sends nothing when its Space went while the proxy started`() async throws {
    let (database, api, stored) = try await savedOrders()
    let isStarted = AsyncStream.makeStream(of: Void.self)
    let store = makeStore(library: [api], [stored]) {
      $0.defaultDatabase = database
      $0.proxyControl.start = {
        for await _ in isStarted.stream {
          break
        }
        return nil
      }
      $0.requestSender.send = { _, _, _ in
        Issue.record("The Space can't be used any more")
        return nil
      }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)

    await store.send(.startProxyAndSendButtonTapped(stored.id))
    await store.receive(\.sendLoaded)
    await store.send(.workspaceAccessChanged(.unavailable))
    isStarted.continuation.yield()
    await store.receive(\.proxyStartFinished)
    await store.finish()
    #expect(store.state.sendingRequestID == nil)
    #expect(store.state.alert != nil)
  }

  @Test
  func `Start Proxy and Send says why the proxy couldn't start, and sends nothing`() async throws {
    let (database, api, stored) = try await savedOrders()
    let store = makeStore(library: [api], [stored]) {
      $0.defaultDatabase = database
      $0.proxyControl.start = { "Port 9090 is in use." }
      $0.requestSender.send = { _, _, _ in
        Issue.record("The proxy isn't running")
        return nil
      }
    }

    await store.send(.startProxyAndSendButtonTapped(stored.id)) { $0.sendingRequestID = stored.id }
    await store.receive(\.sendLoaded)
    await store.receive(\.proxyStartFinished) {
      $0.sendingRequestID = nil
      $0.alert = .proxyStartFailed("Port 9090 is in use.")
    }
    await store.finish()
  }

  @Test
  func `the list's Send asks before a change goes to an environment that asks`() async throws {
    let database = try LensDatabase.makeTemporary()
    let api = collection(1301, name: "Orders")
    let stored = SavedRequest(
      id: UUID(1302),
      collectionId: api.id,
      name: "Create",
      method: "POST",
      urlString: "{{baseUrl}}/orders",
      headersData: Data("[]".utf8),
      sortOrder: 0,
      createdAtTimeInterval: 0,
    )
    let dev = UUID(1303)
    let prod = UUID(1304)
    try await database.write { db in
      try SavedRequestCollection.insert { api }.execute(db)
      try SavedRequest.insert { stored }.execute(db)
      for (id, name, value) in [(dev, "Dev", "https://dev.example.com"), (prod, "Prod", "https://api.example.com")] {
        try RequestEnvironmentStore.save(id: id, name: name, inSpace: Space.defaultID, db: db)
        try RequestVariableStore.set(
          id: UUID(),
          name: "baseUrl",
          value: value,
          isSecret: false,
          inSpace: Space.defaultID,
          environment: id,
          at: 0,
          db: db,
        )
      }
      try RequestEnvironmentStore.select(prod, inSpace: Space.defaultID, db: db)
    }
    let sent = LockIsolated<[String]>([])
    let starts = LockIsolated(0)
    let copies = LockIsolated<[String]>([])
    var state = CollectionsFeature.State()
    state.library = .init(collections: [api], requests: [summary(stored)])
    let store = makeStore(state) {
      $0.defaultDatabase = database
      $0.proxyControl.start = {
        starts.withValue { $0 += 1 }
        return nil
      }
      $0.requestSender.send = { request, _, _ in
        sent.withValue { $0.append(request.urlString) }
        return nil
      }
      $0.requestSender.response = { _ in nil }
      $0.appShell.savedRequestSent = { _, _, _ in }
      $0.appShell.copyCURL = { request, _ in copies.withValue { $0.append(request.urlString) } }
    }
    let environment = SendEnvironment(
      id: prod,
      question: .init(environmentName: "Prod", request: "POST https://api.example.com/orders"),
    )
    let request = try RepeatableRequest(savedRequest: stored)
    let question = try AlertState<CollectionsFeature.Alert>.sendQuestion(
      #require(environment.question),
      action: .sendConfirmed(request, environment, startsProxy: false),
    )

    await store.send(.copyAsCURLButtonTapped(stored.id))
    await store.finish()
    expectNoDifference(copies.value, ["https://api.example.com/orders"])

    await store.send(.sendButtonTapped(stored.id)) { $0.sendingRequestID = stored.id }
    await store.receive(\.sendLoaded) {
      $0.sendingRequestID = nil
      $0.alert = question
    }
    await store.send(.alert(.dismiss)) { $0.alert = nil }
    #expect(sent.value.isEmpty)

    let startQuestion = try AlertState<CollectionsFeature.Alert>.sendQuestion(
      #require(environment.question),
      action: .sendConfirmed(request, environment, startsProxy: true),
    )
    await store.send(.startProxyAndSendButtonTapped(stored.id)) { $0.sendingRequestID = stored.id }
    await store.receive(\.sendLoaded) {
      $0.sendingRequestID = nil
      $0.alert = startQuestion
    }
    #expect(starts.value == 0)
    await store.send(.alert(.presented(.sendConfirmed(request, environment, startsProxy: true)))) {
      $0.alert = nil
      $0.sendingRequestID = stored.id
    }
    await store.receive(\.proxyStartFinished)
    await store.receive(\.sendFinished) { $0.sendingRequestID = nil }
    await store.finish()
    #expect(starts.value == 1)

    await store.send(.sendButtonTapped(stored.id)) { $0.sendingRequestID = stored.id }
    await store.receive(\.sendLoaded) {
      $0.sendingRequestID = nil
      $0.alert = question
    }
    try await database.write { db in try RequestEnvironmentStore.select(dev, inSpace: Space.defaultID, db: db) }
    await store.send(.alert(.presented(.sendConfirmed(request, environment, startsProxy: false)))) {
      $0.alert = nil
      $0.sendingRequestID = stored.id
    }
    await store.receive(\.sendFinished) { $0.sendingRequestID = nil }
    await store.finish()
    #expect(starts.value == 1)
    #expect(sent.value == ["https://api.example.com/orders", "https://api.example.com/orders"])
  }

  @Test
  func `Copy as cURL has what the collections share, and a variable without a value as written`() async throws {
    let (database, api, stored) = try await savedOrders()
    try await database.write { db in
      try CollectionHeaderStore.setHeaders(
        [OrderedRequestHeader(name: "X-Trace", value: "{{trace}}")],
        forCollection: api.id,
        db: db,
      )
      try RequestAuthStore.setAuth(.bearer(token: "{{token}}"), forCollection: api.id, db: db)
      try RequestVariableStore.set(
        id: UUID(1353),
        name: "token",
        value: "abc123",
        isSecret: true,
        inSpace: Space.defaultID,
        environment: nil,
        at: 0,
        db: db,
      )
    }
    let copies = LockIsolated<[RepeatableRequest]>([])
    let store = makeStore(library: [api], [stored]) {
      $0.defaultDatabase = database
      $0.appShell.copyCURL = { request, _ in copies.withValue { $0.append(request) } }
    }

    await store.send(.copyAsCURLButtonTapped(stored.id))
    await store.finish()

    var copied = try RepeatableRequest(savedRequest: stored)
    copied.headers = [
      OrderedRequestHeader(name: "Authorization", value: "Bearer abc123"),
      OrderedRequestHeader(name: "X-Trace", value: "{{trace}}"),
    ]
    expectNoDifference(copies.value, [copied])
  }

  @Test
  func `a request without an address isn't copied`() async {
    let api = collection(1361, name: "API")
    let stored = SavedRequest(
      id: UUID(1362),
      collectionId: api.id,
      name: "Untitled",
      method: "GET",
      urlString: "https://",
      headersData: Data("[]".utf8),
      sortOrder: 0,
      createdAtTimeInterval: 0,
    )
    let store = makeStore(library: [api], [stored]) {
      $0.appShell.copyCURL = { _, _ in Issue.record("There is nothing to copy") }
    }

    await store.send(.copyAsCURLButtonTapped(stored.id))
    await store.finish()
  }

  private func savedOrders() async throws -> (any DatabaseWriter, SavedRequestCollection, SavedRequest) {
    let database = try LensDatabase.makeTemporary()
    let api = collection(1351, name: "API")
    let stored = savedRequest(1352, in: api.id, name: "Orders")
    try await database.write { db in
      try SavedRequestCollection.insert { api }.execute(db)
      try SavedRequest.insert { stored }.execute(db)
    }
    return (database, api, stored)
  }

  @Test
  func `deleting a collection takes what it holds, and Undo shows it as it was`() async throws {
    let database = try LensDatabase.makeTemporary()
    let api = collection(1101, name: "Delete me")
    let child = savedRequest(1102, in: api.id, name: "Child")
    try await database.write { db in
      try SavedRequestCollection.insert { api }.execute(db)
      try SavedRequest.insert { child }.execute(db)
    }
    var state = CollectionsFeature.State()
    state.library = .init(collections: [api], requests: [summary(child)])
    state.expandedCollectionIDs = [api.id]
    state.selection = .request(child.id)
    let offered = LockIsolated<[(DeletedRequests, RequestDeletion)]>([])
    let store = makeStore(state) {
      $0.defaultDatabase = database
      $0.defaultAppStorage = .inMemory
      $0[WorkspaceStoreClient.self] = .writing(to: database)
      $0.deletedRequests.offerUndo = { deleted, deletion in offered.withValue { $0.append((deleted, deletion)) } }
    }
    let rows: @Sendable (Database) throws -> [Int] = { db in
      try [SavedRequestCollection.fetchCount(db), SavedRequest.fetchCount(db)]
    }

    await store.send(.deleteCollectionButtonTapped(api.id)) { $0.deletedItem = .collection(api.id) }
    await store.receive(\.mutationFinished) { $0.expandedCollectionIDs = [] }
    await store.finish()
    #expect(try await database.read(rows) == [0, 0])
    let (deleted, deletion) = try #require(offered.value.first)
    #expect(deleted.shown == .init(selection: .request(child.id), expanded: [api.id]))
    await store.send(.libraryLoaded(.init())) {
      $0.library = .init()
      $0.selection = nil
      $0.deletedItem = nil
    }
    await store.receive(\.delegate.requestDeleted, child.id)

    let commit = try await deletion.restore(deleted.removed)
    #expect(try await database.read(rows) == [1, 1])
    store.exhaustivity = .off
    await store.send(.restored(deleted, commit)) { $0.pendingRestore = deleted }
    await store.send(.libraryLoaded(.init(collections: [api], requests: [summary(child)]))) {
      $0.pendingRestore = nil
      $0.expandedCollectionIDs = [api.id]
      $0.selection = .request(child.id)
    }
    await store.receive(\.delegate.requestsRestored, [child.id])
    await store.receive(\.delegate.openRequest)
  }

  @Test
  func `what Undo brought back is in sight, also after a search that would hide it`() async {
    let api = collection(1111, name: "API")
    let stored = savedRequest(1112, in: api.id, name: "Orders")
    let other = savedRequest(1113, in: api.id, name: "Login", sortOrder: 1)
    var state = CollectionsFeature.State()
    state.library = .init(collections: [api], requests: [summary(stored), summary(other)])
    state.selection = .request(other.id)
    state.searchText = "log"
    let store = makeStore(state) { $0.defaultAppStorage = .inMemory }
    let removed = RemovedRequests(
      item: .request(stored.id),
      spaceID: Space.defaultID,
      parentCollectionID: api.id,
      requests: [stored],
    )

    await store.send(.restored(DeletedRequests(removed, shown: .init()), .committed)) {
      $0.searchText = ""
      $0.expandedCollectionIDs = [api.id]
      $0.rowToShow = .request(stored.id)
    }
    await store.receive(\.delegate.requestsRestored, [stored.id])
  }

  @Test
  func `headers typed a moment ago come back with their collection`() async throws {
    let database = try LensDatabase.makeTemporary()
    let api = collection(1121, name: "API")
    try await database.write { db in try SavedRequestCollection.insert { api }.execute(db) }
    var state = CollectionsFeature.State()
    state.library = .init(collections: [api])
    state.selection = .collection(api.id)
    state.headersCollectionID = api.id
    state.headerRows = [HeaderField(id: UUID(1), name: "X-Team", value: "a")]
    state.hasUnsavedHeaders = true
    let offered = LockIsolated<[DeletedRequests]>([])
    let store = makeStore(state) {
      $0.defaultDatabase = database
      $0.deletedRequests.offerUndo = { deleted, _ in offered.withValue { $0.append(deleted) } }
    }
    store.exhaustivity = .off

    await store.send(.deleteCollectionButtonTapped(api.id))
    await store.finish()
    #expect(offered.value.first?.removed.headers.count == 1)
  }

  @Test
  func `deleting a request keeps its collection`() async throws {
    let database = try LensDatabase.makeTemporary()
    let api = collection(1201, name: "Keep me")
    let stored = savedRequest(1202, in: api.id, name: "Delete me")
    try await database.write { db in
      try SavedRequestCollection.insert { api }.execute(db)
      try SavedRequest.insert { stored }.execute(db)
    }
    var state = CollectionsFeature.State()
    state.library = .init(collections: [api], requests: [summary(stored)])
    let store = makeStore(state) { $0.defaultDatabase = database }

    await store.send(.deleteRequestButtonTapped(stored.id)) { $0.deletedItem = .request(stored.id) }
    await store.receive(\.mutationFinished)
    await store.send(.deleteRequestButtonTapped(stored.id))

    let stillThere = try await database.read { db in
      try (SavedRequestCollection.find(api.id).fetchOne(db), SavedRequest.find(stored.id).fetchOne(db))
    }
    #expect(stillThere.0 != nil)
    #expect(stillThere.1 == nil)

    let removed = RemovedRequests(
      item: .request(stored.id),
      spaceID: Space.defaultID,
      parentCollectionID: api.id,
      requests: [stored],
    )
    store.exhaustivity = .off
    await store.send(.restored(DeletedRequests(removed, shown: .init()), .committed)) { $0.deletedItem = nil }
  }

  @Test
  func `a new collection inside another opens both, and they stay open next time`() async throws {
    let database = try LensDatabase.makeTemporary()
    let defaults = try #require(UserDefaults(suiteName: "CollectionsFeatureTests.\(UUID().uuidString)"))
    let api = collection(1301, name: "API")
    try await database.write { db in try SavedRequestCollection.insert { api }.execute(db) }
    var state = CollectionsFeature.State()
    state.library = .init(collections: [api])
    let store = makeStore(state) {
      $0.defaultDatabase = database
      $0.defaultAppStorage = defaults
    }

    await store.send(.newCollectionInsideButtonTapped(api.id)) {
      $0.expandedCollectionIDs = [api.id]
      $0.collectionEditor = CollectionEditor(id: UUID(0), mode: .create, name: "", parentID: api.id)
    }
    await store.send(.collectionNameCommitted(id: UUID(0), name: "  Orders  ")) {
      $0.collectionEditor?.name = "Orders"
      $0.collectionEditor?.isSaving = true
    }
    await store.receive(\.mutationFinished) {
      $0.expandedCollectionIDs = [UUID(0), api.id]
      $0.selection = .collection(UUID(0))
    }
    let created = try await database.read { db in try SavedRequestCollection.find(UUID(0)).fetchOne(db) }
    let orders = try #require(created)
    await store.send(.libraryLoaded(.init(collections: [api, orders]))) {
      $0.library.collections = [api, orders]
      $0.collectionEditor = nil
      $0.headersCollectionID = orders.id
    }
    let names = try await database.read { db in
      try SavedRequestCollection.where { $0.parentCollectionId.eq(api.id) }.fetchAll(db).map(\.name)
    }
    #expect(names == ["Orders"])

    let next = makeStore {
      $0.defaultDatabase = database
      $0.defaultAppStorage = defaults
    }
    next.exhaustivity = .off(showSkippedAssertions: false)
    let task = await next.send(.task) { $0.expandedCollectionIDs = [UUID(0), api.id] }
    await task.cancel()
  }

  @Test
  func `moving a request into a collection opens that collection`() async throws {
    let database = try LensDatabase.makeTemporary()
    let api = collection(1401, name: "API")
    let orders = collection(1402, name: "Orders", sortOrder: 1)
    let stored = savedRequest(1403, in: api.id, name: "Create order")
    try await database.write { db in
      try SavedRequestCollection.insert { [api, orders] }.execute(db)
      try SavedRequest.insert { stored }.execute(db)
    }
    var state = CollectionsFeature.State()
    state.library = .init(collections: [api, orders], requests: [summary(stored)])
    let store = makeStore(state) { $0.defaultDatabase = database }

    await store.send(.moveRequested(.request(stored.id), .init(collectionID: orders.id, index: 0)))
    await store.receive(\.mutationFinished) { $0.expandedCollectionIDs = [orders.id] }

    let collectionID = try await database.read { db in try SavedRequest.find(stored.id).fetchOne(db)?.collectionId }
    #expect(collectionID == orders.id)
  }

  @Test
  func `moving a request into a collection inside a closed one opens both`() async throws {
    let database = try LensDatabase.makeTemporary()
    let api = collection(1404, name: "API")
    let orders = collection(1405, name: "Orders", inside: api.id)
    let health = collection(1406, name: "Health", sortOrder: 1)
    let stored = savedRequest(1407, in: health.id, name: "Ping")
    try await database.write { db in
      try SavedRequestCollection.insert { [api, orders, health] }.execute(db)
      try SavedRequest.insert { stored }.execute(db)
    }
    var state = CollectionsFeature.State()
    state.library = .init(collections: [api, orders, health], requests: [summary(stored)])
    let store = makeStore(state) { $0.defaultDatabase = database }

    await store.send(.moveRequested(.request(stored.id), .init(collectionID: orders.id, index: 0)))
    await store.receive(\.mutationFinished) { $0.expandedCollectionIDs = [orders.id, api.id] }
  }

  @Test
  func `a write that settles after a Space switch leaves the new Space's outline alone`() async {
    var state = CollectionsFeature.State()
    state.spaceId = UUID(1501)
    let store = makeStore(state)

    await store.send(.mutationFinished(.moved(into: UUID(1502)), .committed, spaceId: Space.defaultID))
  }

  @Test
  func `New Collection names a row inside the selected collection before writing anything`() async throws {
    let database = try LensDatabase.makeTemporary()
    let api = collection(1601, name: "API")
    let orders = savedRequest(1602, in: api.id, name: "Orders")
    var state = CollectionsFeature.State()
    state.library = .init(collections: [api], requests: [summary(orders)])
    state.selection = .request(orders.id)
    state.searchText = "orders"
    let store = makeStore(state) { $0.defaultDatabase = database }

    await store.send(.newCollectionButtonTapped) {
      $0.searchText = ""
      $0.expandedCollectionIDs = [api.id]
      $0.collectionEditor = CollectionEditor(id: UUID(0), mode: .create, name: "", parentID: api.id)
    }
    #expect(store.state.outline.rows.map(\.item) == [.collection(api.id), .request(orders.id), .collection(UUID(0))])
    #expect(store.state.collection(UUID(0))?.parentCollectionId == api.id)
    let count = try await database.read { db in try SavedRequestCollection.fetchCount(db) }
    #expect(count == 0)

    await store.send(.selectionChanged(.collection(UUID(0)))) { $0.selection = .collection(UUID(0)) }
    await store.send(.collectionNameCancelled(id: UUID(0))) {
      $0.collectionEditor = nil
      $0.selection = nil
    }
    #expect(store.state.outline.rows.count == 2)
  }

  @Test
  func `New Collection with nothing selected names a row at the top level`() async {
    let store = makeStore()

    await store.send(.newCollectionButtonTapped) {
      $0.collectionEditor = CollectionEditor(id: UUID(0), mode: .create, name: "")
    }
    #expect(store.state.outline.rows.map(\.item) == [.collection(UUID(0))])
  }

  @Test
  func `a new collection left without a name is Untitled Collection`() async throws {
    let database = try LensDatabase.makeTemporary()
    let store = makeStore { $0.defaultDatabase = database }

    await store.send(.newCollectionButtonTapped) {
      $0.collectionEditor = CollectionEditor(id: UUID(0), mode: .create, name: "")
    }
    await store.send(.collectionNameCommitted(id: UUID(0), name: "   ")) {
      $0.collectionEditor?.name = "Untitled Collection"
      $0.collectionEditor?.isSaving = true
    }
    await store.receive(\.mutationFinished) {
      $0.expandedCollectionIDs = [UUID(0)]
      $0.selection = .collection(UUID(0))
    }
    let names = try await database.read { db in try SavedRequestCollection.fetchAll(db).map(\.name) }
    #expect(names == ["Untitled Collection"])
  }

  @Test
  func `an emptied or unchanged rename keeps the old name without writing`() async {
    let api = collection(1701, name: "API")
    var state = CollectionsFeature.State()
    state.library = .init(collections: [api])
    let store = makeStore(state)
    let editor = CollectionEditor(id: api.id, mode: .rename, name: "API", originalName: "API")

    await store.send(.renameCollectionButtonTapped(api.id)) { $0.collectionEditor = editor }
    await store.send(.collectionNameCommitted(id: api.id, name: "  ")) { $0.collectionEditor = nil }
    await store.send(.renameCollectionButtonTapped(api.id)) { $0.collectionEditor = editor }
    await store.send(.collectionNameCommitted(id: api.id, name: "API ")) { $0.collectionEditor = nil }
    await store.send(.renameCollectionButtonTapped(api.id)) { $0.collectionEditor = editor }
    await store.send(.collectionNameCancelled(id: api.id)) { $0.collectionEditor = nil }
  }

  @Test
  func `a request rename changes only its name and cancel preserves the old row`() async throws {
    let database = try LensDatabase.makeTemporary()
    let folder = collection(1871, name: "API")
    let request = savedRequest(1872, in: folder.id, name: "Orders")
    try await database.write { db in
      try SavedRequestCollection.insert { folder }.execute(db)
      try SavedRequest.insert { request }.execute(db)
    }
    let store = makeStore(library: [folder], [request]) { $0.defaultDatabase = database }
    let editor = CollectionEditor(id: request.id, mode: .renameRequest, name: "Orders", originalName: "Orders")
    await store.send(.renameRequestButtonTapped(request.id)) { $0.collectionEditor = editor }
    await store.send(.collectionNameCancelled(id: request.id)) { $0.collectionEditor = nil }
    await store.send(.renameRequestButtonTapped(request.id)) { $0.collectionEditor = editor }
    await store.send(.collectionNameCommitted(id: request.id, name: " Orders ")) { $0.collectionEditor = nil }
    await store.send(.renameRequestButtonTapped(request.id)) { $0.collectionEditor = editor }
    await store.send(.collectionNameCommitted(id: request.id, name: "  Recent  ")) {
      $0.collectionEditor?.name = "Recent"
      $0.collectionEditor?.isSaving = true
    }
    await store.receive(\.mutationFinished)
    await store.receive(.delegate(.requestRenamed(id: request.id, name: "Recent", spaceId: Space.defaultID)))
    var renamed = request
    renamed.name = "Recent"
    let row = try await database.read { db in try SavedRequest.find(request.id).fetchOne(db) }
    #expect(row == renamed)
    let library = CollectionsRequest.Value(collections: [folder], requests: [summary(renamed)])
    await store.send(.libraryLoaded(library)) {
      $0.library = library
      $0.collectionEditor = nil
    }
  }

  @Test
  func `a rename writes the new name`() async throws {
    let database = try LensDatabase.makeTemporary()
    let api = collection(1801, name: "API")
    try await database.write { db in try SavedRequestCollection.insert { api }.execute(db) }
    var state = CollectionsFeature.State()
    state.library = .init(collections: [api])
    let store = makeStore(state) { $0.defaultDatabase = database }

    await store.send(.renameCollectionButtonTapped(api.id)) {
      $0.collectionEditor = CollectionEditor(id: api.id, mode: .rename, name: "API", originalName: "API")
    }
    await store.send(.collectionNameCommitted(id: api.id, name: "Payments")) {
      $0.collectionEditor?.name = "Payments"
      $0.collectionEditor?.isSaving = true
    }
    await store.receive(\.mutationFinished)
    let renamed = try await database.read { db in try SavedRequestCollection.find(api.id).fetchOne(db) }
    #expect(renamed?.name == "Payments")
    await store.send(.libraryLoaded(.init(collections: [api])))
    try await store.send(.libraryLoaded(.init(collections: [#require(renamed)]))) {
      $0.library.collections = try [#require(renamed)]
      $0.collectionEditor = nil
    }
  }

  @Test
  func `a name a shared Space refused stays in its field`() async {
    let editor = CollectionEditor(id: UUID(1901), mode: .create, name: "Orders")
    var saving = editor
    saving.isSaving = true
    var state = CollectionsFeature.State()
    state.collectionEditor = saving
    let store = makeStore(state)

    await store.send(.collectionNameCommitted(id: editor.id, name: "Other"))
    await store.send(.collectionNameCancelled(id: editor.id))
    await store.send(.mutationFinished(.collectionSaved(saving), .rejected(.readOnly), spaceId: Space.defaultID)) {
      $0.alert = .collectionsFailed(WorkspaceMutationError.readOnly.localizedDescription)
      $0.collectionEditor = editor
    }
  }

  @Test
  func `a field that loses focus as another editor replaces it changes nothing`() async {
    let api = collection(2001, name: "API")
    var state = CollectionsFeature.State()
    state.library = .init(collections: [api])
    let store = makeStore(state)

    await store.send(.newCollectionButtonTapped) {
      $0.collectionEditor = CollectionEditor(id: UUID(0), mode: .create, name: "")
    }
    await store.send(.renameCollectionButtonTapped(api.id)) {
      $0.collectionEditor = CollectionEditor(id: api.id, mode: .rename, name: "API", originalName: "API")
    }
    await store.send(.collectionNameCommitted(id: UUID(0), name: "Foo"))
    await store.send(.collectionNameCancelled(id: UUID(0)))
  }

  @Test
  func `a new collection opens every collection above it`() async {
    let outer = collection(2101, name: "Outer")
    var inner = collection(2102, name: "Inner")
    inner.parentCollectionId = outer.id
    var state = CollectionsFeature.State()
    state.library = .init(collections: [outer, inner])
    state.expandedCollectionIDs = [inner.id]
    state.selection = .collection(inner.id)
    let store = makeStore(state)

    await store.send(.newCollectionButtonTapped) {
      $0.expandedCollectionIDs = [inner.id, outer.id]
      $0.collectionEditor = CollectionEditor(id: UUID(0), mode: .create, name: "", parentID: inner.id)
    }
    #expect(store.state.outline.rows.map(\.item).last == .collection(UUID(0)))
  }

  @Test
  func `a new collection already on this Mac is renamed when its name is tried again`() async throws {
    let database = try LensDatabase.makeTemporary()
    let written = collection(2201, name: "Untitled Collection")
    try await database.write { db in try SavedRequestCollection.insert { written }.execute(db) }
    var state = CollectionsFeature.State()
    state.library = .init(collections: [written])
    state.collectionEditor = CollectionEditor(id: written.id, mode: .create, name: "Untitled Collection")
    let store = makeStore(state) { $0.defaultDatabase = database }

    await store.send(.collectionNameCommitted(id: written.id, name: "Orders")) {
      $0.collectionEditor?.name = "Orders"
      $0.collectionEditor?.isSaving = true
    }
    await store.receive(\.mutationFinished) {
      $0.expandedCollectionIDs = [written.id]
      $0.selection = .collection(written.id)
      $0.collectionEditor = nil
      $0.headersCollectionID = written.id
    }
    let names = try await database.read { db in try SavedRequestCollection.fetchAll(db).map(\.name) }
    #expect(names == ["Orders"])
  }

  @Test
  func `a collection made from a Traffic selection opens selected with its name field`() async throws {
    let defaults = try #require(UserDefaults(suiteName: "CollectionsFeatureTests.\(UUID().uuidString)"))
    var state = CollectionsFeature.State()
    state.searchText = "orders"
    let store = makeStore(state) { $0.defaultAppStorage = defaults }
    let untitled = CollectionEditor(
      id: UUID(2301),
      mode: .rename,
      name: "Untitled Collection",
      originalName: "Untitled Collection",
    )

    await store.send(.nameNewCollection(UUID(2301))) {
      $0.searchText = ""
      $0.selection = .collection(UUID(2301))
      $0.expandedCollectionIDs = [UUID(2301)]
      $0.collectionEditor = untitled
    }
    await store.send(.collectionNameCommitted(id: UUID(2301), name: "")) { $0.collectionEditor = nil }
    await store.send(.nameNewCollection(UUID(2301))) { $0.collectionEditor = untitled }
    await store.send(.collectionNameCancelled(id: UUID(2301))) { $0.collectionEditor = nil }
    #expect(store.state.selection == .collection(UUID(2301)))
  }

  private func makeStore(
    _ state: CollectionsFeature.State = CollectionsFeature.State(),
    dependencies: @escaping (inout DependencyValues) -> Void = { _ in },
  ) -> TestStoreOf<CollectionsFeature> {
    TestStore(initialState: state) {
      CollectionsFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.date.now = Date(timeIntervalSinceReferenceDate: 0)
      dependencies(&$0)
    }
  }

  private func makeStore(
    library collections: [SavedRequestCollection],
    _ requests: [SavedRequest],
    dependencies: @escaping (inout DependencyValues) -> Void = { _ in },
  ) -> TestStoreOf<CollectionsFeature> {
    var state = CollectionsFeature.State()
    state.library = .init(collections: collections, requests: requests.map(summary))
    return makeStore(state, dependencies: dependencies)
  }

  @Test
  func `a collection's refresh request is picked from the Space's requests, and None takes it away`() async throws {
    let database = try LensDatabase.makeTemporary()
    let auth = collection(3001, name: "Auth")
    let api = collection(3002, name: "API", sortOrder: 1)
    let refresh = savedRequest(3003, in: auth.id, name: "Refresh")
    let users = savedRequest(3004, in: api.id, name: "Users")
    try await database.write { db in
      try SavedRequestCollection.insert { [auth, api] }.execute(db)
      try SavedRequest.insert { [refresh, users] }.execute(db)
    }
    var state = CollectionsFeature.State()
    state.library = .init(collections: [auth, api], requests: [refresh, users].map(summary))
    state.selection = .collection(api.id)
    state.headersCollectionID = api.id
    let store = makeStore(state) { $0.defaultDatabase = database }
    #expect(store.state.refreshChoices.map(\.title) == ["Auth", "API"])
    #expect(store.state.refreshChoices.map { $0.requests.map(\.name) } == [["Refresh"], ["Users"]])

    await store.send(.refreshRequestPicked(refresh.id))
    await store.receive(\.mutationFinished)
    #expect(try await database.read { try CollectionRefreshStore.settings(inSpace: Space.defaultID, db: $0) }
      == [api.id: .init(requestID: refresh.id)])

    await store.send(.libraryLoaded(.init(
      collections: [auth, api],
      requests: [refresh, users].map(summary),
      refreshRequests: [api.id: .init(requestID: refresh.id)],
    ))) {
      $0.library.refreshRequests = [api.id: .init(requestID: refresh.id)]
    }
    #expect(store.state.refreshPick == refresh.id)
    #expect(store.state.loginPick == nil)
    #expect(store.state.badge(of: .refresh) == .dot)
    #expect(store.state.refresh(forRequest: users.id, inCollection: api.id)?.requestID == refresh.id)
    #expect(store.state.refresh(forRequest: refresh.id, inCollection: auth.id) == nil)

    #expect(store.state.loginChoices.map { $0.requests.map(\.name) } == [["Users"]])
    await store.send(.loginRequestPicked(users.id))
    await store.receive(\.mutationFinished)
    #expect(try await database.read { try CollectionRefreshStore.settings(inSpace: Space.defaultID, db: $0) }
      == [api.id: .init(requestID: refresh.id, loginID: users.id)])

    await store.send(.refreshRequestPicked(nil))
    await store.receive(\.mutationFinished)
    #expect(try await database.read { try CollectionRefreshStore.settings(inSpace: Space.defaultID, db: $0) }.isEmpty)
  }

  @Test
  func `a read-only Space doesn't change a collection's refresh request`() async {
    let api = collection(3101, name: "API")
    let users = savedRequest(3102, in: api.id, name: "Users")
    var state = CollectionsFeature.State()
    state.library = .init(collections: [api], requests: [summary(users)])
    state.selection = .collection(api.id)
    state.access = .viewer
    let store = makeStore(state)

    await store.send(.refreshRequestPicked(users.id))
    await store.send(.loginRequestPicked(users.id))
  }

  @Test
  func `a collection's auth setting is written once typing rests`() async throws {
    let database = try LensDatabase.makeTemporary()
    let clock = TestClock()
    let api = collection(3201, name: "API")
    try await database.write { db in try SavedRequestCollection.insert { api }.execute(db) }
    var state = CollectionsFeature.State()
    state.library = .init(collections: [api])
    let store = makeStore(state) {
      $0.defaultDatabase = database
      $0.continuousClock = clock
    }

    await store.send(.selectionChanged(.collection(api.id))) {
      $0.selection = .collection(api.id)
      $0.headersCollectionID = api.id
    }
    #expect(store.state.badge(of: .auth) == nil)
    var draft = RequestAuthDraft()
    draft.kind = .bearer
    await store.send(.binding(.set(\.authDraft, draft))) {
      $0.authDraft = draft
      $0.hasUnsavedAuth = true
    }
    #expect(store.state.badge(of: .auth) == .dot)
    draft.token = "{{token}}"
    await store.send(.binding(.set(\.authDraft, draft))) { $0.authDraft = draft }
    #expect(try await storedAuth(of: api.id, in: database) == nil)

    await clock.advance(by: .milliseconds(600))
    await store.receive(\.authEditSettled)
    await store.receive(\.mutationFinished) { $0.hasUnsavedAuth = false }
    #expect(try await storedAuth(of: api.id, in: database) == .bearer(token: "{{token}}"))

    await store.send(.libraryLoaded(.init(collections: [api], auths: [api.id: .bearer(token: "{{token}}")]))) {
      $0.library.auths = [api.id: .bearer(token: "{{token}}")]
    }

    await store.send(.binding(.set(\.authDraft, RequestAuthDraft()))) {
      $0.authDraft = RequestAuthDraft()
      $0.hasUnsavedAuth = true
    }
    await clock.advance(by: .milliseconds(600))
    await store.receive(\.authEditSettled)
    await store.receive(\.mutationFinished) { $0.hasUnsavedAuth = false }
    #expect(try await storedAuth(of: api.id, in: database) == nil)
  }

  @Test
  func `an API key named as a header Lens sets isn't written, and selecting elsewhere writes at once`() async throws {
    let database = try LensDatabase.makeTemporary()
    let clock = TestClock()
    let api = collection(3301, name: "API")
    let other = collection(3302, name: "Other", sortOrder: 1)
    try await database.write { db in try SavedRequestCollection.insert { [api, other] }.execute(db) }
    var state = CollectionsFeature.State()
    state.library = .init(collections: [api, other])
    let store = makeStore(state) {
      $0.defaultDatabase = database
      $0.continuousClock = clock
    }

    await store.send(.selectionChanged(.collection(api.id))) {
      $0.selection = .collection(api.id)
      $0.headersCollectionID = api.id
    }
    var draft = RequestAuthDraft(.apiKey(name: "Host", value: "{{key}}", placement: .header))
    await store.send(.binding(.set(\.authDraft, draft))) {
      $0.authDraft = draft
      $0.hasUnsavedAuth = true
    }
    await clock.advance(by: .milliseconds(600))
    await store.receive(\.authEditSettled)
    #expect(try await storedAuth(of: api.id, in: database) == nil)

    draft.keyName = "X-API-Key"
    await store.send(.binding(.set(\.authDraft, draft))) { $0.authDraft = draft }
    await store.send(.selectionChanged(.collection(other.id))) {
      $0.selection = .collection(other.id)
      $0.headersCollectionID = other.id
      $0.authDraft = RequestAuthDraft()
      $0.hasUnsavedAuth = false
    }
    await store.receive(\.mutationFinished)
    #expect(try await storedAuth(of: api.id, in: database)
      == .apiKey(name: "X-API-Key", value: "{{key}}", placement: .header))
  }

  @Test
  func `a collection asks for a token with the OAuth 2.0 setting typed in it, or the one above`() {
    let backoffice = collection(3651, name: "Backoffice")
    var users = collection(3652, name: "Users")
    users.parentCollectionId = backoffice.id
    let setting = RequestAuth.OAuth2(tokenURL: "https://auth.example.com/token", clientID: "lens")
    var state = CollectionsFeature.State()
    state.library = .init(collections: [backoffice, users], auths: [backoffice.id: .oauth2(setting)])

    expectNoDifference(state.oauth2(ofCollection: users.id), setting)

    state.authDraft = RequestAuthDraft(.oauth2(RequestAuth.OAuth2(tokenURL: "https://")))
    expectNoDifference(state.oauth2(ofCollection: users.id)?.tokenURL, "https://")

    state.authDraft = RequestAuthDraft(.bearer(token: "{{token}}"))
    expectNoDifference(state.oauth2(ofCollection: users.id), nil)
  }

  @Test
  func `a read-only Space shows a collection's auth setting and writes nothing`() async {
    let clock = TestClock()
    let api = collection(3401, name: "API")
    var state = CollectionsFeature.State()
    state.library = .init(collections: [api], auths: [api.id: .bearer(token: "{{token}}")])
    state.access = .viewer
    let store = makeStore(state) { $0.continuousClock = clock }

    await store.send(.selectionChanged(.collection(api.id))) {
      $0.selection = .collection(api.id)
      $0.headersCollectionID = api.id
      $0.authDraft = RequestAuthDraft(.bearer(token: "{{token}}"))
    }
    await store.send(.binding(.set(\.authDraft, RequestAuthDraft(RequestAuth.none)))) {
      $0.authDraft = RequestAuthDraft(RequestAuth.none)
      $0.hasUnsavedAuth = true
    }
    await clock.advance(by: .milliseconds(600))
    await store.receive(\.authEditSettled)
  }

  @Test
  func `a setting changed on another Mac replaces the one shown, but not one being typed`() async {
    let api = collection(3501, name: "API")
    var state = CollectionsFeature.State()
    state.library = .init(collections: [api], auths: [api.id: .bearer(token: "a")])
    state.selection = .collection(api.id)
    state.headersCollectionID = api.id
    state.authDraft = RequestAuthDraft(.bearer(token: "a"))
    let store = makeStore(state) { $0.continuousClock = TestClock() }
    store.exhaustivity = .off

    await store.send(.libraryLoaded(.init(collections: [api], auths: [api.id: .bearer(token: "b")])))
    #expect(store.state.authDraft.auth == .bearer(token: "b"))

    var typed = store.state.authDraft
    typed.token = "c"
    await store.send(.binding(.set(\.authDraft, typed)))
    await store.send(.libraryLoaded(.init(collections: [api], auths: [api.id: .bearer(token: "d")])))
    #expect(store.state.authDraft.auth == .bearer(token: "c"))
    await store.send(.libraryLoaded(.init(
      collections: [api],
      headers: [api.id: [.init(name: "X-Tenant", value: "a")]],
      auths: [api.id: .bearer(token: "d")],
    )))
    #expect(store.state.headerList == [.init(name: "X-Tenant", value: "a")])
    #expect(store.state.authDraft.auth == .bearer(token: "c"))
    #expect(store.state.hasUnsavedAuth)
  }

  @Test
  func `a request goes with its own setting or the nearest collection's, the one being typed included`() {
    let backoffice = collection(3601, name: "Backoffice")
    var users = collection(3602, name: "Users")
    users.parentCollectionId = backoffice.id
    let list = savedRequest(3603, in: users.id, name: "List")
    let export = savedRequest(3604, in: users.id, name: "Export")
    let login = savedRequest(3605, in: backoffice.id, name: "Login")
    var own = savedRequest(3606, in: users.id, name: "Own")
    own.headersData = Data(#"[{"name":"authorization","value":"Bearer mine"}]"#.utf8)
    var state = CollectionsFeature.State()
    state.library = .init(
      collections: [backoffice, users],
      requests: [list, export, login, own].map(summary),
      auths: [backoffice.id: .bearer(token: "{{token}}")],
      requestAuths: [login.id: RequestAuth.none],
    )
    #expect(state.effectiveAuth(of: summary(list))
      == EffectiveAuth(auth: .bearer(token: "{{token}}"), collectionID: backoffice.id))
    #expect(state.effectiveAuth(of: summary(login)) == EffectiveAuth(auth: RequestAuth.none))
    #expect(state.effectiveAuth(of: summary(own))?.isReplacedByHeader == true)
    #expect(state.requestCount(withAuthOf: backoffice.id) == 2)
    #expect(state.effectiveAuth(inCollection: backoffice.id)?.collectionID == nil)
    #expect(state.effectiveAuth(inCollection: users.id)?.collectionID == backoffice.id)
    #expect(state.inheritedAuth(aboveCollection: users.id)?.collectionID == backoffice.id)
    #expect(state.inheritedAuth(aboveCollection: backoffice.id) == nil)

    state.selection = .collection(users.id)
    state.headersCollectionID = users.id
    state.authDraft = RequestAuthDraft(.apiKey(name: "api_key", value: "{{key}}", placement: .query))
    #expect(state.effectiveAuth(of: summary(list))?.collectionID == users.id)
    #expect(state.requestCount(withAuthOf: backoffice.id) == 0)
    #expect(state.requestCount(withAuthOf: users.id) == 3)
  }

  @Test
  func `a collection's shared headers are written once typing rests`() async throws {
    let database = try LensDatabase.makeTemporary()
    let clock = TestClock()
    let api = collection(2101, name: "API")
    try await database.write { db in
      try SavedRequestCollection.insert { api }.execute(db)
      try CollectionHeaderStore.setHeaders([.init(name: "X-Tenant", value: "a")], forCollection: api.id, db: db)
    }
    var state = CollectionsFeature.State()
    state.library = .init(collections: [api], headers: [api.id: [.init(name: "X-Tenant", value: "a")]])
    let store = makeStore(state) {
      $0.defaultDatabase = database
      $0.continuousClock = clock
    }

    await store.send(.selectionChanged(.collection(api.id))) {
      $0.selection = .collection(api.id)
      $0.headersCollectionID = api.id
      $0.headerRows = [HeaderField(id: UUID(0), name: "X-Tenant", value: "a")]
    }
    await store.send(.addHeaderButtonTapped) { $0.headerRows.append(HeaderField(id: UUID(1))) }
    var typed = store.state.headerRows
    typed[1].name = "Authorization"
    await store.send(.binding(.set(\.headerRows, typed))) {
      $0.headerRows = typed
      $0.hasUnsavedHeaders = true
    }
    typed[1].value = "Bearer {{token}}"
    await store.send(.binding(.set(\.headerRows, typed))) { $0.headerRows = typed }
    #expect(store.state.badge(of: .headers) == .count(2))
    #expect(try await storedHeaders(of: api.id, in: database).count == 1)

    await clock.advance(by: .milliseconds(600))
    await store.receive(\.headersEditSettled)
    await store.receive(\.mutationFinished) { $0.hasUnsavedHeaders = false }
    #expect(try await storedHeaders(of: api.id, in: database) == [
      .init(name: "X-Tenant", value: "a"),
      .init(name: "Authorization", value: "Bearer {{token}}"),
    ])
  }

  @Test
  func `a reserved name is left out of what is written, and selecting elsewhere writes at once`() async throws {
    let database = try LensDatabase.makeTemporary()
    let clock = TestClock()
    let api = collection(2201, name: "API")
    let other = collection(2202, name: "Other", sortOrder: 1)
    try await database.write { db in try SavedRequestCollection.insert { [api, other] }.execute(db) }
    var state = CollectionsFeature.State()
    state.library = .init(collections: [api, other])
    let store = makeStore(state) {
      $0.defaultDatabase = database
      $0.continuousClock = clock
    }

    await store.send(.selectionChanged(.collection(api.id))) {
      $0.selection = .collection(api.id)
      $0.headersCollectionID = api.id
    }
    let host = [HeaderField(id: UUID(0), name: "Host", value: "example.com")]
    await store.send(.binding(.set(\.headerRows, host))) {
      $0.headerRows = host
      $0.hasUnsavedHeaders = true
    }
    await clock.advance(by: .milliseconds(600))
    await store.receive(\.headersEditSettled) { $0.hasUnsavedHeaders = false }
    #expect(try await storedHeaders(of: api.id, in: database).isEmpty)

    let both = host + [HeaderField(id: UUID(1), name: "X-Tenant", value: "a")]
    await store.send(.binding(.set(\.headerRows, both))) {
      $0.headerRows = both
      $0.hasUnsavedHeaders = true
    }
    await store.send(.selectionChanged(.collection(other.id))) {
      $0.selection = .collection(other.id)
      $0.headersCollectionID = other.id
      $0.headerRows = []
      $0.hasUnsavedHeaders = false
    }
    await store.receive(\.mutationFinished)
    #expect(try await storedHeaders(of: api.id, in: database) == [.init(name: "X-Tenant", value: "a")])
  }

  @Test
  func `rows not written yet give way to the collection's own when the Space turns read-only`() async {
    let api = collection(2601, name: "API")
    let stored: [UUID: [OrderedRequestHeader]] = [api.id: [.init(name: "X-Tenant", value: "a")]]
    var state = CollectionsFeature.State()
    state.library = .init(collections: [api], headers: stored)
    state.selection = .collection(api.id)
    state.headersCollectionID = api.id
    state.headerRows = [HeaderField(id: UUID(50), name: "X-Debug", value: "1")]
    state.hasUnsavedHeaders = true
    let store = makeStore(state) { $0.continuousClock = TestClock() }

    await store.send(.workspaceAccessChanged(.viewer)) {
      $0.access = .viewer
      $0.environments.allowEditing(false)
      $0.headerRows = [HeaderField(id: UUID(0), name: "X-Tenant", value: "a")]
      $0.hasUnsavedHeaders = false
    }
  }

  @Test
  func `a list changed on another Mac replaces the rows shown, but not rows being typed`() async {
    let api = collection(2301, name: "API")
    var state = CollectionsFeature.State()
    state.library = .init(collections: [api])
    state.selection = .collection(api.id)
    state.headersCollectionID = api.id
    let store = makeStore(state) { $0.continuousClock = TestClock() }
    let remote: [UUID: [OrderedRequestHeader]] = [api.id: [.init(name: "X-Tenant", value: "b")]]

    await store.send(.libraryLoaded(.init(collections: [api], headers: remote))) {
      $0.library.headers = remote
      $0.headerRows = [HeaderField(id: UUID(0), name: "X-Tenant", value: "b")]
    }
    let typed = [HeaderField(id: UUID(0), name: "X-Tenant", value: "mine")]
    await store.send(.binding(.set(\.headerRows, typed))) {
      $0.headerRows = typed
      $0.hasUnsavedHeaders = true
    }
    let newer: [UUID: [OrderedRequestHeader]] = [api.id: [.init(name: "X-Tenant", value: "c")]]
    await store.send(.libraryLoaded(.init(collections: [api], headers: newer))) { $0.library.headers = newer }
    await store.skipInFlightEffects()
  }

  @Test
  func `a list changed on another Mac keeps the rows that are still in it, and one just added`() async {
    let api = collection(2351, name: "API")
    let known: [UUID: [OrderedRequestHeader]] = [
      api.id: [.init(name: "Accept", value: "*/*"), .init(name: "X-Tenant", value: "a")]
    ]
    var state = CollectionsFeature.State()
    state.library = .init(collections: [api], headers: known)
    state.selection = .collection(api.id)
    state.headersCollectionID = api.id
    state.headerRows = [
      HeaderField(id: UUID(50), name: "Accept", value: "*/*"),
      HeaderField(id: UUID(51), name: "X-Tenant", value: "a"),
      HeaderField(id: UUID(52)),
    ]
    let store = makeStore(state) { $0.continuousClock = TestClock() }
    let remote: [UUID: [OrderedRequestHeader]] = [
      api.id: [.init(name: "X-Trace", value: "1"), .init(name: "X-Tenant", value: "b")]
    ]

    await store.send(.libraryLoaded(.init(collections: [api], headers: remote))) {
      $0.library.headers = remote
      $0.headerRows = [
        HeaderField(id: UUID(0), name: "X-Trace", value: "1"),
        HeaderField(id: UUID(51), name: "X-Tenant", value: "b"),
        HeaderField(id: UUID(52)),
      ]
    }
  }

  @Test
  func `a removed shared header that Undo brings back is written again, in its place`() async throws {
    let database = try LensDatabase.makeTemporary()
    let clock = TestClock()
    let api = collection(2361, name: "API")
    let all = ["Accept", "Host-Name", "X-Tenant"].map { OrderedRequestHeader(name: $0, value: "a") }
    try await database.write { db in
      try SavedRequestCollection.insert { api }.execute(db)
      try CollectionHeaderStore.setHeaders(all, forCollection: api.id, db: db)
    }
    var state = CollectionsFeature.State()
    state.library = .init(collections: [api], headers: [api.id: all])
    state.detailTab = .headers
    state.selection = .collection(api.id)
    state.headersCollectionID = api.id
    state.headerRows = all.enumerated().map { HeaderField(id: UUID(60 + $0), name: $1.name, value: $1.value) }
    let rows = state.headerRows
    let store = makeStore(state) {
      $0.defaultDatabase = database
      $0.continuousClock = clock
    }

    await store.send(.removeHeaderButtonTapped(id: rows[1].id)) {
      $0.headerRows.remove(at: 1)
      $0.hasUnsavedHeaders = true
    }
    await clock.advance(by: .milliseconds(600))
    await store.receive(\.headersEditSettled)
    await store.receive(\.mutationFinished) { $0.hasUnsavedHeaders = false }
    let written = [all[0], all[2]]
    #expect(try await storedHeaders(of: api.id, in: database) == written)
    await store.send(.libraryLoaded(.init(collections: [api], headers: [api.id: written]))) {
      $0.library.headers = [api.id: written]
    }

    await store.send(.binding(.set(\.detailTab, .auth))) { $0.detailTab = .auth }
    await store.send(.headersUndone(RowSwap(from: store.state.headerRows, backTo: rows))) {
      $0.headerRows.insert(rows[1], at: 1)
      $0.hasUnsavedHeaders = true
      $0.detailTab = .headers
    }
    await clock.advance(by: .milliseconds(600))
    await store.receive(\.headersEditSettled)
    await store.receive(\.mutationFinished) { $0.hasUnsavedHeaders = false }
    #expect(try await storedHeaders(of: api.id, in: database) == all)
  }

  @Test
  func `a list pasted into an empty row is written once, and in a Space that can't be changed not at all`() async throws {
    let database = try LensDatabase.makeTemporary()
    let clock = TestClock()
    let api = collection(2371, name: "API")
    try await database.write { db in try SavedRequestCollection.insert { api }.execute(db) }
    var state = CollectionsFeature.State()
    state.library = .init(collections: [api])
    state.selection = .collection(api.id)
    state.headersCollectionID = api.id
    state.headerRows = [HeaderField(id: UUID(50))]
    let pasted = [PastedField(name: "Accept", value: "*/*"), PastedField(name: "X-Tenant", value: "a")]
    let store = makeStore(state) {
      $0.defaultDatabase = database
      $0.continuousClock = clock
    }
    await store.send(.headersPasted(pasted, into: UUID(50))) {
      $0.headerRows = [
        HeaderField(id: UUID(50), name: "Accept", value: "*/*"),
        HeaderField(id: UUID(0), name: "X-Tenant", value: "a"),
      ]
      $0.hasUnsavedHeaders = true
    }
    await clock.advance(by: .milliseconds(600))
    await store.receive(\.headersEditSettled)
    await store.receive(\.mutationFinished) { $0.hasUnsavedHeaders = false }
    #expect(try await storedHeaders(of: api.id, in: database).map(\.name) == ["Accept", "X-Tenant"])

    state.access = .viewer
    let readOnly = makeStore(state)
    await readOnly.send(.headersPasted(pasted, into: UUID(50)))
    await readOnly.send(.headersUndone(RowSwap(from: state.headerRows, backTo: [])))
  }

  @Test
  func `a request inherits the rows being typed, the nearest collection winning`() {
    let outer = collection(2401, name: "Backoffice")
    var inner = collection(2402, name: "Users")
    inner.parentCollectionId = outer.id
    var state = CollectionsFeature.State()
    state.library = .init(
      collections: [outer, inner],
      headers: [outer.id: [.init(name: "Authorization", value: "Bearer outer"), .init(name: "X-Tenant", value: "a")]],
    )
    state.headersCollectionID = inner.id
    state.headerRows = [HeaderField(id: UUID(0), name: " authorization ", value: "Bearer {{token}}")]

    #expect(state.inheritedHeaders(inCollection: inner.id) == [
      InheritedHeader(name: "X-Tenant", value: "a", collectionID: outer.id),
      InheritedHeader(name: "authorization", value: "Bearer {{token}}", collectionID: inner.id),
    ])
  }

  @Test
  func `revealing a collection selects it and opens what is above it`() async {
    let outer = collection(2501, name: "Backoffice")
    var inner = collection(2502, name: "Users")
    inner.parentCollectionId = outer.id
    var state = CollectionsFeature.State()
    state.library = .init(collections: [outer, inner])
    state.searchText = "zzz"
    let store = makeStore(state)

    await store.send(.revealCollection(inner.id)) {
      $0.searchText = ""
      $0.expandedCollectionIDs = [outer.id]
      $0.selection = .collection(inner.id)
      $0.rowToShow = .collection(inner.id)
      $0.headersCollectionID = inner.id
    }
    await store.receive(\.delegate.collectionRevealed)

    await store.send(.selectionChanged(.collection(outer.id))) {
      $0.selection = .collection(outer.id)
      $0.rowToShow = nil
      $0.headersCollectionID = outer.id
    }
  }

  @Test
  func `a collection revealed before the library is read is selected when it arrives`() async {
    let api = collection(2701, name: "API")
    let store = makeStore(CollectionsFeature.State())

    await store.send(.revealCollection(api.id)) { $0.pendingReveal = api.id }
    await store.send(.libraryLoaded(.init(collections: [api]))) {
      $0.library.collections = [api]
      $0.pendingReveal = nil
      $0.selection = .collection(api.id)
      $0.rowToShow = .collection(api.id)
      $0.headersCollectionID = api.id
    }
    await store.receive(\.delegate.collectionRevealed)
  }

  @Test
  func `a saved request's path follows its collections, and is unknown until the library lists it`() {
    let backoffice = collection(2801, name: "Backoffice")
    var users = collection(2802, name: "Users", inside: backoffice.id)
    let request = savedRequest(2803, in: users.id, name: "List users")
    var state = CollectionsFeature.State()
    #expect(state.path(toRequest: request.id) == nil)

    state.library = .init(collections: [backoffice, users], requests: [summary(request)])
    expectNoDifference(
      state.path(toRequest: request.id),
      CollectionPath(collectionID: users.id, names: ["Backoffice", "Users"]),
    )
    users.name = "People"
    state.library.collections = [backoffice, users]
    #expect(state.path(toRequest: request.id)?.title == "Backoffice › People")
    state.library.requests = [summary(savedRequest(2803, in: backoffice.id, name: "List users"))]
    #expect(state.path(toRequest: request.id)?.title == "Backoffice")
    #expect(state.path(toRequest: UUID(2899)) == nil)
  }

  @Test
  func `an import is selected and in sight once the library lists it, with what is inside it closed`() async {
    let backoffice = collection(2811, name: "Backoffice")
    let users = collection(2812, name: "Users", inside: backoffice.id)
    let health = collection(2813, name: "Health", sortOrder: 1)
    var plan = RequestLibraryImport()
    plan.folders = [
      .init(id: backoffice.id, name: "Backoffice", parent: nil),
      .init(id: users.id, name: "Users", parent: backoffice.id, requests: [imported(2814), imported(2815)]),
      .init(id: health.id, name: "Health", parent: nil, requests: [imported(2816)]),
    ]
    plan.environmentName = "Staging"
    var state = CollectionsFeature.State()
    state.searchText = "zzz"
    let notices = LockIsolated<[String]>([])
    let store = makeStore(state) { Self.record(importsIn: notices, &$0) }

    await store.send(.mutationFinished(.imported(plan), .committed, spaceId: Space.defaultID)) {
      $0.expandedCollectionIDs = [backoffice.id]
      $0.pendingReveal = backoffice.id
    }
    await store.send(.libraryLoaded(.init(collections: [backoffice, users, health]))) {
      $0.library.collections = [backoffice, users, health]
      $0.pendingReveal = nil
      $0.searchText = ""
      $0.selection = .collection(backoffice.id)
      $0.rowToShow = .collection(backoffice.id)
      $0.headersCollectionID = backoffice.id
    }
    await store.receive(\.delegate.collectionRevealed)
    await store.finish()
    #expect(notices.value == ["3 in Backoffice"])
  }

  @Test
  func `an import into collections already there opens the way to what came in, and shows it again`() async throws {
    let database = try LensDatabase.makeTemporary()
    let backoffice = collection(2821, name: "Backoffice")
    let users = collection(2822, name: "Users", inside: backoffice.id)
    let health = collection(2823, name: "Health", inside: backoffice.id, sortOrder: 1)
    try await database.write { db in
      try SavedRequestCollection.insert { [backoffice, users, health] }.execute(db)
    }
    var plan = RequestLibraryImport()
    plan.folders = [
      .init(id: backoffice.id, name: "Backoffice", parent: nil, reuseExisting: true),
      .init(id: users.id, name: "Users", parent: backoffice.id, requests: [imported(2824)], reuseExisting: true),
      .init(id: UUID(2825), name: "Orders", parent: backoffice.id, requests: [imported(2826)]),
    ]
    var state = CollectionsFeature.State()
    state.library = .init(collections: [backoffice, users, health])
    state.selection = .collection(backoffice.id)
    state.headersCollectionID = backoffice.id
    state.rowToShow = .collection(backoffice.id)
    let notices = LockIsolated<[String]>([])
    let store = makeStore(state) {
      $0.defaultDatabase = database
      Self.record(importsIn: notices, &$0)
    }

    await store.send(.importApproved(plan, Space.defaultID)) { $0.rowToShow = nil }
    await store.receive(\.mutationFinished) {
      $0.expandedCollectionIDs = [backoffice.id, users.id]
      $0.rowToShow = .collection(backoffice.id)
    }
    await store.receive(\.delegate.collectionRevealed)
    await store.finish()
    #expect(notices.value == ["2 in Backoffice"])
  }

  @Test
  func `an environment alone selects nothing`() async {
    var plan = RequestLibraryImport()
    plan.environmentName = "Staging"
    let notices = LockIsolated<[String]>([])
    let store = makeStore { Self.record(importsIn: notices, &$0) }

    await store.send(.mutationFinished(.imported(plan), .committed, spaceId: Space.defaultID))
    await store.finish()
    #expect(notices.value == ["Staging"])
  }

  @Test
  func `an import that was refused, or that settles after a Space switch, selects nothing and says nothing`() async {
    var plan = RequestLibraryImport()
    plan.folders = [.init(id: UUID(2831), name: "Backoffice", parent: nil, requests: [imported(2832)])]
    let notices = LockIsolated<[String]>([])
    var state = CollectionsFeature.State()
    state.spaceId = UUID(2833)
    let store = makeStore(state) { Self.record(importsIn: notices, &$0) }

    await store.send(.mutationFinished(.imported(plan), .committed, spaceId: Space.defaultID))
    let refusal = WorkspaceMutationError.unavailable
    await store.send(.mutationFinished(.imported(plan), .rejected(refusal), spaceId: UUID(2833))) {
      $0.alert = .collectionsFailed(refusal.localizedDescription)
    }
    await store.finish()
    #expect(notices.value.isEmpty)
  }

  private static func record(importsIn notices: LockIsolated<[String]>, _ dependencies: inout DependencyValues) {
    dependencies.appShell.requestsImported = { count, name in
      notices.withValue { $0.append("\(count) in \(name)") }
    }
    dependencies.appShell.environmentImported = { name in
      notices.withValue { $0.append(name) }
    }
  }

  private func imported(_ number: Int) -> RepeatableRequest {
    RepeatableRequest(
      id: UUID(number),
      source: .new,
      name: "Request \(number)",
      method: "GET",
      urlString: "https://example.com/\(number)",
    )
  }

  private func storedAuth(of id: UUID, in database: any DatabaseWriter) async throws -> RequestAuth? {
    try await database.read { db in try RequestAuthStore.auth(forCollection: id, db: db) }
  }

  private func storedHeaders(of id: UUID, in database: any DatabaseWriter) async throws -> [OrderedRequestHeader] {
    try await database.read { db in try CollectionHeaderStore.headers(forCollection: id, db: db) }
  }

  private func holdReads(of database: any DatabaseWriter) async -> DispatchSemaphore {
    let gate = DispatchSemaphore(value: 0)
    await withCheckedContinuation { held in
      DispatchQueue.global().async {
        try? database.barrierWriteWithoutTransaction { _ in
          held.resume()
          gate.wait()
        }
      }
    }
    return gate
  }

  private func collection(
    _ number: Int,
    in spaceId: UUID = Space.defaultID,
    name: String,
    inside parent: UUID? = nil,
    sortOrder: Int = 0,
  ) -> SavedRequestCollection {
    SavedRequestCollection(
      id: UUID(number),
      spaceId: spaceId,
      parentCollectionId: parent,
      name: name,
      sortOrder: sortOrder,
      createdAtTimeInterval: 0,
    )
  }

  private func savedRequest(_ number: Int, in collectionId: UUID, name: String, sortOrder: Int = 0) -> SavedRequest {
    SavedRequest(
      id: UUID(number),
      collectionId: collectionId,
      name: name,
      method: "GET",
      urlString: "https://example.com/\(number)",
      headersData: Data("[]".utf8),
      sortOrder: sortOrder,
      createdAtTimeInterval: 0,
    )
  }

  private func summary(_ request: SavedRequest) -> SavedRequestSummary {
    SavedRequestSummary(
      id: request.id,
      collectionId: request.collectionId,
      name: request.name,
      method: request.method,
      urlString: request.urlString,
      sortOrder: request.sortOrder,
      createdAtTimeInterval: request.createdAtTimeInterval,
      headersData: request.headersData,
    )
  }
}

private struct SentNotice: Equatable, Sendable {
  var name: String
  var statusCode: Int?
  var transactionID: UUID

  static func recorder(
    _ notices: LockIsolated<[SentNotice]>
  ) -> @MainActor @Sendable (String, Int?, UUID) -> Void {
    { name, statusCode, transactionID in
      let notice = SentNotice(name: name, statusCode: statusCode, transactionID: transactionID)
      notices.withValue { $0.append(notice) }
    }
  }
}
