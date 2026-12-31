import ComposableArchitecture
import EnvironmentsFeature
import Foundation
import LensDatabase
import LensFoundation
import SpaceAccessClient
import SQLiteData
import Testing
@testable import RequestWindowFeature

@MainActor
struct RequestWindowFeatureTests {
  @Test
  func `switcher uses recency and forgets closed tabs`() {
    var state = RequestWindowFeature.State()
    for index in 1 ... 7 {
      state.showTab(editor(request("Tab", index)))
    }
    #expect(state.switcherIDs == [7, 6, 5, 4, 3].map { UUID($0) })
    state.activeTabID = UUID(1)
    #expect(state.switcherIDs.first == UUID(1))
    state.removeTab(UUID(1), showsPrevious: true)
    #expect(state.activeTabID == UUID(7))
    #expect(state.switcherIDs == [7, 6, 5, 4, 3].map { UUID($0) })
  }

  @Test
  func `opening a request replaces one with nothing edited`() async {
    let store = makeStore()
    let first = request("first", 1)
    let second = request("second", 2)

    await store.send(.open(first)) { $0.editor = editor(first) }
    await store.send(.open(second)) { $0.editor = editor(second) }
  }

  @Test
  func `an edited request waits for Save, Discard or Cancel before it is replaced`() async {
    let store = makeStore()
    let edited = request("edited", 3)
    let next = request("next", 4)
    await store.send(.open(edited)) { $0.editor = editor(edited) }
    await edit(store, url: "https://example.com/changed")

    await store.send(.open(next)) { $0.pendingChange = .open(editor(next)) }
    await store.send(.unsavedChoiceMade(.cancel)) { $0.pendingChange = nil }

    await store.send(.open(next)) { $0.pendingChange = .open(editor(next)) }
    await store.send(.unsavedChoiceMade(.discard)) {
      $0.pendingChange = nil
      $0.editor = editor(next)
    }
  }

  @Test
  func `closing an edited request asks first`() async {
    let store = makeStore()
    let edited = request("edited", 3)
    await store.send(.open(edited)) { $0.editor = editor(edited) }
    await store.send(.editor(.binding(.set(\.requestName, "renamed")))) { $0.editor?.requestName = "renamed" }

    await store.send(.closeButtonTapped) { $0.pendingChange = .close }
    await store.send(.unsavedChoiceMade(.discard)) {
      $0.pendingChange = nil
      $0.editor = nil
    }
  }

  @Test
  func `Save stores an edited saved request, then opens the next one`() async throws {
    let database = try LensDatabase.makeTemporary()
    let collection = SavedRequestCollection(
      id: UUID(600),
      spaceId: Space.defaultID,
      name: "API",
      sortOrder: 0,
      createdAtTimeInterval: 0,
    )
    let stored = SavedRequest(
      id: UUID(601),
      collectionId: collection.id,
      name: "Before",
      method: "GET",
      urlString: "https://example.com/before",
      headersData: Data("[]".utf8),
      sortOrder: 0,
      createdAtTimeInterval: 0,
    )
    try await database.write { db in
      try SavedRequestCollection.insert { collection }.execute(db)
      try SavedRequest.insert { stored }.execute(db)
    }
    let saved = RepeatableRequest(
      id: stored.id,
      source: .saved(stored.id),
      name: stored.name,
      method: stored.method,
      urlString: stored.urlString,
    )
    let next = request("next", 4)
    let store = makeStore {
      $0.defaultDatabase = database
      $0.spaceAccess = .personal
    }
    await store.send(.open(saved, savedRequestSpaceId: Space.defaultID)) {
      $0.editor = editor(saved, savedIn: Space.defaultID)
    }
    await store.send(.editor(.binding(.set(\.requestName, "After")))) { $0.editor?.requestName = "After" }
    await store.send(.open(next)) { $0.pendingChange = .open(editor(next)) }

    await store.send(.unsavedChoiceMade(.save))
    await store.receive(\.editor.saveChangesButtonTapped) { $0.editor?.isSaving = true }
    let after = try #require(store.state.editor?.request)
    await store.receive(\.editor.changesSaved) {
      $0.editor?.isSaving = false
      $0.editor?.originalRequest = after
    }
    await store.receive(\.editor.delegate.changesSaved) {
      $0.pendingChange = nil
      $0.editor = editor(next)
    }

    let name = try await database.read { db in try SavedRequest.find(stored.id).fetchOne(db)?.name }
    #expect(name == "After")
  }

  @Test
  func `Save on a request not yet in Collections opens Save Request and waits for it`() async {
    let store = makeStore()
    let draft = request("draft", 5)
    let next = request("next", 4)
    await store.send(.activeSpaceChanged(Space.defaultID)) { $0.activate(Space.defaultID) }
    await store.send(.open(draft)) { $0.editor = editor(draft, in: Space.defaultID) }
    await edit(store, url: "https://example.com/changed")
    let edited = try? #require(store.state.editor?.request)

    await store.send(.open(next)) { $0.pendingChange = .open(editor(next, in: Space.defaultID)) }
    await store.send(.unsavedChoiceMade(.save)) { $0.isAwaitingSaveRequest = true }
    await store.receive(\.delegate.saveToCollection)
    #expect(store.state.editor?.request == edited)

    await store.send(.saveRequestFinished(didSave: false)) {
      $0.isAwaitingSaveRequest = false
      $0.pendingChange = nil
    }

    await store.send(.open(next)) { $0.pendingChange = .open(editor(next, in: Space.defaultID)) }
    await store.send(.unsavedChoiceMade(.save)) { $0.isAwaitingSaveRequest = true }
    await store.receive(\.delegate.saveToCollection)
    await store.send(.saveRequestFinished(didSave: true)) {
      $0.isAwaitingSaveRequest = false
      $0.pendingChange = nil
      $0.editor = editor(next, in: Space.defaultID)
    }
  }

  @Test
  func `Save to Collection in a Space Lens can't change says why and drops the pending change`() async {
    let refreshes = LockIsolated<[UUID]>([])
    let store = makeStore {
      $0.spaceAccess = SpaceAccessClient(
        access: { _ in .viewer },
        requestRefresh: { id in refreshes.withValue { $0.append(id) } },
      )
    }
    let draft = request("draft", 5)
    await store.send(.activeSpaceChanged(Space.defaultID)) { $0.activate(Space.defaultID) }
    await store.send(.workspaceAccessChanged(.viewer)) {
      $0.access = .viewer
      $0.variables.canEditSources = false
      $0.environments.allowEditing(false)
    }
    await store.send(.open(draft)) {
      $0.editor = editor(draft, in: Space.defaultID)
      $0.editor?.access = .viewer
    }
    await edit(store, url: "https://example.com/changed")
    await store.send(.closeButtonTapped) { $0.pendingChange = .close }

    await store.send(.unsavedChoiceMade(.save)) {
      $0.pendingChange = nil
      $0.editor?.alert = .savingRequestFailed(WorkspaceMutationError.readOnly.localizedDescription)
    }
    #expect(refreshes.value == [Space.defaultID])
  }

  @Test
  func `switching Space closes a request saved in another Space and keeps one that isn't saved`() async {
    let otherSpace = UUID(700)
    let store = makeStore()
    let saved = request("saved", 6, savedIn: otherSpace)
    let draft = request("draft", 5)
    let traffic = RepeatableRequest(
      id: UUID(701),
      source: .transaction,
      name: "Traffic draft",
      method: "POST",
      urlString: "https://example.com/traffic",
    )
    await store.send(.activeSpaceChanged(otherSpace)) { $0.activate(otherSpace) }
    await store.send(.open(saved, savedRequestSpaceId: otherSpace)) {
      $0.editor = editor(saved, savedIn: otherSpace, in: otherSpace)
    }

    await store.send(.activeSpaceChanged(Space.defaultID)) {
      $0.activate(Space.defaultID)
      $0.editor = nil
    }

    await store.send(.open(draft)) { $0.editor = editor(draft, in: Space.defaultID) }
    await store.send(.activeSpaceChanged(otherSpace)) { $0.activate(otherSpace) }
    await store.send(.open(traffic)) { $0.editor = editor(traffic, in: otherSpace) }
    await store.send(.activeSpaceChanged(Space.defaultID)) { $0.activate(Space.defaultID) }
  }

  @Test
  func `switching Space asks before closing an edited saved request`() async {
    let otherSpace = UUID(702)
    let store = makeStore()
    let saved = request("saved", 6, savedIn: otherSpace)
    await store.send(.open(saved, savedRequestSpaceId: otherSpace)) { $0.editor = editor(saved, savedIn: otherSpace) }
    await store.send(.editor(.binding(.set(\.requestName, "edited")))) { $0.editor?.requestName = "edited" }

    await store.send(.activeSpaceChanged(Space.defaultID)) {
      $0.activate(Space.defaultID)
      $0.pendingChange = .close
    }
  }

  @Test
  func `a Space that becomes unavailable closes its request, asking first over edits`() async {
    let store = makeStore()
    let draft = request("draft", 5)
    await store.send(.open(draft)) { $0.editor = editor(draft) }
    await edit(store, url: "https://example.com/changed")

    await store.send(.workspaceAccessChanged(.unavailable)) {
      $0.access = .unavailable
      $0.variables.canEditSources = false
      $0.environments.allowEditing(false)
      $0.editor?.access = .unavailable
      $0.pendingChange = .close
    }
  }

  @Test
  func `a deleted or unusable saved request closes without asking, and edits stay as a request that isn't saved`() async {
    let store = makeStore()
    let saved = request("saved", 6, savedIn: Space.defaultID)
    await store.send(.open(saved, savedRequestSpaceId: Space.defaultID)) { $0.editor = editor(saved, savedIn: Space.defaultID) }
    await store.send(.requestDeleted(UUID(999)))
    await store.send(.requestDeleted(saved.id)) { $0.editor = nil }

    await store.send(.open(saved, savedRequestSpaceId: Space.defaultID)) { $0.editor = editor(saved, savedIn: Space.defaultID) }
    await store.send(.editor(.binding(.set(\.requestName, "edited")))) { $0.editor?.requestName = "edited" }
    await store.send(.requestDeleted(saved.id)) { state in
      withDependencies { $0.uuid = .incrementing } operation: { state.editor?.becomeUnsaved() }
    }
    #expect(store.state.editor?.source == .new)
    await store.send(.closeButtonTapped) { $0.pendingChange = .close }
    await store.send(.unsavedChoiceMade(.discard)) {
      $0.editor = nil
      $0.pendingChange = nil
    }

    await store.send(.open(saved, savedRequestSpaceId: Space.defaultID)) { $0.editor = editor(saved, savedIn: Space.defaultID) }
    await store.send(.savedRequestSpaceBecameUnavailable(Space.defaultID)) { $0.editor = nil }
  }

  @Test
  func `a request moved from another place arrives with its edits, asking first over the ones here`() async {
    let store = makeStore()
    let saved = request("saved", 7, savedIn: Space.defaultID)
    var moved = editor(saved, savedIn: Space.defaultID)
    moved.requestName = "edited elsewhere"

    await store.send(.adopt(moved)) { $0.editor = moved }
    #expect(store.state.editor?.hasUnsavedChanges == true)

    await store.send(.requestMoved(UUID(999)))
    await store.send(.requestMoved(saved.id)) { $0.editor = nil }

    let own = request("own", 8)
    await store.send(.open(own)) { $0.editor = editor(own) }
    await edit(store, url: "https://example.com/changed")
    await store.send(.adopt(moved)) { $0.pendingChange = .open(moved) }
    await store.send(.unsavedChoiceMade(.cancel)) { $0.pendingChange = nil }
  }

  private func edit(_ store: TestStoreOf<RequestWindowFeature>, url: String) async {
    await store.send(.editor(.binding(.set(\.urlString, url)))) { $0.editor?.urlString = url }
  }

  private func makeStore(
    dependencies: @escaping (inout DependencyValues) -> Void = { _ in }
  ) -> TestStoreOf<RequestWindowFeature> {
    TestStore(initialState: RequestWindowFeature.State()) {
      RequestWindowFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      dependencies(&$0)
    }
  }

  private func request(_ name: String, _ number: Int, savedIn spaceID: UUID? = nil) -> RepeatableRequest {
    let id = UUID(number)
    return RepeatableRequest(
      id: id,
      source: spaceID == nil ? .new : .saved(id),
      name: name,
      method: "GET",
      urlString: "https://example.com/\(name)",
    )
  }

  private func editor(
    _ request: RepeatableRequest,
    savedIn spaceID: UUID? = nil,
    in activeSpace: UUID? = nil,
  ) -> RequestEditor.State {
    var editor = RequestEditor.State(request: request, savedRequestSpaceId: spaceID)
    editor.variablesSpaceId = activeSpace
    return editor
  }
}

extension RequestWindowFeature.State {
  fileprivate mutating func activate(_ spaceId: UUID) {
    activeSpaceId = spaceId
    variables.showSpace(spaceId)
    environments.showSpace(spaceId)
    editor?.variablesSpaceId = spaceId
  }
}
