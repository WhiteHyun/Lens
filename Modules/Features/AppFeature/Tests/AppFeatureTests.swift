import AppShellClient
import ComposableArchitecture
import EnvironmentsFeature
import Foundation
import LensDatabase
import LensFoundation
import ManageSpacesFeature
import MapLocalEditorFeature
import ProxyEngine
import RuleEditorFeature
import RulesFeature
import SaveRequestFeature
import SessionsFeature
import SpaceAccessClient
import SpaceManagementClient
import SpacesFeature
import Testing
import TrafficFeature
import WorkspaceStoreClient
@testable import AppFeature
@testable import CollectionsFeature
@testable import RequestWindowFeature

@MainActor
struct AppFeatureTests {
  private let draft: RepeatableRequest = .init(
    id: UUID(1),
    source: .new,
    name: "Draft",
    method: "GET",
    urlString: "https://example.com/draft",
  )
  private let next: RepeatableRequest = .init(
    id: UUID(2),
    source: .new,
    name: "Next",
    method: "GET",
    urlString: "https://example.com/next",
  )
  private let savedCollection: UUID = .init(99)

  @Test
  func `the panel's Save saves where the chip says, and saving lets the waiting change through`() async {
    let store = makeStore()
    await store.send(.windowAppeared)
    await store.receive(\.requestWindow.activeSpaceChanged) {
      $0.requestWindow.activeSpaceId = Space.defaultID
      $0.requestWindow.variables.showSpace(Space.defaultID)
      $0.requestWindow.environments.showSpace(Space.defaultID)
    }
    await store.receive(\.collectionsRequest.activeSpaceChanged) {
      $0.collectionsRequest.activeSpaceId = Space.defaultID
      $0.collectionsRequest.variables.showSpace(Space.defaultID)
      $0.collectionsRequest.environments.showSpace(Space.defaultID)
    }
    await store.receive(\.collections.activeSpaceChanged)
    await store.receive(\.sessions.activeSpaceChanged)
    await store.receive(\.rules.activeSpaceChanged)
    await store.receive(\.traffic.activeSpaceChanged)
    await store.receive(\.saveRequest.activeSpaceChanged)
    await store.send(.requestWindow(.open(draft))) { $0.requestWindow.editor = editor(draft, in: Space.defaultID) }
    await store.send(.requestWindow(.editor(.binding(.set(\.urlString, "https://example.com/changed"))))) {
      $0.requestWindow.editor?.urlString = "https://example.com/changed"
    }
    await store.send(.requestWindow(.open(next))) {
      $0.requestWindow.pendingChange = .open(editor(next, in: Space.defaultID))
    }

    await store.send(.requestWindow(.unsavedChoiceMade(.save))) { $0.requestWindow.isAwaitingSaveRequest = true }
    await store.receive(\.requestWindow.delegate.saveToCollection)
    await store.receive(\.saveRequest.saveRequested)
    await store.receive(\.saveRequest.saveWritten) {
      $0.saveRequest.collections = [untitled(savedCollection)]
      $0.saveRequest.lastUsedCollectionID = savedCollection
      $0.saveRequest.lastSaved = .init(
        sourceRequestID: draft.id,
        requestID: UUID(0),
        requestName: "Draft",
        collectionID: savedCollection,
        collectionName: "Untitled Collection",
        origin: .requestWindow,
      )
    }
    await store.receive(\.saveRequest.delegate.finished)
    await store.receive(\.requestWindow.saveLocationChanged) {
      $0.requestWindow.saveLocationID = savedCollection
      $0.requestWindow.editor?.saveLocationID = savedCollection
    }
    await store.receive(\.collectionsRequest.saveLocationChanged) { $0.collectionsRequest.saveLocationID = savedCollection }
    await store.receive(\.requestWindow.requestSaved) {
      var saved = savedEditor(draft, edited: "https://example.com/changed", as: UUID(0))
      saved.variablesSpaceId = Space.defaultID
      saved.saveLocationID = savedCollection
      saved.followsSaveLocation = true
      saved.openedID = draft.id
      $0.requestWindow.editor = saved
    }
    await store.receive(\.requestWindow.saveRequestFinished) {
      $0.requestWindow.isAwaitingSaveRequest = false
      $0.requestWindow.pendingChange = nil
      $0.requestWindow.editor = editor(next, in: Space.defaultID, location: savedCollection)
    }
  }

  @Test
  func `a request asked for brings the Request window forward, also one that waits on unsaved edits`() async {
    let shown = LockIsolated(0)
    let store = makeStore(dependencies: { $0.appShell.showRequestWindow = { shown.withValue { $0 += 1 } } })
    await store.send(.requestWindow(.open(draft))) { $0.requestWindow.editor = editor(draft) }
    await store.finish()
    #expect(shown.value == 1)

    await store.send(.requestWindow(.open(draft)))
    await store.finish()
    #expect(shown.value == 2)

    await store.send(.requestWindow(.editor(.binding(.set(\.urlString, "https://example.com/changed"))))) {
      $0.requestWindow.editor?.urlString = "https://example.com/changed"
    }
    await store.send(.requestWindow(.open(next))) { $0.requestWindow.pendingChange = .open(editor(next)) }
    await store.finish()
    #expect(shown.value == 4)
  }

  @Test
  func `the Request window goes when its request closes, and comes forward for a question asked elsewhere`() async {
    let shown = LockIsolated(0)
    let closed = LockIsolated(0)
    var initial = AppFeature.State()
    initial.requestWindow.activeSpaceId = Space.defaultID
    let store = makeStore(initial, dependencies: {
      $0.appShell.showRequestWindow = { shown.withValue { $0 += 1 } }
      $0.appShell.closeRequestWindow = { closed.withValue { $0 += 1 } }
    })
    store.exhaustivity = .off
    let saved = RepeatableRequest(
      id: UUID(90),
      source: .saved(UUID(90)),
      name: "Orders",
      method: "GET",
      urlString: "https://example.com/orders",
    )
    await store.send(.requestWindow(.open(saved, savedRequestSpaceId: Space.defaultID)))
    await store.finish()
    #expect(shown.value == 1)

    await store.send(.requestWindow(.editor(.binding(.set(\.urlString, "https://example.com/changed")))))
    await store.send(.requestWindow(.activeSpaceChanged(UUID(91))))
    await store.finish()
    #expect(store.state.requestWindow.pendingChange == .close)
    #expect(shown.value == 2)
    #expect(closed.value == 0)

    await store.send(.requestWindow(.unsavedChoiceMade(.discard)))
    await store.finish()
    #expect(store.state.requestWindow.editor == nil)
    #expect(closed.value == 1)
  }

  @Test
  func `a rule's model stays beside the page when a request opens`() async {
    var initial = AppFeature.State()
    initial.rules.editor = .mapLocal(ruleEditorShowingModel())
    let store = makeStore(initial)
    await store.send(.requestWindow(.open(draft))) { $0.requestWindow.editor = editor(draft) }
    await store.finish()
    #expect(store.state.rules.modelSource == #"{"id": 1}"#)
  }

  @Test
  func `a save that didn't go through keeps the edited request`() async {
    var initial = AppFeature.State()
    initial.requestWindow.editor = editor(draft)
    initial.requestWindow.pendingChange = .close
    initial.requestWindow.isAwaitingSaveRequest = true
    let store = makeStore(initial)

    await store.send(.saveRequest(.delegate(.finished(.requestWindow, didSave: false))))
    await store.receive(\.requestWindow.saveRequestFinished) {
      $0.requestWindow.isAwaitingSaveRequest = false
      $0.requestWindow.pendingChange = nil
    }
    await store.send(.saveRequest(.delegate(.finished(.traffic, didSave: false))))
  }

  @Test
  func `showing a collection from an unsaved request's headers leaves the request where its chip points`() async {
    var backoffice = untitled(UUID(40))
    backoffice.name = "Backoffice"
    var users = untitled(UUID(41))
    users.name = "Users"
    users.parentCollectionId = backoffice.id
    var initial = AppFeature.State()
    initial.collections.library = .init(collections: [backoffice, users])
    initial.collections.selection = .collection(users.id)
    initial.collections.headersCollectionID = users.id
    initial.saveRequest.collections = [backoffice, users]
    initial.saveRequest.selectedCollectionID = users.id
    initial.requestWindow.saveLocationID = users.id
    initial.requestWindow.editor = editor(draft, in: Space.defaultID, location: users.id)
    let store = makeStore(initial)
    store.exhaustivity = .off

    await store.send(.collections(.revealCollection(backoffice.id)))
    await store.receive(\.saveRequest.destinationChosen)
    await store.skipReceivedActions()

    #expect(store.state.collections.selection == .collection(backoffice.id))
    #expect(store.state.saveRequest.destinationID == users.id)
    #expect(store.state.requestWindow.editor?.inheritedSource == .collection(users.id, spaceID: Space.defaultID))
  }

  @Test
  func `a collection selected in Collections is still where a new request is saved`() async {
    let backoffice = untitled(UUID(40))
    var users = untitled(UUID(41))
    users.parentCollectionId = backoffice.id
    var initial = AppFeature.State()
    initial.collections.library = .init(collections: [backoffice, users])
    initial.collections.selection = .collection(users.id)
    initial.collections.headersCollectionID = users.id
    initial.saveRequest.collections = [backoffice, users]
    initial.saveRequest.selectedCollectionID = users.id
    initial.requestWindow.saveLocationID = users.id
    initial.requestWindow.editor = editor(draft, in: Space.defaultID, location: users.id)
    let store = makeStore(initial)
    store.exhaustivity = .off

    await store.send(.collections(.selectionChanged(.collection(backoffice.id))))
    await store.skipReceivedActions()

    #expect(store.state.saveRequest.destinationID == backoffice.id)
  }

  @Test
  func `Save to Collection in the traffic list saves without asking where`() async {
    let store = makeStore()

    await store.send(.traffic(.delegate(.saveRequest(draft))))
    await store.receive(\.saveRequest.saveRequested)
    await store.receive(\.saveRequest.saveWritten) {
      $0.saveRequest.collections = [untitled(savedCollection)]
      $0.saveRequest.lastUsedCollectionID = savedCollection
      $0.saveRequest.lastSaved = .init(
        sourceRequestID: draft.id,
        requestID: UUID(0),
        requestName: "Draft",
        collectionID: savedCollection,
        collectionName: "Untitled Collection",
        origin: .traffic,
      )
    }
    await store.receive(\.saveRequest.delegate.finished)
    await store.receive(\.requestWindow.saveLocationChanged) { $0.requestWindow.saveLocationID = savedCollection }
    await store.receive(\.collectionsRequest.saveLocationChanged) { $0.collectionsRequest.saveLocationID = savedCollection }
  }

  @Test
  func `New Collection from Selection saves the rows and brings Collections forward to name them`() async {
    let store = makeStore()

    await store.send(.traffic(.delegate(.newCollectionFromSelection([draft, next]))))
    await store.receive(\.saveRequest.selectionSaveRequested)
    await store.receive(\.saveRequest.selectionWritten) {
      $0.saveRequest.collections = [untitled(UUID(0))]
      $0.saveRequest.lastUsedCollectionID = UUID(0)
    }
    await store.receive(\.saveRequest.delegate.collectionCreated) { $0.collectionsPageRequest = UUID(3) }
    await store.receive(\.requestWindow.saveLocationChanged) { $0.requestWindow.saveLocationID = UUID(0) }
    await store.receive(\.collectionsRequest.saveLocationChanged) { $0.collectionsRequest.saveLocationID = UUID(0) }
    await store.receive(\.collections.nameNewCollection) {
      $0.collections.selection = .collection(UUID(0))
      $0.collections.expandedCollectionIDs = [UUID(0)]
      $0.collections.collectionEditor = CollectionEditor(
        id: UUID(0),
        mode: .rename,
        name: "Untitled Collection",
        originalName: "Untitled Collection",
      )
    }
    await store.receive(\.saveRequest.selectedCollectionChanged) { $0.saveRequest.selectedCollectionID = UUID(0) }
  }

  @Test
  func `New Collection in the chip brings Collections forward to name a row`() async {
    var initial = AppFeature.State()
    initial.collections.selection = .collection(UUID(60))
    let store = makeStore(initial)

    await store.send(.saveRequest(.delegate(.newCollectionRequested))) { $0.collectionsPageRequest = UUID(0) }
    await store.receive(\.collections.newCollectionButtonTapped) {
      $0.collections.collectionEditor = CollectionEditor(id: UUID(1), mode: .create, name: "", parentID: UUID(60))
      $0.collections.expandedCollectionIDs = [UUID(60)]
    }
  }

  @Test
  func `the collection selected in Collections is where saves go`() async {
    let store = makeStore()

    await store.send(.collections(.selectionChanged(.collection(UUID(70))))) {
      $0.collections.selection = .collection(UUID(70))
    }
    await store.receive(\.saveRequest.selectedCollectionChanged) { $0.saveRequest.selectedCollectionID = UUID(70) }
  }

  @Test
  func `switching Space or losing edit access reaches saves`() async {
    let other = UUID(51)
    let store = makeStore(withSpace(other))

    await store.send(.spaces(.spaceSelected(other))) { $0.spaces.activeSpaceId = other }
    await store.receive(\.requestWindow.activeSpaceChanged) {
      $0.requestWindow.activeSpaceId = other
      $0.requestWindow.variables.showSpace(other)
      $0.requestWindow.environments.showSpace(other)
    }
    await store.receive(\.collectionsRequest.activeSpaceChanged) {
      $0.collectionsRequest.activeSpaceId = other
      $0.collectionsRequest.variables.showSpace(other)
      $0.collectionsRequest.environments.showSpace(other)
    }
    await store.receive(\.collections.activeSpaceChanged) {
      $0.collections.spaceId = other
      $0.collections.environments.showSpace(other)
    }
    await store.receive(\.sessions.activeSpaceChanged) { $0.sessions.spaceId = other }
    await store.receive(\.rules.activeSpaceChanged) { $0.rules.spaceId = other }
    await store.receive(\.traffic.activeSpaceChanged) { $0.traffic.activeSpaceId = other }
    await store.receive(\.saveRequest.activeSpaceChanged) { $0.saveRequest.spaceId = other }

    await store.send(.workspaceAccessChanged(.viewer)) { $0.access = .viewer }
    await store.receive(\.requestWindow.workspaceAccessChanged) {
      $0.requestWindow.access = .viewer
      $0.requestWindow.variables.canEditSources = false
      $0.requestWindow.environments.allowEditing(false)
    }
    await store.receive(\.collectionsRequest.workspaceAccessChanged) {
      $0.collectionsRequest.access = .viewer
      $0.collectionsRequest.variables.canEditSources = false
      $0.collectionsRequest.environments.allowEditing(false)
    }
    await store.receive(\.collections.workspaceAccessChanged) {
      $0.collections.access = .viewer
      $0.collections.environments.allowEditing(false)
    }
    await store.receive(\.rules.workspaceAccessChanged) { $0.rules.access = .viewer }
    await store.receive(\.traffic.workspaceAccessChanged) { $0.traffic.access = .viewer }
    await store.receive(\.saveRequest.workspaceAccessChanged) { $0.saveRequest.access = .viewer }
  }

  @Test
  func `a request chosen in Collections opens beside the list, and the Request window stays back`() async {
    let shown = LockIsolated(0)
    let store = makeStore(dependencies: { $0.appShell.showRequestWindow = { shown.withValue { $0 += 1 } } })
    store.exhaustivity = .off

    await store.send(.collections(.delegate(.openRequest(saved(3), savedRequestSpaceId: Space.defaultID))))
    await store.finish()
    await store.skipReceivedActions()
    #expect(store.state.collectionsRequest.editor?.id == UUID(3))
    #expect(store.state.requestWindow.editor == nil)
    #expect(shown.value == 0)

    await store.send(.collectionsRequest(.editor(.binding(.set(\.requestName, "Edited")))))
    await store.send(.collections(.delegate(.openRequest(saved(3), savedRequestSpaceId: Space.defaultID))))
    await store.finish()
    #expect(store.state.collectionsRequest.editor?.requestName == "Edited")
    #expect(store.state.collectionsRequest.pendingChange == nil)
  }

  @Test
  func `switching tabs keeps unsaved edits and close asks`() async {
    var initial = AppFeature.State()
    initial.collections.library = library(requests: [3, 4])
    let store = makeStore(initial)
    store.exhaustivity = .off
    await store.send(.collections(.delegate(.openRequest(saved(3), savedRequestSpaceId: Space.defaultID))))
    await store.send(.collectionsRequest(.editor(.binding(.set(\.requestName, "Edited")))))
    await store.send(.collections(.delegate(.openRequest(saved(4), savedRequestSpaceId: Space.defaultID))))
    await store.receive(\.collectionsRequest.open)
    #expect(store.state.collectionsRequest.editor?.id == UUID(4))
    #expect(store.state.collectionsRequest.pendingChange == nil)
    await store.send(.collectionsRequest(.selectTab(UUID(3))))
    await store.receive(\.collections.selectionRestored)
    #expect(store.state.collections.selection == .request(UUID(3)))
    #expect(store.state.collectionsRequest.editor?.requestName == "Edited")
    await store.send(.collectionsRequest(.closeButtonTapped))
    #expect(store.state.collectionsRequest.pendingChange == .close)
    await store.send(.collectionsRequest(.unsavedChoiceMade(.cancel)))
    #expect(store.state.collectionsRequest.tabs.count == 2)
    await store.send(.collectionsRequest(.closeButtonTapped))
    await store.send(.collectionsRequest(.unsavedChoiceMade(.discard)))
    await store.receive(\.collections.selectionRestored)
    #expect(store.state.collectionsRequest.editor?.id == UUID(4))
    #expect(store.state.collections.selection == .request(UUID(4)))
  }

  @Test
  func `opening a capture adds an unsaved tab without replacing edits or writing to the library`() async throws {
    let store = makeStore()
    store.exhaustivity = .off
    await store.send(.collectionsRequest(.open(next)))
    await store.send(.collectionsRequest(.editor(.binding(.set(\.requestName, "Edited")))))
    let first = try #require(store.state.collectionsRequest.activeTabID)
    let request = RepeatableRequest(
      id: UUID(98),
      source: .transaction,
      name: "Captured",
      method: "GET",
      urlString: "https://qa.lens.test/path",
    )

    await store.send(.traffic(.delegate(.openInCollections(request, space: UUID(77)))))
    #expect(store.state.collectionsPageRequest == nil)
    await store.send(.traffic(.delegate(.openInCollections(request, space: Space.defaultID))))
    await store.receive(\.collectionsRequest.duplicate)
    #expect(store.state.collectionsPageRequest != nil)
    #expect(store.state.collectionsRequest.tabs.count == 2)
    #expect(store.state.collectionsRequest.editor?.urlString == request.urlString)
    #expect(store.state.collectionsRequest.editor?.followsSaveLocation == false)
    #expect(store.state.collectionsRequest.tabs[id: first]?.editor.requestName == "Edited")
    #expect(store.state.collections.library.requests.isEmpty)
    #expect(store.state.saveRequest.lastSaved == nil)
  }

  @Test
  func `a sidebar rename follows the request to an inactive tab without saving the draft`() async throws {
    let store = makeStore()
    store.exhaustivity = .off
    await store.send(.collectionsRequest(.open(saved(3), savedRequestSpaceId: Space.defaultID)))
    await store.send(.collectionsRequest(.keepRequest(UUID(3))))
    await store.send(.collectionsRequest(.editor(.binding(.set(\.urlString, "https://example.com/draft")))))
    await store.send(.collectionsRequest(.open(saved(4), savedRequestSpaceId: Space.defaultID)))
    await store.send(.collections(.delegate(.requestRenamed(id: UUID(3), name: "Other", spaceId: UUID(8)))))
    #expect(store.state.collectionsRequest.tab(for: UUID(3))?.title == "Saved 3")
    await store.send(.collections(.delegate(.requestRenamed(id: UUID(3), name: "Recent", spaceId: Space.defaultID))))
    let tab = try #require(store.state.collectionsRequest.tab(for: UUID(3)))
    #expect(tab.title == "Recent")
    #expect(tab.editor.originalRequest.name == "Recent")
    #expect(tab.editor.urlString == "https://example.com/draft")
    #expect(tab.editor.hasUnsavedChanges)
    #expect(store.state.collectionsRequest.activeTab?.title == "Saved 4")
  }

  @Test
  func `selecting folder preserves edited tab`() async {
    var initial = AppFeature.State()
    initial.collections.library = library(requests: [3])
    initial.collections.selection = .request(UUID(3))
    let store = makeStore(initial)
    store.exhaustivity = .off
    await store.send(.collections(.delegate(.openRequest(saved(3), savedRequestSpaceId: Space.defaultID))))
    await store.send(.collectionsRequest(.editor(.binding(.set(\.requestName, "Edited")))))
    await store.send(.collections(.selectionChanged(.collection(UUID(40)))))
    await store.receive(\.collectionsRequest.showList)
    #expect(store.state.collectionsRequest.pendingChange == nil)
    #expect(store.state.collectionsRequest.editor == nil)
    #expect(store.state.collectionsRequest.tabs.first?.editor.requestName == "Edited")
    #expect(store.state.collections.selection == .collection(UUID(40)))
  }

  @Test
  func `an import shows its collection, and the request in front keeps its tab and its edits`() async {
    var initial = AppFeature.State()
    initial.collections.library = library(requests: [3])
    initial.collections.selection = .request(UUID(3))
    let store = makeStore(initial, dependencies: { $0.appShell.requestsImported = { _, _ in } })
    store.exhaustivity = .off
    await store.send(.collections(.delegate(.openRequest(saved(3), savedRequestSpaceId: Space.defaultID))))
    await store.send(.collectionsRequest(.editor(.binding(.set(\.requestName, "Edited")))))
    var plan = RequestLibraryImport()
    plan.folders = [
      .init(id: UUID(40), name: "Untitled Collection", parent: nil, requests: [saved(4)], reuseExisting: true)
    ]
    await store.send(.collections(.mutationFinished(.imported(plan), .committed, spaceId: Space.defaultID)))
    await store.receive(\.collectionsRequest.showList)
    #expect(store.state.collections.selection == .collection(UUID(40)))
    #expect(store.state.collectionsRequest.pendingChange == nil)
    #expect(store.state.collectionsRequest.editor == nil)
    #expect(store.state.collectionsRequest.tabs.first?.editor.requestName == "Edited")
  }

  @Test
  func `a new request in Collections opens beside the list and keeps its collection selected`() async throws {
    var initial = AppFeature.State()
    initial.collections.library = library(requests: [3])
    initial.collections.selection = .request(UUID(3))
    let store = makeStore(initial)
    store.exhaustivity = .off
    await store.send(.collections(.delegate(.openRequest(saved(3), savedRequestSpaceId: Space.defaultID))))

    await store.send(.collections(.newRequestButtonTapped))
    await store.finish()
    await store.skipReceivedActions()
    #expect(store.state.collections.selection == .collection(UUID(40)))
    #expect(store.state.collectionsRequest.editor?.source == .new)
    #expect(store.state.requestWindow.editor == nil)

    let tabID = try #require(store.state.collectionsRequest.activeTabID)
    await store.send(.collectionsRequest(.editor(.binding(.set(\.urlString, "https://example.com/new")))))
    await store.send(.collections(.delegate(.openRequest(saved(3), savedRequestSpaceId: Space.defaultID))))
    await store.send(.collectionsRequest(.selectTab(tabID)))
    await store.finish()
    #expect(store.state.collectionsRequest.editor?.urlString == "https://example.com/new")

    await store.send(.collectionsRequest(.closeButtonTapped))
    await store.send(.collectionsRequest(.unsavedChoiceMade(.discard)))
    await store.finish()
    #expect(store.state.collectionsRequest.editor?.id == UUID(3))
  }

  @Test
  func `Paste cURL in Collections opens the command as a new request beside the list`() async throws {
    var initial = AppFeature.State()
    initial.collections.library = library(requests: [3])
    initial.collections.selection = .request(UUID(3))
    let store = makeStore(initial)
    store.exhaustivity = .off
    await store.send(.collections(.delegate(.openRequest(saved(3), savedRequestSpaceId: Space.defaultID))))

    let curl = try CurlCommandParser.parse("curl -X POST https://example.com/users")
    await store.send(.collections(.curlPasted(curl)))
    await store.skipReceivedActions()
    let editor = try #require(store.state.collectionsRequest.editor)
    #expect(editor.source == .new)
    #expect(editor.method == "POST")
    #expect(editor.urlString == "https://example.com/users")
    #expect(store.state.collections.selection == .collection(UUID(40)))
    #expect(store.state.requestWindow.editor == nil)
  }

  @Test
  func `a collection shown from a link closes the new request that covers it`() async {
    var initial = AppFeature.State()
    initial.collections.library = library(requests: [3])
    initial.collections.selection = .collection(UUID(40))
    let store = makeStore(initial)
    store.exhaustivity = .off
    await store.send(.collections(.newRequestButtonTapped))
    await store.skipReceivedActions()
    #expect(store.state.collectionsRequest.editor?.source == .new)

    await store.send(.collections(.revealCollection(UUID(40))))
    await store.skipReceivedActions()
    #expect(store.state.collectionsRequest.editor == nil)
  }

  @Test
  func `a saved request is edited in one place: the window's shows in Collections as open there`() async {
    var initial = AppFeature.State()
    initial.collections.library = library(requests: [4])
    initial.collections.selection = .request(UUID(3))
    let store = makeStore(initial)
    store.exhaustivity = .off
    await store.send(.requestWindow(.open(saved(3), savedRequestSpaceId: Space.defaultID)))
    await store.send(.collections(.delegate(.openRequest(saved(4), savedRequestSpaceId: Space.defaultID))))
    await store.skipReceivedActions()
    #expect(store.state.collectionsRequest.editor?.id == UUID(4))

    await store.send(.collections(.delegate(.openRequest(saved(3), savedRequestSpaceId: Space.defaultID))))
    await store.finish()
    await store.skipReceivedActions()
    #expect(store.state.collectionsRequest.editor == nil)
    #expect(store.state.requestWindow.editor?.id == UUID(3))

    await store.send(.requestWindow(.closeButtonTapped))
    await store.receive(\.collections.openRequestButtonTapped)
  }

  @Test
  func `the window letting go of the selected request opens it in Collections, unless the Space can't be used`() async {
    var initial = AppFeature.State()
    initial.collections.library = library(requests: [3])
    initial.collections.selection = .request(UUID(3))
    initial.collections.access = .unavailable
    let store = makeStore(initial)
    store.exhaustivity = .off
    await store.send(.requestWindow(.open(saved(3), savedRequestSpaceId: Space.defaultID)))

    await store.send(.requestWindow(.closeButtonTapped))
    await store.finish()
    #expect(store.state.requestWindow.editor == nil)
    #expect(store.state.collections.alert == nil)
  }

  @Test
  func `Open in New Window moves the request with its edits, and Collections lets it go`() async {
    let shown = LockIsolated(0)
    var initial = AppFeature.State()
    initial.collections.library = library(requests: [3])
    initial.collections.selection = .request(UUID(3))
    let store = makeStore(initial, dependencies: { $0.appShell.showRequestWindow = { shown.withValue { $0 += 1 } } })
    store.exhaustivity = .off
    await store.send(.collections(.delegate(.openRequest(saved(3), savedRequestSpaceId: Space.defaultID))))
    await store.send(.collectionsRequest(.editor(.binding(.set(\.requestName, "Edited")))))

    await store.send(.openInNewWindowButtonTapped)
    await store.finish()
    await store.skipReceivedActions()
    #expect(store.state.requestWindow.editor?.requestName == "Edited")
    #expect(store.state.requestWindow.editor?.hasUnsavedChanges == true)
    #expect(store.state.collectionsRequest.editor == nil)
    #expect(store.state.collectionsRequest.pendingChange == nil)
    #expect(store.state.collections.selection == .request(UUID(3)))
    #expect(shown.value == 1)
  }

  @Test
  func `Open in New Window from a row's menu waits for the window's own unsaved edits`() async {
    var initial = AppFeature.State()
    initial.collections.library = library(requests: [3])
    initial.collections.selection = .request(UUID(3))
    let store = makeStore(initial)
    store.exhaustivity = .off
    await store.send(.requestWindow(.open(draft)))
    await store.send(.requestWindow(.editor(.binding(.set(\.urlString, "https://example.com/changed")))))
    await store.send(.collections(.delegate(.openRequest(saved(3), savedRequestSpaceId: Space.defaultID))))
    await store.send(.collectionsRequest(.editor(.binding(.set(\.requestName, "Edited")))))

    await store.send(.collections(.delegate(.openRequestInWindow(saved(3), savedRequestSpaceId: Space.defaultID))))
    await store.finish()
    await store.skipReceivedActions()
    #expect(store.state.requestWindow.pendingChange != nil)
    #expect(store.state.collectionsRequest.editor?.requestName == "Edited")

    await store.send(.collectionsRequest(.editor(.binding(.set(\.requestName, "Edited again")))))
    await store.send(.requestWindow(.unsavedChoiceMade(.discard)))
    await store.finish()
    await store.skipReceivedActions()
    #expect(store.state.requestWindow.editor?.requestName == "Edited again")
    #expect(store.state.requestWindow.editor?.hasUnsavedChanges == true)
    #expect(store.state.collectionsRequest.editor == nil)
  }

  @Test
  func `a request closed in Collections while the window asks to take it doesn't move`() async {
    var initial = AppFeature.State()
    initial.collections.library = library(requests: [3])
    initial.collections.selection = .request(UUID(3))
    let store = makeStore(initial)
    store.exhaustivity = .off
    await store.send(.requestWindow(.open(draft)))
    await store.send(.requestWindow(.editor(.binding(.set(\.urlString, "https://example.com/changed")))))
    await store.send(.collections(.delegate(.openRequest(saved(3), savedRequestSpaceId: Space.defaultID))))
    await store.send(.collectionsRequest(.editor(.binding(.set(\.requestName, "Edited")))))
    await store.send(.collections(.delegate(.openRequestInWindow(saved(3), savedRequestSpaceId: Space.defaultID))))
    await store.finish()
    await store.skipReceivedActions()
    #expect(store.state.requestWindow.pendingChange != nil)

    await store.send(.collectionsRequest(.closeButtonTapped))
    await store.send(.collectionsRequest(.unsavedChoiceMade(.discard)))
    await store.finish()
    await store.skipReceivedActions()
    #expect(store.state.collectionsRequest.editor == nil)
    #expect(store.state.requestWindow.pendingChange == nil)
    #expect(store.state.requestWindow.editor?.urlString == "https://example.com/changed")
  }

  @Test
  func `Save in Collections saves where the chip says and selects the new row`() async {
    var initial = AppFeature.State()
    initial.collections.library = library(requests: [3])
    initial.collections.selection = .collection(UUID(40))
    let store = makeStore(initial)
    store.exhaustivity = .off
    await store.send(.windowAppeared)
    await store.send(.collections(.delegate(.openRequest(draft, savedRequestSpaceId: nil))))

    await store.send(.collectionsRequest(.editor(.saveToCollectionButtonTapped)))
    await store.receive(\.saveRequest.saveRequested)
    await store.receive(\.collectionsRequest.requestSaved)
    await store.receive(\.collections.focusSavedRequest)
    await store.finish()
    #expect(store.state.saveRequest.lastSaved?.origin == .collections)
    #expect(store.state.collectionsRequest.editor?.isEditingSavedRequest == true)
    #expect(store.state.requestWindow.editor == nil)
  }

  @Test
  func `a selected request that is deleted closes beside the list without asking`() async {
    var initial = AppFeature.State()
    initial.collections.library = library(requests: [3])
    initial.collections.selection = .request(UUID(3))
    let store = makeStore(initial)
    store.exhaustivity = .off
    await store.send(.collections(.delegate(.openRequest(saved(3), savedRequestSpaceId: Space.defaultID))))
    await store.send(.collectionsRequest(.editor(.binding(.set(\.requestName, "Edited")))))

    await store.send(.collections(.libraryLoaded(library(requests: []))))
    await store.finish()
    await store.skipReceivedActions()
    #expect(store.state.collectionsRequest.editor == nil)
    #expect(store.state.collectionsRequest.pendingChange == nil)
  }

  @Test
  func `a Space Lens can no longer reach closes its saved request without asking`() async {
    var initial = AppFeature.State()
    let saved = RepeatableRequest(
      id: UUID(4),
      source: .saved(UUID(4)),
      name: "Credentialed",
      method: "GET",
      urlString: "https://private.example.com",
      headers: [OrderedRequestHeader(name: "Authorization", value: "Bearer secret")],
    )
    initial.requestWindow.editor = withDependencies {
      $0.uuid = .incrementing
    } operation: {
      RequestEditor.State(request: saved, savedRequestSpaceId: Space.defaultID)
    }
    initial.requestWindow.editor?.requestName = "Edited"
    let store = makeStore(initial)

    await store.send(.workspaceAccessChanged(.unavailable)) { $0.access = .unavailable }
    await store.receive(\.requestWindow.savedRequestSpaceBecameUnavailable) { $0.requestWindow.editor = nil }
    await store.receive(\.collectionsRequest.savedRequestSpaceBecameUnavailable)
    await store.receive(\.requestWindow.workspaceAccessChanged) {
      $0.requestWindow.access = .unavailable
      $0.requestWindow.variables.canEditSources = false
      $0.requestWindow.environments.allowEditing(false)
    }
    await store.receive(\.collectionsRequest.workspaceAccessChanged) {
      $0.collectionsRequest.access = .unavailable
      $0.collectionsRequest.variables.canEditSources = false
      $0.collectionsRequest.environments.allowEditing(false)
    }
    await store.receive(\.collections.workspaceAccessChanged) {
      $0.collections.access = .unavailable
      $0.collections.environments.allowEditing(false)
    }
    await store.receive(\.rules.workspaceAccessChanged) { $0.rules.access = .unavailable }
    await store.receive(\.traffic.workspaceAccessChanged) { $0.traffic.access = .unavailable }
    await store.receive(\.saveRequest.workspaceAccessChanged) { $0.saveRequest.access = .unavailable }
  }

  @Test
  func `switching Space tells every feature that follows it`() async {
    let other = UUID(9)
    let store = makeStore(withSpace(other))

    await store.send(.spaces(.spaceSelected(other))) { $0.spaces.activeSpaceId = other }
    await store.receive(\.requestWindow.activeSpaceChanged) {
      $0.requestWindow.activeSpaceId = other
      $0.requestWindow.variables.showSpace(other)
      $0.requestWindow.environments.showSpace(other)
    }
    await store.receive(\.collectionsRequest.activeSpaceChanged) {
      $0.collectionsRequest.activeSpaceId = other
      $0.collectionsRequest.variables.showSpace(other)
      $0.collectionsRequest.environments.showSpace(other)
    }
    await store.receive(\.collections.activeSpaceChanged) {
      $0.collections.spaceId = other
      $0.collections.environments.showSpace(other)
    }
    await store.receive(\.sessions.activeSpaceChanged) { $0.sessions.spaceId = other }
    await store.receive(\.rules.activeSpaceChanged) { $0.rules.spaceId = other }
    await store.receive(\.traffic.activeSpaceChanged) { $0.traffic.activeSpaceId = other }
    await store.receive(\.saveRequest.activeSpaceChanged) { $0.saveRequest.spaceId = other }
  }

  @Test
  func `the sidebar's Space menu reaches its child`() async {
    let work = Space(id: UUID(9), name: "Work", sortOrder: 1)
    var initial = AppFeature.State()
    initial.spaceMenu.sharing = [work.id: .init(access: .personal, participantCount: 0)]
    let store = TestStore(initialState: initial) { AppFeature() } withDependencies: {
      $0.spaceManagement.contents = { _ in SpaceContents(rules: 2) }
    }

    await store.send(.spaceMenu(.deleteButtonTapped(work)))
    await store.receive(\.spaceMenu.spaceContentsLoaded) {
      $0.spaceMenu.deletingContents = SpaceContents(rules: 2)
      $0.spaceMenu.deletingSpace = work
    }
  }

  @Test
  func `a sync reload that drops the active Space moves every feature to Default`() async {
    let gone = UUID(9)
    var initial = withSpace(gone)
    initial.spaces.activeSpaceId = gone
    let defaultSpace = initial.spaces.spaces[0]
    let store = makeStore(initial)

    await store.send(.spaces(.syncSnapshotLoaded(spaces: [defaultSpace], themes: [:], activeSpaceId: Space.defaultID))) {
      $0.spaces = SpaceFeature.State(spaces: [defaultSpace])
    }
    await store.receive(\.requestWindow.activeSpaceChanged) {
      $0.requestWindow.activeSpaceId = Space.defaultID
      $0.requestWindow.variables.showSpace(Space.defaultID)
      $0.requestWindow.environments.showSpace(Space.defaultID)
    }
    await store.receive(\.collectionsRequest.activeSpaceChanged) {
      $0.collectionsRequest.activeSpaceId = Space.defaultID
      $0.collectionsRequest.variables.showSpace(Space.defaultID)
      $0.collectionsRequest.environments.showSpace(Space.defaultID)
    }
    await store.receive(\.collections.activeSpaceChanged)
    await store.receive(\.sessions.activeSpaceChanged)
    await store.receive(\.rules.activeSpaceChanged)
    await store.receive(\.traffic.activeSpaceChanged)
    await store.receive(\.saveRequest.activeSpaceChanged)
  }

  private func withSpace(_ id: UUID) -> AppFeature.State {
    var state = AppFeature.State()
    state.spaces = SpaceFeature.State(spaces: [.makeDefault(), Space(id: id, name: "Work", sortOrder: 1)])
    return state
  }

  private func makeStore(
    _ initial: AppFeature.State = AppFeature.State(),
    dependencies: @escaping (inout DependencyValues) -> Void = { _ in },
  ) -> TestStoreOf<AppFeature> {
    TestStore(initialState: initial) {
      AppFeature()
    } withDependencies: { [savedCollection] in
      $0.appShell.showRequestWindow = {
      }
      $0.appShell.closeRequestWindow = {
      }
      $0.defaultInMemoryStorage = InMemoryStorage()
      $0.defaultAppStorage = UserDefaults(suiteName: "AppFeatureTests.\(UUID().uuidString)")!
      $0.uuid = .incrementing
      $0.date.now = Date(timeIntervalSinceReferenceDate: 0)
      $0.spaceAccess = .personal
      $0[WorkspaceStoreClient.self].write = { _ in .savedInCollection(savedCollection) }
      dependencies(&$0)
    }
  }

  private func saved(_ number: Int) -> RepeatableRequest {
    RepeatableRequest(
      id: UUID(number),
      source: .saved(UUID(number)),
      name: "Saved \(number)",
      method: "GET",
      urlString: "https://example.com/\(number)",
    )
  }

  private func library(requests: [Int]) -> CollectionsRequest.Value {
    .init(
      collections: [untitled(UUID(40))],
      requests: requests.map {
        SavedRequestSummary(
          id: UUID($0),
          collectionId: UUID(40),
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

  private func editor(
    _ request: RepeatableRequest,
    in spaceID: UUID? = nil,
    location: UUID? = nil,
  ) -> RequestEditor.State {
    var editor = RequestEditor.State(request: request)
    editor.variablesSpaceId = spaceID
    editor.saveLocationID = location
    return editor
  }

  private func ruleEditorShowingModel() -> MapLocalEditorFeature.State {
    let rule = MapLocalRule(
      id: UUID(1),
      name: "Orders",
      matchPattern: "*/orders",
      responseSource: .inlineBody,
      responseBody: #"{"id": 1}"#,
      responseContentType: "application/json",
    )
    var mapLocal = MapLocalEditorFeature.State(mode: .edit(rule), spaceId: Space.defaultID, id: UUID(2))
    mapLocal.showsModel = true
    return mapLocal
  }

  private func savedEditor(_ request: RepeatableRequest, edited urlString: String, as id: UUID) -> RequestEditor.State {
    var edited = request
    edited.urlString = urlString
    return RequestEditor.State(
      request: RepeatableRequest(
        id: id,
        source: .saved(id),
        name: request.name,
        method: edited.method,
        urlString: urlString,
      ),
      savedRequestSpaceId: Space.defaultID,
    )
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
}
