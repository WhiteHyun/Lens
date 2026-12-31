import ComposableArchitecture
import Foundation
import LensFoundation
import RequestSenderClient
import Testing
@testable import RequestWindowFeature

@MainActor
struct RequestTabsTests {
  private func request(_ i: Int, saved: Bool = true) -> RepeatableRequest {
    RepeatableRequest(
      id: UUID(i),
      source: saved ? .saved(UUID(i)) : .new,
      name: "Request \(i)",
      method: "GET",
      urlString: "https://example.com/\(i)",
    )
  }

  @Test
  func `history tracks the selected send and pinned baseline`() {
    var history = RequestHistory()
    var editor = RequestEditor.State(request: request(42))
    for id in 1 ... 2 {
      history.record(.init(transactionID: UUID(id)), editor: editor, environment: "Dev")
    }
    history.apply(.pin(UUID(1)))
    editor.urlString = "https://example.com/other"
    #expect(history.changed(since: editor))
    history.record(.init(transactionID: UUID(3)), editor: editor, environment: "QA")
    #expect(history.baseline?.id == UUID(1))
    #expect(history.selected?.environment == "QA")
    history.apply(.inspect(UUID(2)))
    #expect(history.selected?.environment == "Dev")
    #expect(!history.comparing)
    history.apply(.pin(nil))
    #expect(history.baseline?.id == UUID(2))
    #expect(history.selected?.id == UUID(3))
    #expect(!history.changed(since: editor))
  }

  @Test
  func `the pinned baseline survives history eviction and an authorization retry`() {
    var history = RequestHistory()
    let editor = RequestEditor.State(request: request(1))
    for number in 1 ... 55 {
      history.record(.init(transactionID: UUID(number)), editor: editor, environment: "Dev")
      if number == 2 {
        history.apply(.pin(UUID(1)))
      }
    }
    #expect(history.entries.count == 50)
    #expect(history.entries.prefix(2).map(\.number) == [1, 7])
    let refresh = RefreshReport(
      requestID: UUID(100),
      requestName: "Login",
      firstTransactionID: UUID(55),
      refreshTransactionID: UUID(56),
      outcome: .resent,
    )
    history.record(.init(transactionID: UUID(57), refresh: refresh), editor: editor, environment: "QA")
    #expect(history.baseline?.id == UUID(1))
    #expect(history.selected?.number == 55)
    #expect(history.selected?.environment == "Dev")
    #expect(history.selected?.id == UUID(57))
    history.apply(.pin(nil))
    #expect(history.baseline?.number == 54)
  }

  @Test
  func `preview and keep`() async {
    let store = TestStore(initialState: RequestWindowFeature.State()) { RequestWindowFeature(tabbed: true) }
    store.exhaustivity = .off
    for i in 1 ... 10 {
      await store.send(.open(request(i)))
    }
    #expect(store.state.tabs.count == 1)
    await store.send(.keepRequest(UUID(10)))
    await store.send(.open(request(11)))
    #expect(store.state.tabs.count == 2)
    await store.send(.showList)
    #expect(store.state.editor == nil)
    await store.send(.selectTab(UUID(10)))
    #expect(store.state.editor?.id == UUID(10))
    await store.send(.requestMoved(UUID(11)))
    #expect(store.state.tabs.count == 1)
  }

  @Test
  func `a move changes the order and nothing else, and a send under way comes back`() async {
    let (answers, answer) = AsyncStream.makeStream(of: Void.self)
    let store = TestStore(initialState: RequestWindowFeature.State()) {
      RequestWindowFeature(tabbed: true)
    } withDependencies: {
      $0.continuousClock = TestClock()
      $0.date.now = Date(timeIntervalSince1970: 0)
      $0.uuid = .incrementing
      $0.requestSender.send = { _, _, _ in
        for await _ in answers {
          break
        }
        return "No answer"
      }
    }
    store.exhaustivity = .off
    for id in 1 ... 3 {
      await store.send(.open(request(id, saved: false)))
    }
    await store.send(.open(request(4)))
    await store.send(.selectTab(UUID(1)))
    await store.send(.editor(.sendButtonTapped))
    await store.receive(\.tabs)
    #expect(store.state.tabs[id: UUID(1)]?.editor.isSending == true)
    await store.send(.selectTab(UUID(2)))

    store.exhaustivity = .on
    await store.send(.tabMoved(UUID(1), to: 3)) { state in
      let tabs = state.tabs
      state.tabs = IdentifiedArray(uniqueElements: [2, 3, 4, 1].compactMap { tabs[id: UUID($0)] })
    }
    await store.send(.tabMoved(UUID(4), to: 0)) { state in
      let tabs = state.tabs
      state.tabs = IdentifiedArray(uniqueElements: [4, 2, 3, 1].compactMap { tabs[id: UUID($0)] })
    }
    #expect(store.state.tabs[id: UUID(4)]?.isPreview == true)
    #expect(store.state.activeTabID == UUID(2))
    await store.send(.tabMoved(UUID(2), to: 1))
    await store.send(.tabMoved(UUID(2), to: 4))
    await store.send(.tabMoved(UUID(9), to: 0))

    store.exhaustivity = .off
    answer.yield()
    await store.receive(\.tabs)
    #expect(store.state.tabs[id: UUID(1)]?.editor.isSending == false)
    #expect(store.state.tabs[id: UUID(1)]?.editor.lastSend?.failure == "No answer")
  }

  @Test
  func `editing during a close and save keeps the newer draft open`() async {
    let store = TestStore(initialState: RequestWindowFeature.State()) { RequestWindowFeature(tabbed: true) }
    store.exhaustivity = .off
    await store.send(.activeSpaceChanged(UUID(88)))
    await store.send(.open(request(1, saved: false)))
    await store.send(.closeButtonTapped)
    await store.send(.unsavedChoiceMade(.save))
    await store.receive(\.delegate.saveToCollection)
    await store.send(.editor(.binding(.set(\.requestName, "Later edit"))))
    await store.receive(\.tabs)
    await store.send(.requestSaved(sourceID: UUID(1), savedID: UUID(99), name: "Request 1", spaceId: UUID(88)))
    await store.send(.saveRequestFinished(didSave: true))
    #expect(store.state.pendingChange == nil)
    #expect(store.state.editor?.requestName == "Later edit")
    #expect(store.state.editor?.hasUnsavedChanges == true)
  }

  @Test
  func `first save while editing another tab`() async {
    let store = TestStore(initialState: RequestWindowFeature.State()) { RequestWindowFeature(tabbed: true) }
    store.exhaustivity = .off
    await store.send(.activeSpaceChanged(UUID(88)))
    await store.send(.open(request(1, saved: false)))
    await store.send(.pickDestination(UUID(42)))
    await store.send(.editor(.saveToCollectionButtonTapped))
    await store.receive(\.delegate.saveToCollection)
    await store.send(.editor(.binding(.set(\.requestName, "Edited after save"))))
    await store.send(.open(request(2)))
    await store.send(.requestSaved(sourceID: UUID(1), savedID: UUID(99), name: "Request 1", spaceId: UUID(88)))
    await store.send(.saveRequestFinished(didSave: true))
    #expect(store.state.editor?.id == UUID(2))
    await store.send(.selectTab(UUID(1)))
    #expect(store.state.editor?.id == UUID(99))
    #expect(store.state.editor?.saveLocationID == UUID(42))
    #expect(store.state.editor?.hasUnsavedChanges == true)
    #expect(store.state.editor?.requestName == "Edited after save")
  }

  @Test
  func `inspected send temporarily overrides pin`() {
    var history = RequestHistory()
    let editor = RequestEditor.State(request: request(12))
    for number in 1 ... 5 {
      history.record(.init(transactionID: UUID(number)), editor: editor, environment: nil)
      if number == 1 {
        history.apply(.togglePin)
        history.apply(.compare(true))
        #expect(!history.comparing)
      }
    }
    history.apply(.inspect(UUID(2)))
    history.apply(.compare(true))
    #expect(history.baseline?.number == 2)
    #expect(history.selected?.number == 5)
    history.apply(.compare(false))
    #expect(history.selected?.number == 2)
    history.apply(.compare(true))
    history.record(.init(transactionID: UUID(6)), editor: editor, environment: nil)
    #expect(history.comparing)
    #expect(history.baseline?.number == 1)
    history.apply(.togglePin)
    #expect(history.pinnedID == nil)
    #expect(history.baseline?.number == 1)
    history.record(.init(transactionID: UUID(7)), editor: editor, environment: nil)
    #expect(history.baseline?.number == 6)
  }

  @Test
  func `pin follows retry and ignored fields stay in their tab`() {
    var history = RequestHistory()
    let editor = RequestEditor.State(request: request(1))
    history.record(.init(transactionID: UUID(1)), editor: editor, environment: nil)
    history.apply(.inspect(UUID(1)))
    history.apply(.togglePin)
    history.apply(.ignore("Response.body.timestamp"))
    history.apply(.ignore("Response.body.requestId"))
    let refresh = RefreshReport(
      requestID: UUID(99),
      requestName: "Login",
      firstTransactionID: UUID(1),
      refreshTransactionID: UUID(2),
      outcome: .resent,
    )
    history.record(.init(transactionID: UUID(3), refresh: refresh), editor: editor, environment: nil)
    #expect(history.pinnedID == UUID(3))
    #expect(history.selectedID == UUID(3))
    history.record(.init(transactionID: UUID(4)), editor: editor, environment: nil)
    #expect(history.baseline?.id == UUID(3))
    history.apply(.restore("Response.body.timestamp"))
    #expect(history.ignoredPaths == ["Response.body.requestId"])
    #expect(RequestHistory().ignoredPaths.isEmpty)
    history.apply(.restoreAll)
    #expect(history.ignoredPaths.isEmpty)
  }

  @Test
  func `a variable half typed goes with its tab, not with another one`() async {
    let store = await makeTabs(1, 2, 3)
    await typeVariable("token", in: store)
    await store.send(.selectTab(UUID(1)))
    await store.send(.closeTabButtonTapped(UUID(1)))
    #expect(store.state.variables.draft?.name == "token")
    await store.send(.closeTabButtonTapped(UUID(3)))
    #expect(store.state.variables.draft == nil)
  }

  @Test
  func `with the popover open over another tab, the variable is that one's`() async {
    let store = await makeTabs(1, 2)
    await typeVariable("token", in: store)
    await store.send(.selectTab(UUID(1)))
    await store.send(.variables(.binding(.set(\.isPresented, true))))
    await store.send(.closeTabButtonTapped(UUID(2)))
    #expect(store.state.variables.draft?.name == "token")
    await store.send(.closeTabButtonTapped(UUID(1)))
    #expect(store.state.variables.draft == nil)
  }

  @Test
  func `a variable half typed stays when the preview it is over makes way for another request`() async {
    let store = await makeTabs()
    await store.send(.open(request(1)))
    await typeVariable("token", in: store)
    await store.send(.open(request(2)))
    #expect(store.state.tabs.map(\.id) == [UUID(2)])
    #expect(store.state.variables.draft?.name == "token")
    await store.send(.closeButtonTapped)
    #expect(store.state.variables.draft == nil)
  }

  @Test
  func `in the Request window it goes when the request closes, not when another one comes`() async {
    let store = TestStore(initialState: RequestWindowFeature.State()) { RequestWindowFeature() } withDependencies: {
      $0.uuid = .incrementing
    }
    store.exhaustivity = .off
    await store.send(.open(request(1)))
    await typeVariable("token", in: store)
    await store.send(.open(request(2)))
    #expect(store.state.editor?.id == UUID(2))
    #expect(store.state.variables.draft?.name == "token")
    await store.send(.closeButtonTapped)
    #expect(store.state.variables.draft == nil)
  }

  private func makeTabs(_ requests: Int...) async -> TestStoreOf<RequestWindowFeature> {
    let store = TestStore(initialState: RequestWindowFeature.State()) { RequestWindowFeature(tabbed: true) } withDependencies: {
      $0.uuid = .incrementing
    }
    store.exhaustivity = .off
    for id in requests {
      await store.send(.open(request(id)))
      await store.send(.keepRequest(UUID(id)))
    }
    return store
  }

  private func typeVariable(_ name: String, in store: TestStoreOf<RequestWindowFeature>) async {
    await store.send(.variables(.binding(.set(\.isPresented, true))))
    await store.send(.variables(.addButtonTapped))
    var draft = store.state.variables.draft
    draft.name = name
    await store.send(.variables(.binding(.set(\.draft, draft))))
    await store.send(.variables(.binding(.set(\.isPresented, false))))
  }

  @Test
  func `capture opens as independent draft without inherited headers`() async {
    let store = TestStore(initialState: RequestWindowFeature.State()) { RequestWindowFeature(tabbed: true) } withDependencies: {
      $0.uuid = .incrementing
    }
    store.exhaustivity = .off
    await store.send(.open(request(1)))
    await store.send(.editor(.binding(.set(\.urlString, "https://example.com/edit"))))
    await store.receive(\.tabs)
    var capture = request(2)
    capture.source = .transaction
    capture.body = Data("original".utf8)
    await store.send(.duplicate(capture, destination: UUID(42)))
    #expect(store.state.tabs.count == 2)
    #expect(store.state.tabs.first?.editor.urlString == "https://example.com/edit")
    #expect(store.state.editor?.id != capture.id)
    #expect(store.state.editor?.source == .new)
    #expect(store.state.editor?.request.body == capture.body)
    #expect(store.state.editor?.saveLocationID == UUID(42))
    #expect(store.state.editor?.followsSaveLocation == false)
  }
}
