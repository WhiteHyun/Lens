import ComposableArchitecture
import CustomDump
import Foundation
import Testing
@testable import ProxyEngine
@testable import ToastUI
@testable import TrafficFeature

@MainActor
struct TrafficUndoTests {
  @Test
  func `Clear empties the capture at once and says what went, and Undo brings it back`() {
    let page = Page()
    let rows = page.record(312)

    page.undo.clear()

    #expect(page.capture.isEmpty)
    #expect(page.toast?.message == "Cleared 312 requests")
    #expect(page.toast?.actionTitle == "Undo")
    #expect(page.toast?.kind == .success)
    #expect(page.undoManager.undoMenuItemTitle == "Undo Clear Traffic")

    page.undoManager.undo()

    #expect(page.capture.transactions.map(\.id) == rows)
    #expect(page.toast == nil)
    #expect(!page.undoManager.canUndo)
    #expect(!page.undo.keepsRequests)
  }

  @Test
  func `the toast's Undo is ⌘Z, so Redo follows it too`() throws {
    let page = Page()
    let old = page.record(3)
    page.undo.clear()
    let new = page.record(2)

    try page.toasts.performAction(of: #require(page.toast?.id))

    #expect(page.capture.transactions.map(\.id) == old + new)
    #expect(page.toast == nil)
    #expect(!page.undoManager.canUndo)

    #expect(page.undoManager.redoMenuItemTitle == "Redo Clear Traffic")
    page.undoManager.redo()
    #expect(page.capture.transactions.map(\.id) == new)
    #expect(page.toast?.message == "Cleared 3 requests")
    #expect(page.toast?.actionTitle == "Undo")

    page.undoManager.undo()
    #expect(page.capture.transactions.map(\.id) == old + new)
  }

  @Test
  func `a page's Clear takes and brings back what is that page's`() {
    let page = Page()
    let orders = page.record(2, host: "api.example.com")
    let image = page.record(1, host: "cdn.example.com")

    page.undo.clear(TrafficPage(host: "api.example.com"))
    #expect(page.capture.transactions.map(\.id) == image)
    #expect(page.toast?.message == "Cleared 2 requests")

    page.undoManager.undo()
    #expect(page.capture.transactions.map(\.id) == orders + image)
    #expect(page.capture.transactions.map(\.sequenceNumber) == [1, 2, 3])
  }

  @Test
  func `connections Lens did not read are counted apart, as in the title bar`() {
    let page = Page()
    page.record(1)
    page.record(2, method: "CONNECT")
    page.undo.clear()
    #expect(page.toast?.message == "Cleared 1 request and 2 connections")

    page.record(1, method: "CONNECT")
    page.undo.clear()
    #expect(page.toast?.message == "Cleared 1 connection")
  }

  @Test
  func `another Clear leaves only its own requests to undo`() {
    let page = Page()
    page.record(3)
    page.undo.clear()
    let new = page.record(1)
    page.undo.clear()

    #expect(page.toasts.queue.toasts.map(\.message) == ["Cleared 1 request"])
    page.undoManager.undo()
    #expect(page.capture.transactions.map(\.id) == new)
    #expect(!page.undoManager.canUndo)
  }

  @Test
  func `Clear with nothing left lets go of what was cleared, in the core too`() {
    let page = Page()
    weak var secret: HttpTransaction?
    do {
      page.record(1)
      secret = page.capture.transactions.first
    }
    page.undo.clear()
    #expect(secret != nil)
    #expect(page.undo.keepsRequests)

    page.undo.clear()

    #expect(secret == nil)
    #expect(!page.undo.keepsRequests)
    #expect(!page.undoManager.canUndo)
    #expect(page.toasts.queue.toasts.map(\.message) == ["Cleared for good"])
    #expect(page.toast?.actionTitle == nil)

    page.toasts.queue.toasts.map(\.id).forEach(page.toasts.dismiss)
    page.undo.clear()
    #expect(page.toast == nil)
  }

  @Test
  func `a Clear after an Undo leaves nothing to redo`() {
    let page = Page()
    page.record(2)
    page.undo.clear()
    page.undoManager.undo()
    #expect(page.undoManager.canRedo)

    page.undo.clear()
    #expect(!page.undoManager.canRedo)
    #expect(page.undoManager.canUndo)
  }

  @Test
  func `after ten minutes there is no way back, and the toast closes if it is still there`() async throws {
    let page = Page(lifetime: .milliseconds(20))
    page.record(2)
    page.undo.clear()
    #expect(page.toast?.actionTitle == "Undo")
    page.toasts.setHovering(true)

    try await page.wait { !page.undo.keepsRequests }

    #expect(!page.undoManager.canUndo)
    #expect(page.toast == nil)
    #expect(page.capture.isEmpty)
  }

  @Test
  func `what is too big to keep has a toast without Undo`() {
    let page = Page(core: { capture in
      var core = TrafficUndo.Core(capture)
      core.clear = { ids, id in
        capture.clear(ids, removal: id)
        capture.forgetRemoved()
        return TrafficRemovalResult(requests: 2, restorable: [])
      }
      return core
    })
    page.record(2)
    page.undo.clear()

    #expect(page.toast?.message == "Cleared 2 requests")
    #expect(page.toast?.actionTitle == nil)
    #expect(!page.undoManager.canUndo)
    #expect(!page.undo.keepsRequests)
  }

  @Test
  func `what the core let go of meanwhile says so and leaves no Redo`() {
    let page = Page()
    page.record(2)
    page.undo.clear()
    page.capture.forgetRemoved()

    page.undoManager.undo()

    #expect(page.toasts.queue.toasts.map(\.message) == ["These requests are gone for good"])
    #expect(page.toast?.kind == .failure)
    #expect(!page.undoManager.canUndo && !page.undoManager.canRedo)
    #expect(page.capture.isEmpty)
  }

  @Test
  func `another core has nothing to bring back`() {
    let page = Page()
    page.record(2)
    page.undo.clear()
    page.undoManager.undo()
    page.undo.delete(Set(page.capture.transactions.prefix(1).map(\.id)))
    page.undo.forget()

    #expect(!page.undo.keepsRequests)
    #expect(!page.undoManager.canUndo && !page.undoManager.canRedo)
    #expect(page.toast == nil)
  }

  @Test
  func `deletes are undone one by one, the last one first`() {
    let page = Page()
    let rows = page.record(5)
    page.undo.delete([rows[1]])
    #expect(page.toast?.message == "Deleted 1 request")
    #expect(page.undoManager.undoMenuItemTitle == "Undo Delete Request")
    page.undo.delete([rows[4], rows[0], rows[3]])
    #expect(page.toasts.queue.toasts.map(\.message) == ["Deleted 3 requests"])
    #expect(page.undoManager.undoMenuItemTitle == "Undo Delete Requests")
    #expect(page.capture.transactions.map(\.id) == [rows[2]])

    page.undoManager.undo()
    #expect(page.capture.transactions.map(\.id) == [rows[0], rows[2], rows[3], rows[4]])
    page.undoManager.undo()
    #expect(page.capture.transactions.map(\.id) == rows)

    page.undoManager.redo()
    #expect(page.capture.transactions.map(\.id) == [rows[0], rows[2], rows[3], rows[4]])
    page.undoManager.redo()
    #expect(page.capture.transactions.map(\.id) == [rows[2]])
    page.undoManager.undo()
    page.undoManager.undo()
    #expect(page.capture.transactions.map(\.id) == rows)
  }

  @Test
  func `requests deleted before a Clear are gone, those deleted after it come back before it`() {
    let page = Page()
    let old = page.record(3)
    page.undo.delete([old[0]])
    page.undo.clear()
    let new = page.record(2)
    page.undo.delete([new[1]])

    page.undoManager.undo()
    #expect(page.capture.transactions.map(\.id) == new)
    page.undoManager.undo()
    #expect(page.capture.transactions.map(\.id) == [old[1], old[2]] + new)
    #expect(!page.undoManager.canUndo)
  }

  @Test
  func `a request that isn't captured anymore is not deleted twice`() {
    let page = Page()
    let rows = page.record(2)
    page.undo.delete([rows[0]])
    page.toasts.queue.toasts.map(\.id).forEach(page.toasts.dismiss)

    page.undo.delete([rows[0]])
    #expect(page.toast == nil)
    #expect(page.capture.transactions.map(\.id) == [rows[1]])
    page.undoManager.undo()
    #expect(page.capture.transactions.map(\.id) == rows)
  }

  @Test
  func `an Undo before the core has answered comes after the Clear, and no toast follows`() async throws {
    let core = SlowCore()
    let page = Page(core: { core.client(of: $0) })
    let rows = page.record(2)
    page.undo.clear()
    #expect(page.toast == nil)

    page.undoManager.undo()
    core.answerAll()
    try await page.wait { page.capture.transactions.map(\.id) == rows }
    try await page.wait { core.waiting.isEmpty }
    #expect(core.calls == ["clear", "restore"])
    #expect(page.toast == nil)
    #expect(page.undoManager.canRedo)
  }

  @Test
  func `without a core nothing is said and nothing can be undone`() {
    let page = Page(core: { _ in
      TrafficUndo.Core(clear: { _, _ in nil }, delete: { _, _ in nil }, restore: { _ in false })
    })
    let rows = page.record(2)
    page.undo.clear()
    page.undo.delete([rows[0]])
    #expect(page.toast == nil)
    #expect(!page.undoManager.canUndo)
    #expect(!page.undo.keepsRequests)
  }

  @Test
  func `Redo clears the requests the app hadn't heard of, too`() {
    let core = TrafficStore()
    let page = Page(core: { _ in TrafficUndo.Core(core) })
    let known = Page.record(3, in: core)
    page.follow(core)
    let tooNew = Page.record(2, in: core)

    page.undo.clear()
    #expect(page.toast?.message == "Cleared 5 requests")
    let since = Page.record(1, in: core)
    page.follow(core)
    page.undoManager.undo()
    page.follow(core)
    #expect(page.capture.transactions.map(\.id) == known + tooNew + since)

    page.undoManager.redo()
    #expect(core.transactions.map(\.id) == since)
  }

  @Test
  func `an Undo before the list has seen the Clear brings the markers back as well`() {
    let page = Page()
    page.record(2)
    let rows = page.capture.transactions
    page.tools.update(rows, capture: rows)
    page.tools.addMarker(startingAt: rows[1])

    page.undo.clear()
    page.undoManager.undo()
    page.tools.update([], capture: [])
    #expect(page.tools.markers.isEmpty)
    page.tools.update(rows, capture: rows)
    #expect(page.tools.markers.map(\.after) == [1])
  }

  @Test
  func `⌘Z is the Traffic page's while it is open, and the toast's Undo works from any`() throws {
    let page = Page()
    let rows = page.record(3)
    page.undo.delete([rows[0]])
    page.undo.delete([rows[1]])

    page.leave()
    #expect(!page.undoManager.canUndo)
    #expect(page.undo.keepsRequests)

    let undoManager = UndoManager()
    page.undo.pageShown(UUID(), undoManager: undoManager, tools: page.tools)
    undoManager.undo()
    #expect(page.capture.transactions.map(\.id) == [rows[1], rows[2]])
    #expect(undoManager.canUndo && undoManager.canRedo)
    page.leave()
    #expect(undoManager.canUndo)

    undoManager.undo()
    #expect(page.capture.transactions.map(\.id) == rows)
    page.undo.pageShown(UUID(), undoManager: nil, tools: page.tools)
    page.undo.delete([rows[2]])
    try page.toasts.performAction(of: #require(page.toast?.id))
    #expect(page.capture.transactions.map(\.id) == rows)
    #expect(!page.undo.keepsRequests)
  }

  @Test
  func `under Manage Spaces ⌘Z leaves the capture alone`() {
    let page = Page()
    let rows = page.record(2)
    page.undo.clear()
    page.undo.isPageCovered = true
    #expect(!page.undoManager.canUndo)

    page.undo.isPageCovered = false
    #expect(page.undoManager.undoMenuItemTitle == "Undo Clear Traffic")
    page.undoManager.undo()
    #expect(page.capture.transactions.map(\.id) == rows)
  }

  @Test
  func `the toast's Undo takes back only what it says when something else was done since`() throws {
    let page = Page()
    let rows = page.record(2)
    page.undo.clear()
    var hasUndoneOther = false
    let other = Other()
    page.undoManager.registerUndo(withTarget: other) { _ in hasUndoneOther = true }
    page.undoManager.setActionName("Typing")

    try page.toasts.performAction(of: #require(page.toast?.id))

    #expect(page.capture.transactions.map(\.id) == rows)
    #expect(!hasUndoneOther)
    #expect(page.undoManager.undoMenuItemTitle == "Undo Typing")
  }

  @Test
  func `Clear closes the open request, and Undo has the list open it again`() {
    let page = Page()
    let rows = page.record(3)
    page.store.send(.selectionChanged(rows[1]))

    page.undo.clear()
    #expect(page.store.selectedTransactionId == nil)
    #expect(!page.store.isDockOpen)
    #expect(page.tools.returningSelection == nil)

    page.undoManager.undo()
    #expect(page.tools.returningSelection == RemovedTrafficSelection(
      spaceID: page.store.activeSpaceId,
      row: rows[1],
      isOpen: true,
      rows: nil,
    ))
  }

  @Test
  func `Redo of a Clear leaves a request open that came since`() {
    let page = Page()
    let old = page.record(2)
    page.undo.clear()
    let new = page.record(1)
    page.store.send(.selectionChanged(new[0]))
    page.undoManager.undo()
    #expect(page.capture.transactions.map(\.id) == old + new)

    page.undoManager.redo()
    #expect(page.capture.transactions.map(\.id) == new)
    #expect(page.store.selectedTransactionId == new[0])
    #expect(page.store.isDockOpen)

    page.undoManager.undo()
    page.store.send(.selectionChanged(old[0]))
    page.undoManager.redo()
    #expect(page.store.selectedTransactionId == nil)
  }

  @Test
  func `Delete leaves another request open, and Undo selects nothing then`() {
    let page = Page()
    let rows = page.record(3)
    page.store.send(.selectionChanged(rows[1]))

    page.undo.delete([rows[0]])
    #expect(page.store.selectedTransactionId == rows[1])
    page.undoManager.undo()
    #expect(page.tools.returningSelection == nil)

    page.undo.delete([rows[1], rows[2]])
    #expect(page.store.selectedTransactionId == nil)
    page.undoManager.undo()
    #expect(page.tools.returningSelection?.row == rows[1])
  }

  @Test
  func `several selected rows come back selected, unless one of them stayed`() {
    let page = Page()
    let rows = page.record(4)
    var selection = TrafficListSelectionModel()
    selection.selectAll(rows, start: nil)
    page.tools.listSelection = selection

    page.undo.delete(Set(rows.dropFirst()))
    page.undoManager.undo()
    #expect(page.tools.returningSelection == nil)

    page.undo.delete(Set(rows))
    page.undoManager.undo()
    #expect(page.tools.returningSelection?.rows == selection)
    #expect(page.tools.returningSelection?.row == nil)
  }

  @Test
  func `without the open request among them they come back with the dock closed`() {
    let page = Page()
    let rows = page.record(4)
    var selection = TrafficListSelectionModel()
    selection.selectAll(Array(rows.prefix(3)), start: nil)
    page.tools.listSelection = selection
    page.store.send(.selectionChanged(rows[3]))

    page.undo.delete(selection.ids)
    page.undoManager.undo()
    expectNoDifference(page.tools.returningSelection, RemovedTrafficSelection(
      spaceID: page.store.activeSpaceId,
      row: nil,
      isOpen: false,
      rows: selection,
    ))
  }

  @Test(arguments: [0, 2])
  func `two that were compared come back compared`(opened: Int) {
    let page = Page()
    let rows = page.record(3)
    let pair = RequestPair(older: rows[0], newer: rows[1])
    var selection = TrafficListSelectionModel()
    selection.selectAll(Array(rows.prefix(2)), start: nil)
    page.tools.listSelection = selection
    page.store.send(.selectionChanged(rows[opened]))
    page.store.send(.compareButtonTapped(pair, from: rows[opened]))

    page.undo.delete(pair.ids)
    page.undoManager.undo()
    expectNoDifference(page.tools.returningSelection, RemovedTrafficSelection(
      spaceID: page.store.activeSpaceId,
      row: opened == 2 ? pair.newer : rows[opened],
      isOpen: true,
      rows: selection,
      comparison: pair,
    ))
  }

  @Test
  func `while a saved session is open its request stays selected`() {
    let page = Page(showsCapture: false)
    page.record(2)
    let row = UUID()
    page.store.send(.selectionChanged(row))

    page.undo.clear()
    #expect(page.store.selectedTransactionId == row)
    page.undoManager.undo()
    #expect(page.tools.returningSelection == nil)
    #expect(page.store.selectedTransactionId == row)
  }

  @Test
  func `in another Space the requests come back without their selection`() {
    let page = Page()
    let rows = page.record(2)
    page.store.send(.selectionChanged(rows[0]))
    page.undo.clear()
    page.store.send(.activeSpaceChanged(UUID()))

    page.undoManager.undo()
    #expect(page.capture.transactions.map(\.id) == rows)
    #expect(page.tools.returningSelection == nil)
  }
}

private final class Other {
}

@MainActor
private final class Page {
  let capture: TrafficStore = .init()
  let store: StoreOf<TrafficFeature>
  let toasts: ToastCenter = .init()
  let tools: TrafficTools = .init()
  let undo: TrafficUndo
  let undoManager: UndoManager = .init()

  private let id: UUID = .init()

  init(
    core: @MainActor (TrafficStore) -> TrafficUndo.Core = TrafficUndo.Core.init,
    lifetime: Duration = TrafficStore.removedLifetime,
    showsCapture: Bool = true,
  ) {
    store = Store(initialState: TrafficFeature.State()) { TrafficFeature() }
    undo = TrafficUndo(
      capture: capture,
      store: store,
      core: core(capture),
      toasts: toasts,
      lifetime: lifetime,
      showsCapture: { showsCapture },
    )
    undo.pageShown(id, undoManager: undoManager, tools: tools)
  }

  var toast: Toast? {
    toasts.queue.toasts.last
  }

  func leave() {
    undo.pageLeft(id)
  }

  @discardableResult
  func record(_ count: Int, host: String = "api.example.com", method: String = "GET") -> [UUID] {
    Self.record(count, host: host, method: method, in: capture)
  }

  static func record(
    _ count: Int,
    host: String = "api.example.com",
    method: String = "GET",
    in capture: TrafficStore,
  ) -> [UUID] {
    (0 ..< count).map { _ in
      let transaction = HttpTransaction(
        sequenceNumber: capture.nextSequenceNumber,
        startTime: Date(),
        method: method,
        url: URL(string: "https://\(host)/orders")!,
        host: host,
        requestHeaders: [],
        requestBody: nil,
        requestSize: 0,
        isHTTPS: true,
      )
      capture.capture(transaction)
      return transaction.id
    }
  }

  func follow(_ core: TrafficStore) {
    capture.apply(TrafficMirrorBatch(
      version: core.updateVersion,
      isFullSnapshot: true,
      rows: core.transactions.map(TrafficRow.init),
      removedIDs: [],
      isPaused: false,
    ))
  }

  func wait(until isDone: () -> Bool) async throws {
    for _ in 0 ..< 1000 where !isDone() {
      try await Task.sleep(for: .milliseconds(10))
    }
    try #require(isDone())
  }
}

extension TrafficUndo.Core {
  init(_ capture: TrafficStore) {
    self.init(
      clear: { capture.clear($0, removal: $1) },
      delete: { capture.delete($0, removal: $1) },
      restore: { capture.restore($0) },
    )
  }
}

@MainActor
private final class SlowCore {
  private(set) var calls: [String] = []
  private(set) var waiting: [CheckedContinuation<Void, Never>] = []
  private var isHeld = true

  func answerAll() {
    isHeld = false
    let waiting = waiting
    self.waiting = []
    for item in waiting {
      item.resume()
    }
  }

  func client(of capture: TrafficStore) -> TrafficUndo.Core {
    TrafficUndo.Core(
      clear: { ids, id in
        await self.turn("clear")
        return capture.clear(ids, removal: id)
      },
      delete: { ids, id in
        await self.turn("delete")
        return capture.delete(ids, removal: id)
      },
      restore: { id in
        await self.turn("restore")
        return capture.restore(id)
      },
    )
  }

  private func turn(_ call: String) async {
    calls.append(call)
    guard isHeld else { return }
    await withCheckedContinuation { waiting.append($0) }
  }
}
