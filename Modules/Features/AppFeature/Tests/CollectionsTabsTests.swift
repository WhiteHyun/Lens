import AppShellClient
import ComposableArchitecture
import Foundation
import LensDatabase
import LensFoundation
import SessionsFeature
import SpaceAccessClient
import SQLiteData
import Testing
import TrafficFeature
@testable import AppFeature
@testable import CollectionsFeature
@testable import RequestWindowFeature

@MainActor
struct CollectionsTabsTests {
  @Test
  func `closing a tab behind the one in view leaves the list's selection`() async {
    let store = await makeStore(open: 3, 4)
    await store.send(.collectionsRequest(.closeTabButtonTapped(UUID(3))))
    await store.finish()
    #expect(store.state.collectionsRequest.editor?.id == UUID(4))
    #expect(store.state.collections.selection == .request(UUID(4)))

    await store.send(.collectionsRequest(.closeTabButtonTapped(UUID(4))))
    await store.receive(\.collections.selectionRestored)
    #expect(store.state.collections.selection == nil)
  }

  @Test
  func `an edited tab behind the one in view takes the selection only when it is kept`() async {
    let store = await makeStore(open: 3, 4)
    await store.send(.collectionsRequest(.selectTab(UUID(3))))
    await store.send(.collectionsRequest(.editor(.binding(.set(\.requestName, "Edited")))))
    await store.send(.collectionsRequest(.selectTab(UUID(4))))
    await store.skipReceivedActions()

    await store.send(.collectionsRequest(.closeTabButtonTapped(UUID(3))))
    await store.finish()
    #expect(store.state.collectionsRequest.editor?.id == UUID(3))
    #expect(store.state.collections.selection == .request(UUID(4)))
    #expect(store.state.collectionsPageRequest != nil)
    await store.send(.collectionsRequest(.unsavedChoiceMade(.cancel)))
    await store.receive(\.collections.selectionRestored)
    #expect(store.state.collections.selection == .request(UUID(3)))
  }

  @Test
  func `the row of a request open in the Request window stays selected while a tab over it asks and closes`() async {
    let store = await makeStore(open: 3, 4)
    await store.send(.collectionsRequest(.selectTab(UUID(3))))
    await store.send(.collectionsRequest(.editor(.binding(.set(\.requestName, "Edited")))))
    await store.send(.collectionsRequest(.selectTab(UUID(4))))
    await store.send(.openInNewWindowButtonTapped)
    await store.receive(\.collectionsRequest.requestMoved)
    await store.finish()
    #expect(store.state.collections.selection == .request(UUID(4)))

    await store.send(.collectionsRequest(.closeTabButtonTapped(UUID(3))))
    #expect(store.state.collectionsRequest.editor?.id == UUID(3))
    await store.send(.collectionsRequest(.unsavedChoiceMade(.discard)))
    await store.finish()
    #expect(store.state.collectionsRequest.tabs.isEmpty)
    #expect(store.state.collections.selection == .request(UUID(4)))
  }

  @Test
  func `keeping a new request selects its collection, not the row of the request before it`() async {
    let store = await makeStore(open: 3)
    await store.send(.collectionsRequest(.open(draft)))
    await store.send(.collectionsRequest(.pickDestination(UUID(40))))
    await store.send(.collectionsRequest(.selectTab(UUID(3))))
    #expect(store.state.collections.selection == .request(UUID(3)))

    await store.send(.collectionsRequest(.closeTabButtonTapped(draft.id)))
    await store.send(.collectionsRequest(.unsavedChoiceMade(.cancel)))
    await store.receive(\.collections.selectionRestored)
    #expect(store.state.collectionsRequest.editor?.id == draft.id)
    #expect(store.state.collections.selection == .collection(UUID(40)))
  }

  @Test
  func `closing the last request goes back to the folder it was made in`() async {
    let store = await makeStore()
    await store.send(.collections(.selectionChanged(.collection(UUID(40)))))
    await store.send(.collections(.newRequestButtonTapped))
    await store.skipReceivedActions()
    #expect(store.state.collectionsRequest.editor?.source == .new)

    await store.send(.collectionsRequest(.closeButtonTapped))
    await store.finish()
    #expect(store.state.collectionsRequest.editor == nil)
    #expect(store.state.collections.selection == .collection(UUID(40)))
  }

  @Test
  func `New Request in a folder's menu opens a tab saved there, whatever was selected`() async {
    let store = await makeStore(open: 3)
    #expect(store.state.collections.selectedCollectionID == UUID(40))

    await store.send(.collections(.newRequestInsideButtonTapped(UUID(41))))
    await store.receive(\.collectionsRequest.open)
    #expect(store.state.collectionsRequest.editor?.source == .new)
    #expect(store.state.collectionsRequest.editor?.saveLocationID == UUID(41))
    #expect(store.state.collectionsRequest.editor?.inheritsFromSaveLocation == true)

    await store.finish()
    await store.skipReceivedActions(strict: false)
    #expect(store.state.collectionsRequest.tabs.count == 2)
    #expect(store.state.collectionsRequest.editor?.source == .new)
    #expect(store.state.collectionsRequest.editor?.saveLocationID == UUID(41))
    #expect(store.state.collections.selection == .collection(UUID(41)))
  }

  @Test
  func `deleting the request in view shows the one used before it and selects its row`() async {
    let store = await makeStore(open: 3, 4, 5)
    await store.send(.collectionsRequest(.selectTab(UUID(3))))
    await store.send(.collectionsRequest(.selectTab(UUID(5))))
    await store.skipReceivedActions()

    await store.send(.collections(.libraryLoaded(library(requests: [3, 4]))))
    await store.receive(\.collectionsRequest.requestDeleted)
    await store.receive(\.collections.selectionRestored)
    #expect(store.state.collectionsRequest.editor?.id == UUID(3))
    #expect(store.state.collections.selection == .request(UUID(3)))
  }

  @Test
  func `deleting another request changes nothing in view`() async {
    let store = await makeStore(open: 3, 4)
    await store.send(.collections(.selectionChanged(nil)))
    await store.skipReceivedActions()
    await store.send(.collectionsRequest(.open(draft)))
    await store.send(.collectionsRequest(.pickDestination(UUID(40))))
    await store.send(.collections(.libraryLoaded(library(requests: [4]))))
    await store.finish()
    await store.skipReceivedActions()
    #expect(store.state.collectionsRequest.tabs.count == 2)
    #expect(store.state.collectionsRequest.editor?.id == draft.id)
    #expect(store.state.collections.selection == nil)
  }

  @Test
  func `a closed request comes back from any page, selected once its row is there`() async {
    let store = await makeStore(open: 3, 4, listed: [])
    await store.send(.collectionsRequest(.closeButtonTapped))
    await store.skipReceivedActions()
    #expect(store.state.collectionsPageRequest == nil)

    await store.send(.reopenClosedRequestButtonTapped)
    #expect(store.state.collectionsPageRequest != nil)
    await store.receive(\.collectionsRequest.reopenClosedRequestButtonTapped)
    await store.finish()
    await store.skipReceivedActions()
    #expect(store.state.collectionsRequest.editor?.id == UUID(4))
    #expect(store.state.collections.selection == nil)

    await store.send(.collections(.libraryLoaded(library(requests: [3, 4]))))
    await store.receive(\.collections.selectionRestored)
    #expect(store.state.collections.selection == .request(UUID(4)))
    #expect(store.state.collectionsRequest.editor?.id == UUID(4))
  }

  @Test
  func `a deleted request comes back to the collection it was in, with what that shares`() async throws {
    let store = await makeStore(open: 3, 4)
    await store.send(.collectionsRequest(.saveLocationChanged(UUID(41))))
    await store.send(.collections(.libraryLoaded(library(requests: [3]))))
    await store.receive(\.collectionsRequest.requestDeleted)

    await store.send(.reopenClosedRequestButtonTapped)
    await store.receive(\.collectionsRequest.reopenClosedRequestButtonTapped)
    await store.finish()
    await store.skipReceivedActions()
    let editor = try #require(store.state.collectionsRequest.editor)
    #expect(editor.source == .new)
    #expect(editor.saveLocationID == UUID(40))
    #expect(editor.inheritsFromSaveLocation)
    #expect(store.state.collections.selection == .collection(UUID(40)))
  }

  @Test
  func `Undo opens the deleted request again in its tab, with the edits it had`() async throws {
    let saved = SavedRequest(
      id: UUID(4),
      collectionId: UUID(40),
      name: "Saved 4",
      method: "GET",
      urlString: "https://example.com/4",
      headersData: Data("[]".utf8),
      sortOrder: 4,
      createdAtTimeInterval: 0,
    )
    let database = try LensDatabase.makeTemporary()
    try await database.write { [library = library(requests: [])] db in
      for collection in library.collections {
        try SavedRequestCollection.insert { collection }.execute(db)
      }
      try SavedRequest.insert { saved }.execute(db)
    }
    let store = await makeStore(open: 3, 4, 5) { $0.defaultDatabase = database }
    await store.send(.collectionsRequest(.selectTab(UUID(4))))
    await store.send(.collectionsRequest(.editor(.binding(.set(\.urlString, "https://example.com/edited")))))
    await store.skipReceivedActions()
    let before = store.state.collectionsRequest.tabs.map(\.editor)
    await store.send(.collections(.libraryLoaded(library(requests: [3, 5]))))
    await store.receive(\.collectionsRequest.requestDeleted)
    await store.skipReceivedActions()
    #expect(store.state.collectionsRequest.editor?.id == UUID(5))

    let removed = RemovedRequests(
      item: .request(saved.id),
      spaceID: Space.defaultID,
      parentCollectionID: UUID(40),
      requests: [saved],
    )
    let deleted = DeletedRequests(removed, shown: .init(selection: .request(saved.id)))
    await store.send(.collections(.restored(deleted, .committed)))
    #expect(store.state.collectionsRequest.tabs.count == 2)
    await store.send(.collections(.libraryLoaded(library(requests: [3, 4, 5]))))
    await store.receive(\.collectionsRequest.requestsRestored)
    await store.finish()
    await store.skipReceivedActions()
    expectNoDifference(store.state.collectionsRequest.tabs.map(\.editor), before)
    #expect(store.state.collectionsRequest.editor?.id == UUID(4))
    #expect(store.state.collections.selection == .request(UUID(4)))
  }

  @Test
  func `a request moved while it is open and then deleted comes back to where it was moved`() async throws {
    let store = await makeStore(open: 3, 4)
    await store.send(.collections(.libraryLoaded(library(requests: [3, 4], in: 41))))
    await store.send(.collections(.libraryLoaded(library(requests: [3], in: 41))))
    await store.receive(\.collectionsRequest.requestDeleted)

    await store.send(.reopenClosedRequestButtonTapped)
    await store.receive(\.collectionsRequest.reopenClosedRequestButtonTapped)
    let editor = try #require(store.state.collectionsRequest.editor)
    #expect(editor.saveLocationID == UUID(41))
    #expect(editor.inheritsFromSaveLocation)
  }

  @Test
  func `a closed request opened in the Request window since shows there`() async {
    let shown = LockIsolated(0)
    let store = await makeStore(open: 3, 4) { $0.appShell.showRequestWindow = { shown.withValue { $0 += 1 } } }
    for id in [3, 4] {
      await store.send(.collectionsRequest(.closeTabButtonTapped(UUID(id))))
    }
    await store.send(.requestWindow(.open(saved(4))))
    await store.finish()
    #expect(shown.value == 1)

    await store.send(.reopenClosedRequestButtonTapped)
    await store.finish()
    #expect(shown.value == 2)
    #expect(store.state.collectionsRequest.tabs.isEmpty)
    await store.send(.reopenClosedRequestButtonTapped)
    await store.skipReceivedActions()
    #expect(store.state.collectionsRequest.editor?.id == UUID(3))
  }

  @Test
  func `a Space that is gone gives nothing back, not even once it is there again`() async {
    let store = await makeStore(open: 3, 4)
    let team = SessionSpace(name: "Squad", access: .editor)
    let personal = SessionSpace(name: "Default", access: .personal)
    await store.send(.collectionsRequest(.activeSpaceChanged(UUID(50))))
    await store.send(.collectionsRequest(.closeButtonTapped))
    await store.send(.sessions(.spacesChanged([UUID(50): team, Space.defaultID: personal])))
    #expect(store.state.collectionsRequest.nextClosedRequestID == UUID(4))

    await store.send(.sessions(.spacesChanged([Space.defaultID: personal])))
    await store.send(.sessions(.spacesChanged([UUID(50): team, Space.defaultID: personal])))
    #expect(store.state.collectionsRequest.nextClosedRequestID == nil)
  }

  @Test
  func `the page stays with nothing to bring back, and while a question is up`() async {
    let store = await makeStore(open: 3, 4)
    await store.send(.reopenClosedRequestButtonTapped)
    #expect(store.state.collectionsPageRequest == nil)

    await store.send(.collectionsRequest(.closeTabButtonTapped(UUID(3))))
    await store.send(.collectionsRequest(.editor(.binding(.set(\.requestName, "Edited")))))
    await store.receive(\.collectionsRequest.tabs)
    await store.send(.collectionsRequest(.closeButtonTapped))
    let page = store.state.collectionsPageRequest
    #expect(page != nil)
    await store.send(.reopenClosedRequestButtonTapped)
    await store.send(.traffic(.delegate(.openInCollections(draft, space: Space.defaultID))))
    #expect(store.state.collectionsPageRequest == page)
    #expect(store.state.collectionsRequest.tabs.count == 1)
  }

  @Test
  func `Open in New Window from the strip moves that tab, unless it is being sent`() async {
    let store = await makeStore(open: 3, 4)
    await store.send(.openTabInNewWindowButtonTapped(UUID(3)))
    await store.receive(\.collectionsRequest.requestMoved)
    await store.finish()
    #expect(store.state.requestWindow.editor?.id == UUID(3))
    #expect(store.state.collectionsRequest.tabs.map(\.id) == [UUID(4)])
    #expect(store.state.collectionsRequest.editor?.id == UUID(4))

    await store.send(.collectionsRequest(.editor(.binding(.set(\.isSending, true)))))
    await store.receive(\.collectionsRequest.tabs)
    await store.send(.openTabInNewWindowButtonTapped(UUID(4)))
    await store.finish()
    #expect(store.state.requestWindow.editor?.id == UUID(3))
    #expect(store.state.collectionsRequest.tabs.count == 1)
  }

  @Test
  func `Open in New Window brings a variable half typed over that tab along`() async {
    let store = await makeStore(open: 3, 4)
    await typeVariable("token", in: store)

    await store.send(.openTabInNewWindowButtonTapped(UUID(3)))
    await store.receive(\.collectionsRequest.requestMoved)
    #expect(store.state.requestWindow.variables.draft == nil)
    #expect(store.state.collectionsRequest.variables.draft?.name == "token")

    await store.send(.openTabInNewWindowButtonTapped(UUID(4)))
    await store.receive(\.collectionsRequest.requestMoved)
    await store.finish()
    #expect(store.state.requestWindow.editor?.id == UUID(4))
    #expect(store.state.requestWindow.variables.draft?.name == "token")
    #expect(store.state.collectionsRequest.variables.draft == nil)
  }

  @Test
  func `a variable half typed stays in Collections when the window has one of its own`() async {
    let store = await makeStore(open: 3, 4)
    await typeVariable("token", in: store)
    await store.send(.collectionsRequest(.selectTab(UUID(3))))
    await store.receive(\.collections.selectionRestored)
    await store.send(.openTabInNewWindowButtonTapped(UUID(4)))
    await store.receive(\.collectionsRequest.requestMoved)
    await typeVariable("session", in: store)

    await store.send(.openTabInNewWindowButtonTapped(UUID(3)))
    await store.receive(\.collectionsRequest.requestMoved)
    await store.finish()
    #expect(store.state.requestWindow.editor?.id == UUID(3))
    #expect(store.state.requestWindow.variables.draft?.name == "token")
    #expect(store.state.collectionsRequest.variables.draft?.name == "session")
  }

  @Test
  func `a tab closed behind the one in view while the window asks to take it doesn't move`() async {
    let store = await makeStore(open: 3, 4)
    await store.send(.requestWindow(.open(draft)))
    await store.send(.requestWindow(.editor(.binding(.set(\.urlString, "https://example.com/changed")))))
    await store.send(.openTabInNewWindowButtonTapped(UUID(3)))
    await store.receive(\.requestWindow.adopt)
    #expect(store.state.requestWindow.pendingChange != nil)

    await store.send(.collectionsRequest(.open(saved(5))))
    await store.send(.collectionsRequest(.closeTabButtonTapped(UUID(5))))
    await store.finish()
    #expect(store.state.requestWindow.pendingChange != nil)

    await store.send(.collectionsRequest(.closeTabButtonTapped(UUID(3))))
    await store.receive(\.requestWindow.adoptionWithdrawn)
    #expect(store.state.requestWindow.pendingChange == nil)
    #expect(store.state.requestWindow.editor?.id == draft.id)
  }

  private let draft: RepeatableRequest = .init(
    id: UUID(1),
    source: .new,
    name: "Draft",
    method: "GET",
    urlString: "https://example.com/draft",
  )

  private func saved(_ number: Int) -> RepeatableRequest {
    RepeatableRequest(
      id: UUID(number),
      source: .saved(UUID(number)),
      name: "Saved \(number)",
      method: "GET",
      urlString: "https://example.com/\(number)",
    )
  }

  private func library(requests: [Int], in collection: Int = 40) -> CollectionsRequest.Value {
    .init(
      collections: [(40, "Accounts"), (41, "Orders")].map { id, name in
        SavedRequestCollection(
          id: UUID(id),
          spaceId: Space.defaultID,
          name: name,
          sortOrder: id,
          createdAtTimeInterval: 0,
        )
      },
      requests: requests.map {
        SavedRequestSummary(
          id: UUID($0),
          collectionId: UUID(collection),
          name: "Saved \($0)",
          method: "GET",
          urlString: "https://example.com/\($0)",
          sortOrder: $0,
          createdAtTimeInterval: 0,
          headersData: Data("[]".utf8),
        )
      },
    )
  }

  private func typeVariable(_ name: String, in store: TestStoreOf<AppFeature>) async {
    await store.send(.collectionsRequest(.variables(.addButtonTapped)))
    var draft = store.state.collectionsRequest.variables.draft
    draft?.name = name
    await store.send(.collectionsRequest(.variables(.binding(.set(\.draft, draft)))))
  }

  private func makeStore(
    open requests: Int...,
    listed: [Int]? = nil,
    dependencies: @escaping (inout DependencyValues) -> Void = { _ in },
  ) async -> TestStoreOf<AppFeature> {
    var initial = AppFeature.State()
    initial.collections.library = library(requests: listed ?? requests)
    initial.collections.selection = requests.last.flatMap { listed == nil ? .request(UUID($0)) : nil }
    let store = TestStore(initialState: initial) {
      AppFeature()
    } withDependencies: {
      $0.appShell.showRequestWindow = {
      }
      $0.appShell.closeRequestWindow = {
      }
      $0.defaultInMemoryStorage = InMemoryStorage()
      $0.defaultAppStorage = UserDefaults(suiteName: "CollectionsTabsTests.\(UUID().uuidString)")!
      $0.uuid = .incrementing
      $0.spaceAccess = .personal
      dependencies(&$0)
    }
    store.exhaustivity = .off
    for id in requests {
      await store.send(.collectionsRequest(.open(saved(id))))
      await store.send(.collectionsRequest(.keepRequest(UUID(id))))
    }
    return store
  }
}
