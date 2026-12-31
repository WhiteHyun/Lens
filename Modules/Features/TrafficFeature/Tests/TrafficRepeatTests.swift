import AppShellClient
import ComposableArchitecture
import Foundation
import LensFoundation
import ProxyControlClient
import ProxyEngine
import RequestSenderClient
import Testing
import TrafficFeature

@MainActor
struct TrafficRepeatTests {
  private let new: UUID = .init(0)
  private let old: UUID = .init(100)
  private let other: UUID = .init(101)

  private let request: RepeatableRequest = .init(
    id: UUID(9),
    source: .new,
    name: "",
    method: "GET",
    urlString: "https://example.com",
  )

  private final class Server {
    let sent: LockIsolated<[(appliesRules: Bool, id: UUID)]> = .init([])
    private let (answers, answering) = AsyncStream.makeStream(of: String?.self)

    func answer(_ error: String? = nil) {
      answering.yield(error)
    }

    func client() -> RequestSenderClient {
      RequestSenderClient { [sent, answers] _, appliesRules, id in
        sent.withValue { $0.append((appliesRules, id)) }
        var iterator = answers.makeAsyncIterator()
        return await iterator.next() ?? "The test ended"
      } response: { _ in
        nil
      } cancel: { _ in
      }
    }
  }

  private let server: Server = .init()
  private let clock: TestClock<Duration> = .init()

  private func makeStore(
    proxy: ProxyStatus = .running,
    _ change: (inout TrafficFeature.State) -> Void = { _ in },
    withDependencies prepare: (inout DependencyValues) -> Void = { _ in },
  ) -> TestStoreOf<TrafficFeature> {
    @Shared(.proxyStatus) var proxyStatus
    $proxyStatus.withLock { $0 = proxy }
    var state = TrafficFeature.State()
    state.selectedTransactionId = old
    state.detailPresentation = .dock
    change(&state)
    return TestStore(initialState: state) { TrafficFeature() } withDependencies: {
      $0.continuousClock = clock
      $0.requestSender = server.client()
      $0.uuid = .incrementing
      prepare(&$0)
    }
  }

  private func noting(_ hidden: LockIsolated<[UUID]>) -> (inout DependencyValues) -> Void {
    { $0.appShell.repeatIsHidden = { id in hidden.withValue { $0.append(id) } } }
  }

  private func noting(_ reasons: LockIsolated<[String]>) -> (inout DependencyValues) -> Void {
    { $0.appShell.repeatFailed = { reason in reasons.withValue { $0.append(reason) } } }
  }

  private func tapRepeat(_ store: TestStoreOf<TrafficFeature>, takesSelection: Bool = true) async {
    await store.send(.repeatButtonTapped(request, from: .menu(openedRow: old))) {
      $0.isRepeating = true
      $0.awaitedRepeat = AwaitedRepeat(id: new, takesSelection: takesSelection)
    }
  }

  private func finish(
    _ store: TestStoreOf<TrafficFeature>,
    changes: ((inout TrafficFeature.State) -> Void)? = nil,
  ) async {
    server.answer()
    await store.receive(\.repeatFinished, assert: changes)
  }

  @Test
  func `the request Repeat sends opens as soon as the list shows it, before its answer`() async {
    let store = makeStore()

    await tapRepeat(store)
    await store.send(.repeatListed(new)) {
      $0.awaitedRepeat = nil
      $0.isRepeating = false
      $0.selectedTransactionId = new
    }
    #expect(server.sent.value.map(\.appliesRules) == [true])
    #expect(server.sent.value.map(\.id) == [new])

    await finish(store)
  }

  @Test
  func `from a row's menu with nothing open it opens the dock`() async {
    let store = makeStore {
      $0.selectedTransactionId = nil
      $0.detailPresentation = .none
    }

    await store.send(.repeatButtonTapped(request, from: .menu(openedRow: nil))) {
      $0.isRepeating = true
      $0.awaitedRepeat = AwaitedRepeat(id: new, takesSelection: true)
    }
    await store.send(.repeatListed(new)) {
      $0.awaitedRepeat = nil
      $0.isRepeating = false
      $0.selectedTransactionId = new
      $0.detailPresentation = .dock
    }
    await finish(store)
  }

  @Test
  func `one that fails after it was captured opens all the same`() async {
    let store = makeStore()

    await tapRepeat(store)
    server.answer("The network connection was lost.")
    await store.receive(\.repeatFinished) {
      $0.isRepeating = false
      $0.repeatError = "The network connection was lost."
    }
    await store.send(.repeatListed(new)) {
      $0.awaitedRepeat = nil
      $0.selectedTransactionId = new
    }
  }

  @Test
  func `of two repeats in a row the last one opens`() async {
    let store = makeStore()

    await tapRepeat(store)
    await store.send(.repeatButtonTapped(request, from: .menu(openedRow: old))) {
      $0.awaitedRepeat = AwaitedRepeat(id: UUID(1), takesSelection: true)
    }
    await store.send(.repeatListed(new))
    await store.send(.repeatListed(UUID(1))) {
      $0.awaitedRepeat = nil
      $0.isRepeating = false
      $0.selectedTransactionId = UUID(1)
    }
    await finish(store)
    await finish(store)
  }

  @Test
  func `a row opened meanwhile stays open`() async {
    let store = makeStore()

    await tapRepeat(store)
    await store.send(.selectionChanged(other)) {
      $0.selectedTransactionId = other
      $0.awaitedRepeat?.takesSelection = false
    }
    await store.send(.repeatListed(new)) {
      $0.awaitedRepeat = nil
      $0.isRepeating = false
    }
    await finish(store)
  }

  @Test
  func `a detail closed meanwhile stays closed`() async {
    let store = makeStore()

    await tapRepeat(store)
    await store.send(.detailDismissed) {
      $0.detailPresentation = .none
      $0.awaitedRepeat?.takesSelection = false
    }
    await store.send(.repeatListed(new)) {
      $0.awaitedRepeat = nil
      $0.isRepeating = false
    }
    await finish(store)
  }

  @Test
  func `sent again with the Detail closed, the request opens it`() async {
    let store = makeStore { $0.detailPresentation = .none }

    await tapRepeat(store)
    await store.send(.repeatListed(new)) {
      $0.awaitedRepeat = nil
      $0.detailPresentation = .dock
      $0.isRepeating = false
      $0.selectedTransactionId = new
    }
    await finish(store)
  }

  @Test
  func `a row pressed and not let go meanwhile stays selected`() async {
    let store = makeStore { $0.detailPresentation = .none }

    await tapRepeat(store)
    await store.send(.selectedWithoutOpening(other)) {
      $0.selectedTransactionId = other
      $0.awaitedRepeat?.takesSelection = false
    }
    await store.send(.repeatListed(new)) {
      $0.awaitedRepeat = nil
      $0.isRepeating = false
    }
    await finish(store)
  }

  @Test
  func `Return on the row meanwhile keeps what it did`() async {
    let store = makeStore()

    await tapRepeat(store)
    await store.send(.openKeyPressed) {
      $0.detailPresentation = .none
      $0.awaitedRepeat?.takesSelection = false
    }
    await store.send(.repeatListed(new)) {
      $0.awaitedRepeat = nil
      $0.isRepeating = false
    }
    await finish(store)
  }

  @Test
  func `rows added to the selection meanwhile stay selected`() async {
    let store = makeStore()

    await tapRepeat(store)
    await store.send(.severalRowsSelected) { $0.awaitedRepeat?.takesSelection = false }
    await store.send(.repeatListed(new)) {
      $0.awaitedRepeat = nil
      $0.isRepeating = false
    }
    await finish(store)
  }

  @Test
  func `a request gone to meanwhile is the one that opens`() async {
    let store = makeStore()

    await tapRepeat(store)
    await store.send(.showRequested(other)) {
      $0.pendingSelection = other
      $0.clearsFilterForPendingSelection = true
      $0.awaitedRepeat?.takesSelection = false
    }
    await store.send(.repeatListed(new)) {
      $0.awaitedRepeat = nil
      $0.isRepeating = false
    }
    await store.send(.pendingSelectionResolved(isListed: true)) {
      $0.pendingSelection = nil
      $0.clearsFilterForPendingSelection = false
      $0.selectedTransactionId = other
    }
    await finish(store)
  }

  @Test
  func `a row opened while the bodies were still loading stays open`() async {
    let store = makeStore { $0.selectedTransactionId = other }

    await tapRepeat(store, takesSelection: false)
    await store.send(.repeatListed(new)) {
      $0.awaitedRepeat = nil
      $0.isRepeating = false
    }
    await finish(store)
  }

  @Test
  func `one the page hides for good is said at once, and nothing opens`() async {
    let hidden = LockIsolated<[UUID]>([])
    let store = makeStore(withDependencies: noting(hidden))

    await tapRepeat(store)
    await store.send(.repeatHidden(new, isFinal: true)) {
      $0.awaitedRepeat = nil
      $0.isRepeating = false
    }
    await finish(store)
    #expect(hidden.value == [new])
  }

  @Test
  func `one its answer brings into the list opens then, without a toast`() async {
    let store = makeStore()

    await tapRepeat(store)
    await store.send(.repeatHidden(new, isFinal: false)) {
      $0.awaitedRepeat?.stage = .hidden
      $0.isRepeating = false
    }
    await clock.advance(by: .milliseconds(499))
    await store.send(.repeatListed(new)) {
      $0.awaitedRepeat = nil
      $0.selectedTransactionId = new
    }
    await clock.advance(by: .seconds(5))
    await finish(store)
  }

  @Test
  func `one that waits for its answer is said after half a second, once, and its answer still opens it`() async {
    let hidden = LockIsolated<[UUID]>([])
    let store = makeStore(withDependencies: noting(hidden))

    await tapRepeat(store)
    await store.send(.repeatHidden(new, isFinal: false)) {
      $0.awaitedRepeat?.stage = .hidden
      $0.isRepeating = false
    }
    await clock.advance(by: .milliseconds(300))
    await store.send(.repeatHidden(new, isFinal: false))
    await clock.advance(by: .milliseconds(200))
    await store.receive(\.hiddenRepeatTimerFired) { $0.awaitedRepeat?.stage = .announced }
    await store.send(.repeatHidden(new, isFinal: false))

    await store.send(.repeatListed(new)) {
      $0.awaitedRepeat = nil
      $0.selectedTransactionId = new
    }
    await finish(store)
    #expect(hidden.value == [new])
  }

  @Test
  func `an answer that leaves it hidden ends the wait`() async {
    let hidden = LockIsolated<[UUID]>([])
    let store = makeStore(withDependencies: noting(hidden))

    await tapRepeat(store)
    await store.send(.repeatHidden(new, isFinal: false)) {
      $0.awaitedRepeat?.stage = .hidden
      $0.isRepeating = false
    }
    await store.send(.repeatHidden(new, isFinal: true)) { $0.awaitedRepeat = nil }
    await clock.advance(by: .seconds(5))
    await store.send(.repeatListed(new))
    await finish(store)
    #expect(hidden.value == [new])
  }

  @Test
  func `one said already isn't said again when its answer leaves it hidden`() async {
    let hidden = LockIsolated<[UUID]>([])
    let store = makeStore(withDependencies: noting(hidden))

    await tapRepeat(store)
    await store.send(.repeatHidden(new, isFinal: false)) {
      $0.awaitedRepeat?.stage = .hidden
      $0.isRepeating = false
    }
    await clock.advance(by: .milliseconds(500))
    await store.receive(\.hiddenRepeatTimerFired) { $0.awaitedRepeat?.stage = .announced }
    await store.send(.repeatHidden(new, isFinal: true)) { $0.awaitedRepeat = nil }
    await finish(store)
    #expect(hidden.value == [new])
  }

  @Test
  func `Show clears the filter when that hides the request`() async {
    var orders = TrafficFilter()
    orders.searchText = "orders"
    orders.searchTarget = .bodies
    let store = makeStore { $0.filter = orders }

    await store.send(.showRepeatTapped(new)) {
      $0.pendingSelection = new
      $0.clearsFilterForPendingSelection = true
    }
    await store.send(.pendingSelectionResolved(isListed: false)) {
      $0.clearsFilterForPendingSelection = false
      $0.filter = TrafficFilter(searchTarget: .bodies)
    }
    await store.send(.pendingSelectionResolved(isListed: true)) {
      $0.pendingSelection = nil
      $0.selectedTransactionId = new
    }
  }

  @Test
  func `Show keeps a filter that lists the request`() async {
    var orders = TrafficFilter()
    orders.searchText = "orders"
    let store = makeStore { $0.filter = orders }

    await store.send(.showRepeatTapped(new)) {
      $0.pendingSelection = new
      $0.clearsFilterForPendingSelection = true
    }
    await store.send(.pendingSelectionResolved(isListed: true)) {
      $0.pendingSelection = nil
      $0.clearsFilterForPendingSelection = false
      $0.selectedTransactionId = new
    }
  }

  @Test
  func `Show on a request that is gone ends without a filter to clear`() async {
    let store = makeStore()

    await store.send(.showRepeatTapped(new)) {
      $0.pendingSelection = new
      $0.clearsFilterForPendingSelection = true
    }
    await store.send(.pendingSelectionResolved(isListed: false)) {
      $0.pendingSelection = nil
      $0.clearsFilterForPendingSelection = false
    }
  }

  @Test
  func `a row asked for after Show is shown in its place`() async {
    var orders = TrafficFilter()
    orders.searchText = "orders"
    let store = makeStore { $0.filter = orders }

    await store.send(.showRepeatTapped(new)) {
      $0.pendingSelection = new
      $0.clearsFilterForPendingSelection = true
    }
    await store.send(.showRequested(other)) { $0.pendingSelection = other }
    await store.send(.pendingSelectionResolved(isListed: false)) {
      $0.filter = TrafficFilter()
      $0.clearsFilterForPendingSelection = false
    }
  }

  @Test
  func `one that fails from a menu shows why in Traffic's alert`() async {
    let store = makeStore()

    await tapRepeat(store)
    server.answer("Start Lens’s proxy before sending requests.")
    await store.receive(\.repeatFinished) {
      $0.isRepeating = false
      $0.repeatError = "Start Lens’s proxy before sending requests."
    }
    await store.send(.repeatErrorDismissed) { $0.repeatError = nil }
  }

  @Test
  func `one that fails from the menu bar is said in a toast, on any page`() async {
    let reasons = LockIsolated<[String]>([])
    let store = makeStore(withDependencies: noting(reasons))

    await store.send(.repeatButtonTapped(request, from: .command(openedRow: old))) {
      $0.isRepeating = true
      $0.awaitedRepeat = AwaitedRepeat(id: new, takesSelection: true)
    }
    server.answer("Start Lens’s proxy before sending requests.")
    await store.receive(\.repeatFinished) { $0.isRepeating = false }
    #expect(reasons.value == ["Start Lens’s proxy before sending requests."])
  }

  @Test
  func `a stopped proxy starts first, and then the request goes out`() async {
    let sentAtStart = LockIsolated<[Int]>([])
    let store = makeStore(proxy: .stopped, withDependencies: {
      $0.proxyControl.start = { [sent = server.sent] in
        sentAtStart.withValue { $0.append(sent.value.count) }
        return nil
      }
    })

    await tapRepeat(store)
    await finish(store, changes: { $0.isRepeating = false })
    #expect(sentAtStart.value == [0])
    #expect(server.sent.value.map(\.id) == [new])
  }

  @Test
  func `a running proxy isn't started again`() async {
    let store = makeStore(proxy: .running)

    await tapRepeat(store)
    await finish(store, changes: { $0.isRepeating = false })
    #expect(server.sent.value.map(\.id) == [new])
  }

  @Test
  func `a proxy that doesn't start sends nothing, and Traffic's alert says why`() async {
    let store = makeStore(proxy: .stopped, withDependencies: {
      $0.proxyControl.start = { "Port 9090 is in use." }
    })

    await tapRepeat(store)
    await store.receive(\.repeatFinished) {
      $0.isRepeating = false
      $0.repeatError = "Port 9090 is in use."
    }
    #expect(server.sent.value.isEmpty)
  }

  @Test
  func `from the menu bar a toast says why the proxy didn't start`() async {
    let reasons = LockIsolated<[String]>([])
    let store = makeStore(proxy: .stopped, withDependencies: {
      noting(reasons)(&$0)
      $0.proxyControl.start = { "Port 9090 is in use." }
    })

    await store.send(.repeatButtonTapped(request, from: .command(openedRow: old))) {
      $0.isRepeating = true
      $0.awaitedRepeat = AwaitedRepeat(id: new, takesSelection: true)
    }
    await store.receive(\.repeatFinished) { $0.isRepeating = false }
    #expect(reasons.value == ["Port 9090 is in use."])
    #expect(server.sent.value.isEmpty)
  }

  @Test
  func `while the proxy starts nothing is sent`() async {
    let store = makeStore(proxy: .starting)

    await store.send(.repeatButtonTapped(request, from: .menu(openedRow: old)))
    #expect(server.sent.value.isEmpty)
  }

  @Test
  func `a second Repeat while the first one waits for the proxy sends nothing`() async {
    let (opening, gate) = AsyncStream.makeStream(of: Void.self)
    let starts = LockIsolated(0)
    let store = makeStore(proxy: .stopped, withDependencies: {
      $0.proxyControl.start = {
        starts.withValue { $0 += 1 }
        for await _ in opening {
          break
        }
        return nil
      }
    })

    await tapRepeat(store)
    await store.send(.repeatButtonTapped(request, from: .menu(openedRow: old)))
    gate.yield()
    await finish(store, changes: { $0.isRepeating = false })
    #expect(starts.value == 1)
    #expect(server.sent.value.map(\.id) == [new])
  }

  @Test
  func `a saved session stays on its row, and a toast says that the request was sent`() async {
    let hidden = LockIsolated<[UUID]>([])
    let store = makeStore(withDependencies: noting(hidden))

    await tapRepeatInSession(store)
    await store.send(.repeatHidden(new, isFinal: true)) {
      $0.awaitedRepeat = nil
      $0.isRepeating = false
    }
    await finish(store)
    #expect(hidden.value == [new])
  }

  @Test
  func `one sent from a session opens nothing in the list that shows it`() async {
    let store = makeStore()

    await tapRepeatInSession(store)
    await store.send(.repeatListed(new)) {
      $0.awaitedRepeat = nil
      $0.isRepeating = false
    }
    await finish(store)
  }

  @Test
  func `one that fails from a session is said in a toast`() async {
    let reasons = LockIsolated<[String]>([])
    let store = makeStore(withDependencies: noting(reasons))

    await tapRepeatInSession(store)
    server.answer("The network connection was lost.")
    await store.receive(\.repeatFinished) { $0.isRepeating = false }
    #expect(reasons.value == ["The network connection was lost."])
  }

  private func tapRepeatInSession(_ store: TestStoreOf<TrafficFeature>) async {
    await store.send(.repeatButtonTapped(request, from: .session)) {
      $0.isRepeating = true
      $0.awaitedRepeat = AwaitedRepeat(id: new, takesSelection: false)
    }
  }
}
