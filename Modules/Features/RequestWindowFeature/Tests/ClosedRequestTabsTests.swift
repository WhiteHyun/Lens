import ComposableArchitecture
import Foundation
import LensDatabase
import LensFoundation
import ProxyControlClient
import RequestSenderClient
import SpaceAccessClient
import SQLiteData
import Testing
@testable import RequestWindowFeature

@MainActor
struct ClosedRequestTabsTests {
  @Test
  func `closing a tab behind the one in view leaves that one in view`() async {
    let store = await makeStore(open: 1, 2, 3)
    await store.send(.closeTabButtonTapped(UUID(1)))
    #expect(ids(store) == [2, 3].map { UUID($0) })
    #expect(store.state.activeTabID == UUID(3))
    #expect(store.state.pendingChange == nil)
  }

  @Test
  func `closing the tab in view shows the one used before it, not the one beside it`() async {
    let store = await makeStore(open: 1, 2, 3)
    await store.send(.selectTab(UUID(1)))
    await store.send(.selectTab(UUID(2)))
    await store.send(.closeButtonTapped)
    #expect(store.state.activeTabID == UUID(1))
  }

  @Test
  func `closing an edited tab brings it into view to ask, and Discard goes back`() async {
    let store = await makeStore(open: 1, 2, 3)
    await edit(store, tab: 1, url: "https://example.com/edited")
    await store.send(.selectTab(UUID(3)))

    await store.send(.closeTabButtonTapped(UUID(1)))
    #expect(store.state.activeTabID == UUID(1))
    #expect(store.state.pendingChange == .closeTabs([UUID(1)], returnsToList: false))
    await store.send(.closeTabButtonTapped(UUID(2)))
    #expect(store.state.tabs.count == 3)

    await store.send(.unsavedChoiceMade(.cancel))
    #expect(store.state.tabs.count == 3)
    #expect(store.state.activeTabID == UUID(1))

    await store.send(.selectTab(UUID(3)))
    await store.send(.closeTabButtonTapped(UUID(1)))
    await store.send(.unsavedChoiceMade(.discard))
    #expect(ids(store) == [2, 3].map { UUID($0) })
    #expect(store.state.activeTabID == UUID(3))
  }

  @Test
  func `a tab closed while the list has the place leaves it to the list`() async {
    let store = await makeStore(open: 1, 2)
    await edit(store, tab: 1, url: "https://example.com/edited")
    await store.send(.showList)
    await store.send(.closeTabButtonTapped(UUID(2)))
    #expect(store.state.editor == nil)
    await store.send(.closeTabButtonTapped(UUID(1)))
    #expect(store.state.editor?.id == UUID(1))
    await store.send(.unsavedChoiceMade(.discard))
    #expect(store.state.tabs.isEmpty)
    #expect(store.state.editor == nil)
  }

  @Test
  func `Close Others keeps the tab it was chosen on and asks once, by name`() async {
    let store = await makeStore(open: 1, 2, 3, 4)
    await edit(store, tab: 1, url: "https://example.com/edited")
    await edit(store, tab: 4, url: "https://example.com/edited")
    await store.send(.selectTab(UUID(3)))

    await store.send(.closeOtherTabsButtonTapped(UUID(2)))
    #expect(store.state.tabs.count == 4)
    #expect(store.state.activeTabID == UUID(3))
    let message = store.state.alert?.message.map { String(state: $0) }
    #expect(message == "Request 1, Request 4")

    await store.send(.alert(.presented(.reviewButtonTapped(UUID(1)))))
    #expect(store.state.tabs.count == 4)
    #expect(store.state.activeTabID == UUID(1))

    await store.send(.closeOtherTabsButtonTapped(UUID(2)))
    let others = [1, 3, 4].map { UUID($0) }
    await store.send(.alert(.presented(.discardAllButtonTapped(others))))
    #expect(ids(store) == [UUID(2)])
    #expect(store.state.activeTabID == UUID(2))
  }

  @Test
  func `Close to the Right with one edited tab asks about it and closes all after the answer`() async {
    let store = await makeStore(open: 1, 2, 3, 4)
    await edit(store, tab: 3, url: "https://example.com/edited")
    await store.send(.selectTab(UUID(1)))
    await store.send(.closeTabsToTheRightButtonTapped(UUID(2)))
    #expect(store.state.activeTabID == UUID(3))
    #expect(store.state.alert == nil)
    await store.send(.unsavedChoiceMade(.discard))
    #expect(ids(store) == [1, 2].map { UUID($0) })
    #expect(store.state.activeTabID == UUID(1))
  }

  @Test
  func `a request being saved keeps its tab`() async {
    let store = await makeStore(open: 1, 2, 3)
    await store.send(.selectTab(UUID(2)))
    await store.send(.editor(.binding(.set(\.isSaving, true))))

    await store.send(.closeButtonTapped)
    await store.send(.closeTabButtonTapped(UUID(2)))
    #expect(store.state.tabs.count == 3)
    await store.send(.closeOtherTabsButtonTapped(UUID(3)))
    #expect(ids(store) == [2, 3].map { UUID($0) })
    #expect(store.state.activeTabID == UUID(2))
  }

  @Test
  func `closing a tab cancels the request it is sending, however it is closed`() async {
    let server = SilentServer()
    let store = await makeStore(open: 1, 2, 3, 4, 5) { $0.requestSender = server.client }
    for id in 1 ... 5 {
      await store.send(.selectTab(UUID(id)))
      await store.send(.editor(.sendButtonTapped))
    }
    await store.send(.closeButtonTapped)
    await store.send(.closeTabButtonTapped(UUID(1)))
    await store.send(.closeTabsToTheRightButtonTapped(UUID(3)))
    await store.send(.closeOtherTabsButtonTapped(UUID(3)))
    #expect(ids(store) == [UUID(3)])
    #expect(store.state.activeTab?.editor.isSending == true)

    await store.send(.closeButtonTapped)
    await store.finish()
    #expect(server.asked.value.count == 5)
    #expect(Set(server.stopped.value) == Set(server.asked.value))
  }

  @Test
  func `an edited tab asks about its edits, and its request goes on until the answer`() async {
    let server = SilentServer()
    let store = await makeStore(open: 1, 2) { $0.requestSender = server.client }
    await edit(store, tab: 2, url: "https://example.com/edited")
    await store.send(.editor(.sendButtonTapped))

    await store.send(.closeButtonTapped)
    #expect(store.state.pendingChange == .close)
    await store.send(.unsavedChoiceMade(.cancel))
    #expect(store.state.activeTab?.editor.isSending == true)

    await store.send(.closeButtonTapped)
    await store.send(.unsavedChoiceMade(.discard))
    #expect(ids(store) == [UUID(1)])
    await store.finish()
    #expect(server.stopped.value.count == 1)
  }

  @Test
  func `Save saves the edits first, then the tab closes and its request ends`() async throws {
    let server = SilentServer()
    let database = try makeDatabase(requests: [1, 2])
    let store = await makeStore(open: 1, 2) {
      $0.defaultDatabase = database
      $0.requestSender = server.client
      $0.spaceAccess = .personal
    }
    await edit(store, tab: 2, url: "https://example.com/edited")
    await store.send(.editor(.sendButtonTapped))

    await store.send(.closeButtonTapped)
    await store.send(.unsavedChoiceMade(.save))
    await store.finish()
    await store.skipReceivedActions()
    #expect(ids(store) == [UUID(1)])
    #expect(server.stopped.value.count == 1)
    let saved = try await database.read { db in try SavedRequest.find(UUID(2)).fetchOne(db)?.urlString }
    #expect(saved == "https://example.com/edited")
  }

  @Test
  func `a tab closed while it sends comes back saying it was cancelled, and sends again`() async throws {
    let now = LockIsolated(Date(timeIntervalSinceReferenceDate: 100))
    let store = await makeStore(open: 1, 2) {
      $0.date = DateGenerator { now.value }
      $0.requestSender = SilentServer().client
    }
    await store.send(.editor(.sendButtonTapped))
    now.withValue { $0 += 3.5 }
    await store.send(.closeButtonTapped)
    await store.send(.reopenClosedRequestButtonTapped)

    let tab = try #require(store.state.activeTab)
    #expect(tab.id == UUID(2))
    #expect(!tab.editor.isSending)
    #expect(tab.editor.lastSend?.cancellation?.after == 3.5)
    #expect(tab.history.entries.map(\.result.cancellation) == [tab.editor.lastSend?.cancellation])

    await store.send(.editor(.sendButtonTapped))
    await store.receive(\.tabs)
    #expect(store.state.activeTab?.editor.isSending == true)
    await store.send(.closeButtonTapped)
    await store.finish()
  }

  @Test
  func `a tab that waits for the proxy closes, and nothing is sent once it runs`() async {
    let started = Signal()
    let server = SilentServer()
    let store = await makeStore(open: 1, 2) {
      $0.proxyControl.start = {
        await started.comes()
        return nil
      }
      $0.requestSender = server.client
    }
    await store.send(.editor(.startProxyAndSendButtonTapped))
    await store.send(.closeButtonTapped)
    #expect(ids(store) == [UUID(1)])
    started.give()
    await store.finish()
    #expect(server.asked.value.isEmpty)

    await store.send(.reopenClosedRequestButtonTapped)
    #expect(store.state.activeTab?.editor.isStartingProxy == false)
  }

  @Test
  func `deleting the request in view shows the one used before it`() async {
    let store = await makeStore(open: 1, 2, 3)
    await store.send(.selectTab(UUID(1)))
    await store.send(.selectTab(UUID(3)))
    await store.send(.requestDeleted(UUID(3)))
    #expect(store.state.activeTabID == UUID(1))
    await store.send(.requestMoved(UUID(1)))
    #expect(store.state.editor == nil)
  }

  @Test
  func `a closed request comes back to its place with its edits, section and sends`() async throws {
    let store = await makeStore(open: 1, 2, 3, saved: false)
    await store.send(.selectTab(UUID(2)))
    await store.send(.editor(.addHeaderButtonTapped))
    await store.receive(\.tabs)
    await store.send(.editor(.binding(.set(\.selectedSection, .headers))))
    await store.receive(\.tabs)
    await store.send(.editor(.sendButtonTapped))
    await store.receive(\.tabs)
    await store.skipReceivedActions()
    let before = try #require(store.state.activeTab)
    #expect(before.history.entries.count == 1)

    await store.send(.closeButtonTapped)
    await store.send(.unsavedChoiceMade(.discard))
    #expect(ids(store) == [1, 3].map { UUID($0) })
    #expect(store.state.nextClosedRequestID == UUID(2))

    await store.send(.reopenClosedRequestButtonTapped)
    #expect(ids(store) == [1, 2, 3].map { UUID($0) })
    #expect(store.state.activeTabID == UUID(2))
    expectNoDifference(store.state.activeTab, before)
    #expect(store.state.nextClosedRequestID == nil)
  }

  @Test
  func `pressed again it brings back the request closed before`() async {
    let store = await makeStore(open: 1, 2, 3, saved: false)
    for id in [2, 1] {
      await store.send(.closeTabButtonTapped(UUID(id)))
      await store.send(.unsavedChoiceMade(.discard))
    }
    await store.send(.reopenClosedRequestButtonTapped)
    #expect(store.state.activeTabID == UUID(1))
    await store.send(.reopenClosedRequestButtonTapped)
    #expect(store.state.activeTabID == UUID(2))
    #expect(ids(store) == [1, 2, 3].map { UUID($0) })
    await store.send(.reopenClosedRequestButtonTapped)
    #expect(store.state.tabs.count == 3)
  }

  @Test
  func `the last twenty come back`() {
    var state = RequestWindowFeature.State()
    for id in 1 ... 25 {
      state.showTab(editor(request(id)))
      state.tabs[id: UUID(id)]?.isPreview = false
    }
    state.closeTabs(Array(state.tabs.ids))
    let kept = state.closedTabs.entries(in: nil).map(\.tab.id)
    #expect(kept == (6 ... 25).map { UUID($0) })
  }

  @Test
  func `a request opened again since is selected, and one in view gives way to the one before it`() async {
    let store = await makeStore(open: 1, 2, 3)
    for id in [1, 2] {
      await store.send(.closeTabButtonTapped(UUID(id)))
    }
    await store.send(.open(request(2)))
    await store.send(.keepRequest(UUID(2)))
    await store.send(.selectTab(UUID(3)))
    await store.send(.reopenClosedRequestButtonTapped)
    #expect(store.state.activeTabID == UUID(2))
    #expect(ids(store) == [3, 2].map { UUID($0) })

    await store.send(.closeButtonTapped)
    await store.send(.open(request(2)))
    #expect(store.state.nextClosedRequestID == UUID(1))
    await store.send(.reopenClosedRequestButtonTapped)
    #expect(store.state.activeTabID == UUID(1))
  }

  @Test
  func `discarded edits go back into the request opened again since`() async throws {
    let store = await makeStore(open: 1, 2)
    await edit(store, tab: 1, url: "https://example.com/edited")
    await store.send(.closeButtonTapped)
    await store.send(.unsavedChoiceMade(.discard))
    await store.send(.open(request(1)))
    await store.send(.closeButtonTapped)
    await store.send(.open(request(1)))
    #expect(store.state.editor?.hasUnsavedChanges == false)
    #expect(store.state.nextClosedRequestID == UUID(1))

    let shown = try #require(store.state.editor)
    await store.send(.reopenClosedRequestButtonTapped)
    await store.receive(\.reopenedRequestLoaded)
    let tab = try #require(store.state.activeTab)
    #expect(tab.editor.id == UUID(1))
    #expect(tab.editor.rowsReplaced != shown.rowsReplaced)
    #expect(tab.editor.urlString == "https://example.com/edited")
    #expect(tab.editor.hasUnsavedChanges)
    #expect(!tab.isPreview)
    #expect(store.state.tabs.count == 2)
  }

  @Test
  func `discarded edits don't replace what was typed since, and the command is off`() async {
    let store = await makeStore(open: 1, 2)
    await edit(store, tab: 1, url: "https://example.com/edited")
    await store.send(.closeButtonTapped)
    await store.send(.unsavedChoiceMade(.discard))
    await store.send(.open(request(1)))
    #expect(store.state.nextClosedRequestID == UUID(1))

    await edit(store, tab: 1, url: "https://example.com/again")
    #expect(store.state.nextClosedRequestID == nil)
    await store.send(.reopenClosedRequestButtonTapped)
    #expect(store.state.editor?.urlString == "https://example.com/again")
    #expect(store.state.tabs.count == 2)
  }

  @Test
  func `discarded edits don't replace what was saved since`() async {
    let store = await makeStore(open: 1, 2, 3)
    await store.send(.closeTabButtonTapped(UUID(3)))
    await edit(store, tab: 1, url: "https://example.com/discarded")
    await store.send(.closeButtonTapped)
    await store.send(.unsavedChoiceMade(.discard))
    await store.send(.open(request(1), savedRequestSpaceId: Space.defaultID))
    await edit(store, tab: 1, url: "https://example.com/saved")
    await store.send(.editor(.saveChangesButtonTapped))
    await store.receive(\.editor.delegate.changesSaved)
    #expect(store.state.editor?.hasUnsavedChanges == false)
    #expect(store.state.nextClosedRequestID == UUID(3))

    await store.send(.closeButtonTapped)
    await store.send(.reopenClosedRequestButtonTapped)
    await store.receive(\.reopenedRequestLoaded)
    #expect(store.state.editor?.urlString == "https://example.com/saved")
    await store.send(.reopenClosedRequestButtonTapped)
    #expect(store.state.activeTabID == UUID(3))
    #expect(store.state.tabs[id: UUID(1)]?.editor.urlString == "https://example.com/saved")
  }

  @Test
  func `discarded edits go back into a request renamed since`() async throws {
    let store = await makeStore(open: 1, 2)
    await edit(store, tab: 1, url: "https://example.com/edited")
    await store.send(.closeButtonTapped)
    await store.send(.unsavedChoiceMade(.discard))
    await store.send(.open(request(1), savedRequestSpaceId: Space.defaultID))
    await store.send(.tabs(.element(id: UUID(1), action: .editor(.tabNameCommitted("Renamed")))))
    await store.receive(\.editor.delegate.changesSaved)

    await store.send(.reopenClosedRequestButtonTapped)
    await store.receive(\.reopenedRequestLoaded)
    let editor = try #require(store.state.editor)
    #expect(editor.requestName == "Renamed")
    #expect(editor.urlString == "https://example.com/edited")
    #expect(editor.hasUnsavedChanges)
  }

  @Test
  func `an empty new request and a replaced preview aren't kept, a preview closed by hand is`() async {
    let store = await makeStore(open: 1)
    var empty = request(5, saved: false)
    empty.name = ""
    empty.urlString = "https://"
    await store.send(.open(empty))
    await store.send(.closeButtonTapped)
    #expect(store.state.nextClosedRequestID == nil)

    await store.send(.open(request(6)))
    await store.send(.open(request(7)))
    #expect(store.state.tabs.count == 2)
    #expect(store.state.nextClosedRequestID == nil)
    await store.send(.closeButtonTapped)
    #expect(store.state.nextClosedRequestID == UUID(7))
  }

  @Test
  func `each Space has its own, a Space left keeps its tabs, and one that can't be used has none`() async {
    let store = await makeStore(open: 1, 2)
    await store.send(.selectTab(UUID(1)))
    await store.send(.activeSpaceChanged(other))
    #expect(store.state.tabs.isEmpty)
    #expect(store.state.nextClosedRequestID == nil)
    await store.send(.reopenClosedRequestButtonTapped)
    #expect(store.state.tabs.isEmpty)

    await store.send(.activeSpaceChanged(Space.defaultID))
    await store.send(.reopenClosedRequestButtonTapped)
    #expect(store.state.activeTabID == UUID(1))
    await store.send(.reopenClosedRequestButtonTapped)
    #expect(ids(store) == [1, 2].map { UUID($0) })

    await store.send(.closeButtonTapped)
    await store.send(.savedRequestSpaceBecameUnavailable(Space.defaultID))
    await store.send(.workspaceAccessChanged(.unavailable))
    #expect(store.state.nextClosedRequestID == nil)
    await store.send(.workspaceAccessChanged(.personal))
    #expect(store.state.nextClosedRequestID == nil)
  }

  @Test
  func `the question about several requests goes with the Space they are saved in`() async {
    let store = await makeStore(open: 1, 2, 3)
    await edit(store, tab: 1, url: "https://example.com/edited")
    await edit(store, tab: 2, url: "https://example.com/edited")
    await store.send(.closeOtherTabsButtonTapped(UUID(3)))
    #expect(store.state.alert != nil)
    await store.send(.savedRequestSpaceBecameUnavailable(Space.defaultID))
    #expect(store.state.tabs.isEmpty)
    #expect(store.state.alert == nil)
  }

  @Test
  func `nothing comes back while a question about unsaved edits is up`() async {
    let store = await makeStore(open: 1, 2, 3, 4)
    await store.send(.closeTabButtonTapped(UUID(1)))
    await edit(store, tab: 2, url: "https://example.com/edited")
    await edit(store, tab: 3, url: "https://example.com/edited")
    #expect(store.state.nextClosedRequestID == UUID(1))

    await store.send(.closeButtonTapped)
    #expect(store.state.nextClosedRequestID == nil)
    await store.send(.reopenClosedRequestButtonTapped)
    #expect(store.state.tabs.count == 3)
    await store.send(.unsavedChoiceMade(.cancel))
    #expect(store.state.nextClosedRequestID == UUID(1))

    await store.send(.closeOtherTabsButtonTapped(UUID(4)))
    #expect(store.state.nextClosedRequestID == nil)
    await store.send(.reopenClosedRequestButtonTapped)
    #expect(store.state.tabs.count == 3)
    await store.send(.alert(.dismiss))
    #expect(store.state.nextClosedRequestID == UUID(1))
  }

  @Test
  func `a request changed or renamed while it was closed comes back as it is now`() async throws {
    let database = try makeDatabase(requests: [1, 2])
    let store = await makeStore(open: 1, 2) { $0.defaultDatabase = database }
    await edit(store, tab: 2, url: "https://example.com/edited")
    await store.send(.closeButtonTapped)
    await store.send(.unsavedChoiceMade(.discard))
    await store.send(.closeButtonTapped)
    try await database.write { db in
      try SavedRequest.update { $0.name = "Renamed"; $0.urlString = "https://example.com/now" }.execute(db)
    }

    await store.send(.reopenClosedRequestButtonTapped)
    await store.receive(\.reopenedRequestLoaded)
    let untouched = try #require(store.state.activeTab?.editor)
    #expect(untouched.id == UUID(1))
    #expect(untouched.requestName == "Renamed")
    #expect(untouched.urlString == "https://example.com/now")
    #expect(!untouched.hasUnsavedChanges)

    await store.send(.reopenClosedRequestButtonTapped)
    await store.receive(\.reopenedRequestLoaded)
    let edited = try #require(store.state.activeTab?.editor)
    #expect(edited.id == UUID(2))
    #expect(edited.requestName == "Renamed")
    #expect(edited.urlString == "https://example.com/edited")
    #expect(edited.hasUnsavedChanges)
    await edit(store, tab: 2, url: "https://example.com/2")
    #expect(store.state.editor?.hasUnsavedChanges == true)
  }

  @Test
  func `a closed request comes back with its unchecked rows, beside what changed since`() async throws {
    let database = try makeDatabase(requests: [1])
    var saved = request(1)
    saved.unchecked = UncheckedRows(parameters: [UncheckedRows.Pair(position: 0, text: "page=1")])
    try await database.write { [saved] db in
      try RequestUncheckedStore.setRows(saved.unchecked, forRequest: saved.id, db: db)
    }
    let store = await makeStore { $0.defaultDatabase = database }
    await store.send(.open(saved, savedRequestSpaceId: Space.defaultID))
    await store.send(.keepRequest(saved.id))
    await store.send(.closeButtonTapped)
    #expect(store.state.tabs.isEmpty)
    try await database.write { db in
      try SavedRequest.update { $0.urlString = "https://example.com/1?a=1" }.execute(db)
    }

    await store.send(.reopenClosedRequestButtonTapped)
    await store.receive(\.reopenedRequestLoaded)
    let reopened = try #require(store.state.activeTab?.editor)
    #expect(reopened.urlString == "https://example.com/1?a=1")
    expectNoDifference(reopened.query.rows.map(\.key), ["page", "a"])
    expectNoDifference(reopened.request.unchecked, saved.unchecked)
    #expect(!reopened.hasUnsavedChanges)
  }

  @Test
  func `a request deleted while it was closed comes back as one that isn't saved`() async throws {
    let database = try makeDatabase(requests: [1, 2])
    let store = await makeStore(open: 1, 2) { $0.defaultDatabase = database }
    await store.send(.closeButtonTapped)
    try await database.write { db in try SavedRequest.find(UUID(2)).delete().execute(db) }

    await store.send(.reopenClosedRequestButtonTapped)
    await store.receive(\.reopenedRequestLoaded)
    await store.send(.requestDeleted(UUID(2)))
    let editor = try #require(store.state.activeTab?.editor)
    #expect(store.state.tabs.count == 2)
    #expect(editor.source == .new)
    #expect(editor.id != UUID(2))
    #expect(editor.savedRequestSpaceId == nil)
    #expect(editor.urlString == "https://example.com/2")
    #expect(editor.hasUnsavedChanges)
  }

  @Test
  func `a request brought back stays when Collections says it was deleted before it is read`() async throws {
    var state = RequestWindowFeature.State()
    state.showTab(editor(request(1)))
    state.tabs[id: UUID(1)]?.isReopening = true
    let store = TestStore(initialState: state) {
      RequestWindowFeature(tabbed: true)
    } withDependencies: {
      $0.uuid = .incrementing
    }
    store.exhaustivity = .off
    await store.send(.requestDeleted(UUID(1)))
    let kept = try #require(store.state.activeTab)
    #expect(kept.editor.source == .new)
    #expect(kept.editor.urlString == "https://example.com/1")

    await store.send(.reopenedRequestLoaded(tabID: UUID(1), was: request(1), now: nil))
    expectNoDifference(Array(store.state.tabs), [kept])
  }

  @Test
  func `the tab of a deleted request comes back with its edits as one that isn't saved`() async throws {
    let store = await makeStore(open: 1, 2)
    await edit(store, tab: 2, url: "https://example.com/edited")
    await store.send(.requestDeleted(UUID(2)))
    #expect(ids(store) == [UUID(1)])
    await store.send(.reopenClosedRequestButtonTapped)
    let editor = try #require(store.state.activeTab?.editor)
    #expect(editor.source == .new)
    #expect(editor.urlString == "https://example.com/edited")
  }

  @Test
  func `Undo brings the tabs of deleted requests back in their places, with their edits`() async {
    let store = await makeStore(open: 1, 2, 3, 4)
    await edit(store, tab: 2, url: "https://example.com/edited")
    await store.send(.selectTab(UUID(4)))
    let before = store.state.tabs
    for id in [3, 2] {
      await store.send(.requestDeleted(UUID(id)))
    }
    #expect(ids(store) == [UUID(1), UUID(4)])

    await store.send(.requestsRestored([UUID(2), UUID(3), UUID(9)]))
    expectNoDifference(store.state.tabs, before)
    #expect(store.state.activeTabID == UUID(4))
    #expect(store.state.nextClosedRequestID == nil)
    await store.send(.closeTabButtonTapped(UUID(3)))
    #expect(ids(store) == [UUID(1), UUID(2), UUID(4)])
  }

  @Test
  func `Undo leaves the copy that Reopen brought back`() async {
    let store = await makeStore(open: 1, 2)
    await store.send(.requestDeleted(UUID(2)))
    await store.send(.reopenClosedRequestButtonTapped)
    let copy = store.state.tabs
    await store.send(.requestsRestored([UUID(2)]))
    expectNoDifference(store.state.tabs, copy)
  }

  @Test
  func `a deleted request is sent with what the collection it was in shares`() async throws {
    let database = try makeDatabase(requests: [1, 2])
    let shared = [OrderedRequestHeader(name: "Authorization", value: "Bearer abc")]
    try await database.write { db in
      try CollectionHeaderStore.setHeaders(shared, forCollection: UUID(600), db: db)
    }
    let sent = LockIsolated<[RepeatableRequest]>([])
    var state = RequestWindowFeature.State()
    state.activeSpaceId = Space.defaultID
    state.saveLocationID = UUID(601)
    state.showTab(editor(request(1)))
    state.closeTabs([UUID(1)])
    state.showTab(editor(request(2)))
    state.noteCollections { _ in UUID(600) }
    let store = TestStore(initialState: state) {
      RequestWindowFeature(tabbed: true)
    } withDependencies: {
      $0.uuid = .incrementing
      $0.continuousClock = TestClock()
      $0.date.now = Date(timeIntervalSinceReferenceDate: 100)
      $0.defaultDatabase = database
      $0.requestSender.send = { request, _, _ in
        sent.withValue { $0.append(request) }
        return nil
      }
    }
    store.exhaustivity = .off

    await store.send(.requestDeleted(UUID(2)))
    await store.send(.reopenClosedRequestButtonTapped)
    #expect(store.state.editor?.saveLocationID == UUID(600))
    await store.send(.editor(.sendButtonTapped))
    await store.finish()

    try await database.write { db in try SavedRequest.delete().execute(db) }
    await store.send(.reopenClosedRequestButtonTapped)
    await store.receive(\.reopenedRequestLoaded)
    #expect(store.state.editor?.saveLocationID == UUID(600))
    await store.send(.editor(.sendButtonTapped))
    await store.finish()

    #expect(sent.value.map(\.urlString) == ["https://example.com/2", "https://example.com/1"])
    #expect(sent.value.map(\.headers) == [shared, shared])
  }

  @Test
  func `a deleted request comes back beside the one made again under its id`() async {
    let store = await makeStore(open: 11, 12)
    await store.send(.requestDeleted(UUID(12)))
    await store.send(.open(request(12)))
    await store.send(.reopenClosedRequestButtonTapped)
    #expect(store.state.tabs.count == 3)
    #expect(store.state.tabs[1].editor.source == .new)
    #expect(store.state.activeTabID == store.state.tabs[1].id)
    #expect(store.state.tabs[2].editor.source == .saved(UUID(12)))
  }

  @Test
  func `a request made again under its id opens beside the copy that came back`() async throws {
    let store = await makeStore(open: 11, 12)
    await store.send(.requestDeleted(UUID(12)))
    await store.send(.reopenClosedRequestButtonTapped)
    let copy = try #require(store.state.activeTabID)
    await store.send(.open(request(12)))
    #expect(store.state.tabs.count == 3)
    #expect(store.state.editor?.source == .saved(UUID(12)))
    #expect(store.state.tabs[id: copy]?.editor.source == .new)
  }

  @Test
  func `what was read before a save or a rename doesn't replace it`() async {
    var state = RequestWindowFeature.State()
    state.showTab(editor(request(1)))
    state.tabs[id: UUID(1)]?.isReopening = true
    state.applyRename(id: UUID(1), name: "Renamed since", spaceId: Space.defaultID)
    let store = TestStore(initialState: state) {
      RequestWindowFeature(tabbed: true)
    }
    await store.send(.reopenedRequestLoaded(tabID: UUID(1), was: request(1), now: request(1))) {
      $0.tabs[id: UUID(1)]?.isReopening = false
    }
    #expect(store.state.editor?.requestName == "Renamed since")
  }

  @Test
  func `a request that can't be read comes back as it was closed`() async throws {
    let store = await makeStore(open: 1, 2) {
      $0.defaultDatabase = try! DatabaseQueue()
    }
    await store.send(.closeButtonTapped)
    await store.send(.reopenClosedRequestButtonTapped)
    await store.receive(\.reopenedRequestLoaded)
    let tab = try #require(store.state.activeTab)
    #expect(tab.editor.source == .saved(UUID(2)))
    #expect(!tab.isReopening)
    #expect(!tab.editor.hasUnsavedChanges)
  }

  private let other: UUID = .init(77)

  private func request(_ i: Int, saved: Bool = true) -> RepeatableRequest {
    RepeatableRequest(
      id: UUID(i),
      source: saved ? .saved(UUID(i)) : .new,
      name: "Request \(i)",
      method: "GET",
      urlString: "https://example.com/\(i)",
    )
  }

  private func editor(_ request: RepeatableRequest) -> RequestEditor.State {
    RequestEditor.State(request: request, savedRequestSpaceId: Space.defaultID)
  }

  private func makeStore(
    open requests: Int...,
    saved: Bool = true,
    dependencies: (inout DependencyValues) -> Void = { _ in },
  ) async -> TestStoreOf<RequestWindowFeature> {
    let store = TestStore(initialState: RequestWindowFeature.State()) {
      RequestWindowFeature(tabbed: true)
    } withDependencies: {
      $0.uuid = .incrementing
      $0.continuousClock = TestClock()
      $0.date.now = Date(timeIntervalSinceReferenceDate: 100)
      $0.requestSender.send = { _, _, _ in nil }
      $0.defaultDatabase = try! makeDatabase(requests: requests)
      dependencies(&$0)
    }
    store.exhaustivity = .off
    await store.send(.activeSpaceChanged(Space.defaultID))
    for id in requests {
      await store.send(.open(request(id, saved: saved), savedRequestSpaceId: saved ? Space.defaultID : nil))
      await store.send(.keepRequest(UUID(id)))
    }
    return store
  }

  private func ids(_ store: TestStoreOf<RequestWindowFeature>) -> [UUID] {
    Array(store.state.tabs.ids)
  }

  private func edit(_ store: TestStoreOf<RequestWindowFeature>, tab id: Int, url: String) async {
    await store.send(.selectTab(UUID(id)))
    await store.send(.editor(.binding(.set(\.urlString, url))))
    await store.receive(\.tabs)
  }

  private func makeDatabase(requests: [Int]) throws -> any DatabaseWriter {
    let database = try LensDatabase.makeTemporary()
    try database.write { db in
      let collection = SavedRequestCollection(
        id: UUID(600),
        spaceId: Space.defaultID,
        name: "API",
        sortOrder: 0,
        createdAtTimeInterval: 0,
      )
      try SavedRequestCollection.insert { collection }.execute(db)
      for id in requests {
        let stored = SavedRequest(
          id: UUID(id),
          collectionId: collection.id,
          name: "Request \(id)",
          method: "GET",
          urlString: "https://example.com/\(id)",
          headersData: Data("[]".utf8),
          sortOrder: id,
          createdAtTimeInterval: 0,
        )
        try SavedRequest.insert { stored }.execute(db)
      }
    }
    return database
  }
}
