import AppKit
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
@Suite(.timeLimit(.minutes(1)))
struct CancelledSendTests {
  private let start: Date = .init(timeIntervalSinceReferenceDate: 100)

  @Test
  func `half a second into a send Cancel is offered, and it ends the send`() async {
    let clock = TestClock()
    let now = LockIsolated(start)
    let server = SilentServer()
    let store = makeStore {
      $0.continuousClock = clock
      $0.date = DateGenerator { now.value }
      $0.requestSender = server.client
    }

    await store.send(.sendButtonTapped) { sent(UUID(0), &$0) }
    await clock.advance(by: .milliseconds(499))
    #expect(!store.state.offersCancel)
    await clock.advance(by: .milliseconds(1))
    await store.receive(\.cancelDelayElapsed) { $0.offersCancel = true }

    now.withValue { $0 = start.addingTimeInterval(3.5) }
    await store.send(.cancelSendButtonTapped(hasResponse: false)) {
      $0.isSending = false
      $0.offersCancel = false
      $0.lastSend?.cancellation = RequestEditor.LastSend.Cancellation(after: 3.5, hasResponse: false)
    }
    #expect(store.state.isResponseOpen)
    #expect(store.state.lastSend?.isLine == true)
    #expect(store.state.lastSend?.cancellation?.afterLabel == "3.5 s")
    await store.finish()
    #expect(server.stopped.value == [UUID(0)])
  }

  @Test
  func `⌘. cancels before the button offers it, and once is enough`() async {
    let server = SilentServer()
    let clock = TestClock()
    let store = makeStore {
      $0.continuousClock = clock
      $0.requestSender = server.client
    }

    await store.send(.sendButtonTapped) { sent(UUID(0), &$0) }
    await store.send(.cancelSendButtonTapped(hasResponse: false)) { cancelled(&$0) }
    await store.send(.cancelSendButtonTapped(hasResponse: false))
    await clock.advance(by: .seconds(1))
    await store.finish()
    #expect(server.stopped.value == [UUID(0)])
  }

  @Test
  func `a cancelled request can be sent again at once`() async {
    let server = SilentServer()
    let store = makeStore { $0.requestSender = server.client }

    await store.send(.sendButtonTapped) { sent(UUID(0), &$0) }
    await store.send(.sendButtonTapped)
    await store.send(.cancelSendButtonTapped(hasResponse: false)) { cancelled(&$0) }
    await store.send(.sendButtonTapped) { sent(UUID(1), &$0) }
    await store.send(.cancelSendButtonTapped(hasResponse: false)) { cancelled(&$0) }
    await store.finish()
    #expect(server.asked.value == [UUID(0), UUID(1)])
    #expect(server.stopped.value == [UUID(0), UUID(1)])
  }

  @Test
  func `what had arrived of a response stays in view`() async {
    let store = makeStore { $0.requestSender = SilentServer().client }

    await store.send(.sendButtonTapped) { sent(UUID(0), &$0) }
    await store.send(.cancelSendButtonTapped(hasResponse: true)) { cancelled(&$0, hasResponse: true) }
    #expect(store.state.lastSend?.isLine == false)
    await store.finish()
  }

  @Test
  func `how long it was on its way`() {
    let labels = [0, 0.32, 1, 3.2, 75].map { after in
      RequestEditor.LastSend.Cancellation(after: after, hasResponse: false).afterLabel
    }
    #expect(labels == ["0 ms", "320 ms", "1.0 s", "3.2 s", "75.0 s"])
  }

  @Test
  func `an answer that comes after Cancel changes nothing, and nothing is saved from it`() async {
    let answer = Signal()
    let read = LockIsolated<[UUID]>([])
    let marked = LockIsolated<[UUID]>([])
    let store = makeStore(request(captures: [
      VariableCapture(id: UUID(91), variable: "token", kind: .jsonPath, expression: "$.token")
    ])) {
      $0.requestSender.send = { _, _, _ in
        await answer.comes()
        return nil
      }
      $0.requestSender.response = { id in
        read.withValue { $0.append(id) }
        return CapturedResponse(statusCode: 200, headers: [], body: Data(#"{"token":"late"}"#.utf8))
      }
      $0.requestSender.cancel = { id in marked.withValue { $0.append(id) } }
    }

    await store.send(.sendButtonTapped) { sent(UUID(0), &$0) }
    await store.send(.cancelSendButtonTapped(hasResponse: false)) { cancelled(&$0) }
    await store.send(.sendButtonTapped) { sent(UUID(1), &$0) }
    answer.give()
    await store.receive(\.sendFinished) { $0.isSending = false }
    await store.receive(\.capturesFinished) {
      $0.lastSend?.captureResults = [CaptureResult(variable: "token", found: true)]
    }
    await store.finish()
    #expect(read.value == [UUID(1)])
    #expect(marked.value == [UUID(0)])
  }

  @Test
  func `a send that is over isn't cancelled`() async {
    let store = makeStore { $0.requestSender.send = { _, _, _ in "Connection refused" } }

    await store.send(.sendButtonTapped) { sent(UUID(0), &$0) }
    await store.receive(\.sendFinished) {
      $0.isSending = false
      $0.lastSend?.failure = "Connection refused"
    }
    await store.send(.cancelSendButtonTapped(hasResponse: false))
    await store.finish()
  }

  @Test
  func `cancelling a send leaves what the one before it is saving alone`() async throws {
    let database = try LensDatabase.makeTemporary()
    let read = Signal()
    let sends = LockIsolated(0)
    let store = makeStore(request(captures: [
      VariableCapture(id: UUID(91), variable: "token", kind: .jsonPath, expression: "$.token")
    ])) {
      $0.defaultDatabase = database
      $0.requestSender.send = { _, _, _ in
        if sends.withValue({ $0 += 1; return $0 }) > 1 {
          try? await Task.never()
        }
        return nil
      }
      $0.requestSender.response = { _ in
        await read.comes()
        return CapturedResponse(statusCode: 200, headers: [], body: Data(#"{"token":"first"}"#.utf8))
      }
      $0.requestSender.cancel = { _ in }
    }

    await store.send(.sendButtonTapped) { sent(UUID(0), &$0) }
    await store.receive(\.sendFinished) { $0.isSending = false }
    await store.send(.sendButtonTapped) { sent(UUID(1), &$0) }
    await store.send(.cancelSendButtonTapped(hasResponse: false)) { cancelled(&$0) }
    read.give()
    await store.receive(\.capturesFinished)
    await store.finish()
    let token = try await database.read { db in
      try RequestVariableStore.variables(inSpace: Space.defaultID, environment: nil, db: db).first { $0.name == "token" }
    }
    #expect(token?.value == "first")
  }

  @Test
  func `a send cancelled while its token is refreshed goes no further, and the next one refreshes anew`() async throws {
    let (database, collection) = try await refreshingCollection()
    let server = SilentServer()
    let marked = LockIsolated<[UUID]>([])
    let store = makeStore(in: collection) {
      let silent = server.client
      $0.defaultDatabase = database
      $0.requestSender = silent
      $0.requestSender.send = { request, appliesRules, id in
        request.urlString.hasSuffix("/refresh") ? await silent.send(request, appliesRules, id) : nil
      }
      $0.requestSender.response = { _ in CapturedResponse(statusCode: 401, headers: [], body: nil) }
      $0.requestSender.cancel = { id in marked.withValue { $0.append(id) } }
    }

    await store.send(.sendButtonTapped) { sent(UUID(0), &$0) }
    while server.asked.value.isEmpty {
      await Task.yield()
    }
    await store.send(.cancelSendButtonTapped(hasResponse: true)) { cancelled(&$0, hasResponse: true) }

    await store.send(.sendButtonTapped) { sent(UUID(2), &$0) }
    while server.asked.value.count < 2 {
      await Task.yield()
    }
    await store.send(.cancelSendButtonTapped(hasResponse: true)) { cancelled(&$0, hasResponse: true) }
    await store.finish()
    #expect(server.asked.value == [UUID(1), UUID(3)])
    #expect(server.stopped.value == [UUID(1), UUID(3)])
    #expect(marked.value.isEmpty)
  }

  private func refreshingCollection() async throws -> (database: any DatabaseWriter, collection: UUID) {
    let database = try LensDatabase.makeTemporary()
    let collection = UUID(700)
    let refresh = UUID()
    try await database.write { db in
      try CollectionStore.createCollection(id: collection, name: "API", parentID: nil, inSpace: Space.defaultID, db: db)
      try SavedRequest.insert {
        SavedRequest(
          id: refresh,
          collectionId: collection,
          name: "Refresh",
          method: "POST",
          urlString: "https://example.com/refresh",
          headersData: Data("[]".utf8),
          sortOrder: 0,
          createdAtTimeInterval: 0,
        )
      }
      .execute(db)
      try CollectionRefreshStore.setRequest(refresh, forCollection: collection, db: db)
    }
    return (database, collection)
  }

  @Test
  func `a request that waits for the proxy isn't sent once Cancel was pressed`() async {
    let started = Signal()
    let server = SilentServer()
    let store = makeStore {
      $0.proxyControl.start = {
        await started.comes()
        return nil
      }
      $0.requestSender = server.client
    }

    await store.send(.startProxyAndSendButtonTapped) { $0.isStartingProxy = true }
    await store.send(.cancelSendButtonTapped(hasResponse: false)) { $0.isStartingProxy = false }
    started.give()
    await store.receive(\.proxyStartFinished)
    #expect(server.asked.value.isEmpty)
  }

  @Test
  func `a save under way finishes when the send is cancelled`() async throws {
    let database = try LensDatabase.makeTemporary()
    let stored = SavedRequest(
      id: UUID(601),
      collectionId: UUID(600),
      name: "Orders",
      method: "GET",
      urlString: "https://example.com/orders",
      headersData: Data("[]".utf8),
      sortOrder: 0,
      createdAtTimeInterval: 0,
    )
    try await database.write { db in
      try SavedRequestCollection.insert {
        SavedRequestCollection(
          id: UUID(600),
          spaceId: Space.defaultID,
          name: "API",
          sortOrder: 0,
          createdAtTimeInterval: 0,
        )
      }.execute(db)
      try SavedRequest.insert { stored }.execute(db)
    }
    let written = Signal()
    let store = makeStore(request(savedAs: stored.id)) {
      $0.defaultDatabase = database
      $0.requestSender = SilentServer().client
      $0.spaceAccess = .personal
      $0.spaceAccess.access = { _ in .owner }
      $0.spaceAccess.workspaceMutationCommitted = { _ in
        await written.comes()
        return .synchronized(.owner)
      }
    }
    await store.send(.binding(.set(\.requestName, "All Orders"))) { $0.requestName = "All Orders" }

    await store.send(.sendButtonTapped) { sent(UUID(0), &$0) }
    await store.send(.saveChangesButtonTapped) { $0.isSaving = true }
    await store.send(.cancelSendButtonTapped(hasResponse: false)) { cancelled(&$0) }
    #expect(store.state.isSaving)
    written.give()
    store.exhaustivity = .off
    await store.receive(\.changesSaved)
    await store.finish()
    #expect(!store.state.isSaving)
    let name = try await database.read { db in try SavedRequest.find(stored.id).fetchOne(db)?.name }
    #expect(name == "All Orders")
  }

  @Test
  func `the first save of a request on its way doesn't stop it`() async {
    let answer = Signal()
    let server = SilentServer()
    let sends = LockIsolated(0)
    let store = makeWindow {
      let silent = server.client
      $0.requestSender = silent
      $0.requestSender.send = { request, appliesRules, id in
        if sends.withValue({ $0 += 1; return $0 }) > 1 {
          return await silent.send(request, appliesRules, id)
        }
        await answer.comes()
        return nil
      }
    }

    await store.send(.open(request()))
    await store.send(.editor(.sendButtonTapped))
    await store.send(.requestSaved(sourceID: UUID(1), savedID: UUID(99), name: "Orders", spaceId: Space.defaultID))
    #expect(store.state.editor?.id == UUID(99))
    #expect(store.state.editor?.isSending == true)
    answer.give()
    await store.receive(\.editor.sendFinished)
    #expect(store.state.editor?.isSending == false)
    #expect(store.state.editor?.lastSend == RequestEditor.LastSend(transactionID: UUID(0)))

    await store.send(.editor(.sendButtonTapped))
    await store.send(.requestSaved(sourceID: UUID(99), savedID: UUID(98), name: "Orders", spaceId: Space.defaultID))
    await store.send(.editor(.cancelSendButtonTapped(hasResponse: false)))
    await store.finish()
    #expect(server.stopped.value == [UUID(1)])
  }

  @Test(arguments: [1, 2])
  func `a request that takes the window's place stops the one on its way`(id: Int) async {
    let server = SilentServer()
    let store = makeWindow { $0.requestSender = server.client }

    await store.send(.open(request()))
    await store.send(.editor(.sendButtonTapped))
    await store.send(.open(request(id)))
    #expect(store.state.editor?.isSending == false)
    await store.finish()
    #expect(server.stopped.value == [UUID(0)])
  }

  @Test
  func `closing the window stops its request`() async {
    let server = SilentServer()
    let store = makeWindow { $0.requestSender = server.client }

    await store.send(.open(request()))
    await store.send(.editor(.sendButtonTapped))
    await store.send(.closeButtonTapped)
    #expect(store.state.editor == nil)
    await store.finish()
    #expect(server.stopped.value == [UUID(0)])
  }

  @Test
  func `a cancelled send stays in the history, and a comparison skips it`() {
    var history = RequestHistory()
    let editor = RequestEditor.State(request: request())
    history.record(.init(transactionID: UUID(1)), editor: editor, environment: nil)
    var second = RequestEditor.LastSend(transactionID: UUID(2))
    history.record(second, editor: editor, environment: nil)
    second.cancellation = RequestEditor.LastSend.Cancellation(after: 3, hasResponse: false)
    history.record(second, editor: editor, environment: nil)
    #expect(history.entries.map(\.id) == [1, 2].map { UUID($0) })
    #expect(history.selected?.result.cancellation != nil)

    history.apply(.togglePin)
    #expect(history.pinnedID == nil)
    history.record(.init(transactionID: UUID(3)), editor: editor, environment: nil)
    #expect(history.baseline?.id == UUID(1))
    #expect(history.baselines.map(\.id) == [UUID(1)])
    history.apply(.pin(UUID(2)))
    #expect(history.pinnedID == nil)
    history.apply(.inspect(UUID(2)))
    #expect(history.baseline == nil)
    history.apply(.compare(true))
    #expect(!history.comparing)
  }

  @Test
  func `a comparison waits while the last send has no answer`() {
    var history = RequestHistory()
    let editor = RequestEditor.State(request: request())
    for number in 1 ... 2 {
      history.record(.init(transactionID: UUID(number)), editor: editor, environment: nil)
    }
    history.apply(.compare(true))
    #expect(history.isComparing)

    history.record(.init(transactionID: UUID(3), failure: "No route"), editor: editor, environment: nil)
    #expect(!history.canCompare)
    #expect(!history.isComparing)
    #expect(history.selectedEntryID == UUID(3))

    history.record(.init(transactionID: UUID(4)), editor: editor, environment: nil)
    #expect(history.isComparing)
    #expect(history.baseline?.id == UUID(2))
  }

  @Test
  func `a click meant for Cancel doesn't send the request again`() throws {
    var click = LateClick()
    func isTaken(from time: TimeInterval, at now: TimeInterval? = nil) throws -> Bool {
      try click.takes(release(at: time), at: now ?? time)
    }
    #expect(try !isTaken(from: 10))

    click.answerCame(at: 100)
    #expect(try isTaken(from: 100.2))
    #expect(try !isTaken(from: 100.4))

    click.answerCame(at: 200)
    #expect(try isTaken(from: 199, at: 200.1))

    click.answerCame(at: 300)
    #expect(try !isTaken(from: 300.6))
    #expect(try !isTaken(from: 299.8, at: 304))
  }

  private func sent(_ id: UUID, _ state: inout RequestEditor.State) {
    state.isSending = true
    state.sentAt = start
    state.lastSend = RequestEditor.LastSend(transactionID: id)
    state.isResponseOpen = true
  }

  private func cancelled(_ state: inout RequestEditor.State, hasResponse: Bool = false) {
    state.isSending = false
    state.lastSend?.cancellation = RequestEditor.LastSend.Cancellation(after: 0, hasResponse: hasResponse)
  }

  private func request(
    _ id: Int = 1,
    savedAs saved: UUID? = nil,
    captures: [VariableCapture] = [],
  ) -> RepeatableRequest {
    RepeatableRequest(
      id: saved ?? UUID(id),
      source: saved.map { .saved($0) } ?? .new,
      name: "Orders",
      method: "GET",
      urlString: "https://example.com/orders",
      captures: captures,
    )
  }

  private func makeStore(
    _ request: RepeatableRequest? = nil,
    in collection: UUID? = nil,
    dependencies: @escaping (inout DependencyValues) -> Void,
  ) -> TestStoreOf<RequestEditor> {
    let request = request ?? self.request()
    var state = withDependencies { $0.uuid = .incrementing } operation: {
      RequestEditor.State(
        request: request,
        savedRequestSpaceId: request.source == .new ? nil : Space.defaultID,
      )
    }
    state.variablesSpaceId = Space.defaultID
    state.saveLocationID = collection
    return TestStore(initialState: state) {
      RequestEditor()
    } withDependencies: {
      $0.continuousClock = TestClock()
      $0.date.now = start
      $0.defaultDatabase = try! LensDatabase.makeTemporary()
      $0.uuid = .incrementing
      dependencies(&$0)
    }
  }

  private func makeWindow(
    dependencies: @escaping (inout DependencyValues) -> Void
  ) -> TestStoreOf<RequestWindowFeature> {
    let store = TestStore(initialState: RequestWindowFeature.State()) {
      RequestWindowFeature()
    } withDependencies: {
      $0.continuousClock = TestClock()
      $0.date.now = start
      $0.defaultDatabase = try! LensDatabase.makeTemporary()
      $0.uuid = .incrementing
      dependencies(&$0)
    }
    store.exhaustivity = .off
    return store
  }

  private func release(at time: TimeInterval) throws -> NSEvent {
    try #require(NSEvent.mouseEvent(
      with: .leftMouseUp,
      location: .zero,
      modifierFlags: [],
      timestamp: time,
      windowNumber: 0,
      context: nil,
      eventNumber: 0,
      clickCount: 1,
      pressure: 0,
    ))
  }
}

struct SilentServer {
  let asked: LockIsolated<[UUID]> = .init([])
  let stopped: LockIsolated<[UUID]> = .init([])

  var client: RequestSenderClient {
    var client = RequestSenderClient()
    client.send = { [asked, stopped] _, _, id in
      asked.withValue { $0.append(id) }
      try? await Task.never()
      stopped.withValue { $0.append(id) }
      return "Cancelled"
    }
    client.cancel = { _ in }
    return client
  }
}

struct Signal: Sendable {
  private let gate: AsyncStream<Void>.Continuation
  private let opened: Task<Void, Never>

  init() {
    let (stream, gate) = AsyncStream.makeStream(of: Void.self)
    self.gate = gate
    opened = Task { for await _ in stream {
    } }
  }

  func comes() async {
    await opened.value
  }

  func give() {
    gate.finish()
  }
}
