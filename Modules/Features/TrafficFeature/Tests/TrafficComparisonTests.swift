import ComposableArchitecture
import CustomDump
import Foundation
import Testing
@testable import ProxyEngine
@testable import TrafficFeature

@MainActor
struct TrafficComparisonTests {
  private let opened: UUID = .init(1)
  private let second: UUID = .init(2)
  private let pair: RequestPair = .init(older: UUID(1), newer: UUID(2))
  private let clock: TestClock<Duration> = .init()

  private func makeStore(
    _ change: (inout TrafficFeature.State) -> Void = { _ in }
  ) -> TestStoreOf<TrafficFeature> {
    var state = TrafficFeature.State()
    state.selectedTransactionId = opened
    state.detailPresentation = .dock
    change(&state)
    return TestStore(initialState: state) { TrafficFeature() } withDependencies: {
      $0.continuousClock = clock
    }
  }

  @Test
  func `two requests are compared once they have been selected for a moment`() async {
    let store = makeStore()
    await store.send(.pairSelected(pair)) {
      $0.selectedPair = pair
    }
    await clock.advance(by: .milliseconds(149))
    #expect(store.state.comparison == nil)
    await clock.advance(by: .milliseconds(1))
    await store.receive(\.comparisonTimerFired) {
      $0.comparison = pair
    }
  }

  @Test
  func `more rows before that, and nothing was compared`() async {
    let store = makeStore()
    await store.send(.pairSelected(pair)) {
      $0.selectedPair = pair
    }
    await clock.advance(by: .milliseconds(100))
    await store.send(.pairSelected(nil)) {
      $0.selectedPair = nil
    }
    await clock.run()
  }

  @Test
  func `another second row starts the wait again`() async {
    let store = makeStore()
    let other = RequestPair(older: opened, newer: UUID(3))
    await store.send(.pairSelected(pair)) {
      $0.selectedPair = pair
    }
    await clock.advance(by: .milliseconds(100))
    await store.send(.pairSelected(other)) {
      $0.selectedPair = other
    }
    await clock.advance(by: .milliseconds(149))
    #expect(store.state.comparison == nil)
    await clock.advance(by: .milliseconds(1))
    await store.receive(\.comparisonTimerFired) {
      $0.comparison = other
    }
  }

  @Test(arguments: [1, 2])
  func `one of them alone gives its detail back, also the one the dock had`(row: Int) async {
    let store = makeStore {
      $0.selectedPair = pair
      $0.comparison = pair
    }
    await store.send(.selectionChanged(UUID(row))) {
      $0.selectedTransactionId = UUID(row)
      $0.selectedPair = nil
      $0.comparison = nil
    }
  }

  @Test
  func `three rows leave the dock on the request it had`() async {
    let store = makeStore {
      $0.selectedPair = pair
      $0.comparison = pair
    }
    await store.send(.severalRowsSelected)
    await store.send(.pairSelected(nil)) {
      $0.selectedPair = nil
      $0.comparison = nil
    }
    #expect(store.state.selectedTransactionId == opened)
    #expect(store.state.isDockOpen)
  }

  @Test
  func `without the row that is opened underneath the two are still compared, over one of them`() async {
    let store = makeStore {
      $0.selectedTransactionId = UUID(3)
      $0.selectedPair = pair
      $0.comparison = pair
    }
    await store.send(.listChanged(selected: selection(over: second, comparing: pair), hidden: nil)) {
      $0.selectedTransactionId = second
    }
  }

  private func selection(over opened: UUID, comparing pair: RequestPair?) -> TrafficSelection {
    var rows = TrafficListSelectionModel()
    rows.selectAll([UUID(1), UUID(2)], start: nil)
    return TrafficSelection(row: opened, isOpen: true, rows: rows, comparison: pair)
  }

  @Test
  func `a page that comes back with a comparison has it at once, and takes it along again`() async {
    let store = makeStore { $0.selectedTransactionId = UUID(9) }
    await store.send(.pageShown(selected: selection(over: opened, comparing: pair), hidden: nil)) {
      $0.landings = 1
      $0.selectedTransactionId = opened
      $0.selectedPair = pair
      $0.comparison = pair
    }
    await store.send(.pairSelected(pair))
    await clock.run()

    await store.send(.pageShown(selected: TrafficSelection(row: UUID(9), isOpen: true), hidden: nil)) {
      $0.landings = 2
      $0.selectedTransactionId = UUID(9)
      $0.selectedPair = nil
      $0.comparison = nil
    }
  }

  @Test
  func `two that wait for their comparison go on waiting on a page that lists both`() async {
    let store = makeStore()
    await store.send(.pairSelected(pair)) {
      $0.selectedPair = pair
    }
    await clock.advance(by: .milliseconds(100))
    await store.send(.pageShown(selected: selection(over: opened, comparing: nil), hidden: nil)) {
      $0.landings = 1
    }
    await clock.advance(by: .milliseconds(50))
    await store.receive(\.comparisonTimerFired) {
      $0.comparison = pair
    }
  }

  @Test
  func `without the open dock two rows are only selected`() async {
    let store = makeStore {
      $0.selectedPair = pair
      $0.comparison = pair
    }
    var closed = selection(over: opened, comparing: nil)
    closed.row = nil
    closed.isOpen = false
    await store.send(.pageShown(selected: closed, hidden: nil)) {
      $0.landings = 1
      $0.selectedTransactionId = nil
      $0.detailPresentation = .none
      $0.selectedPair = nil
      $0.comparison = nil
    }
  }

  @Test
  func `a filter that hides one of the two shows the other, and gives both back at once`() async {
    let store = makeStore {
      $0.selectedPair = pair
      $0.comparison = pair
    }
    let both = selection(over: second, comparing: pair)
    await store.send(.listChanged(selected: TrafficSelection(row: second, isOpen: true), hidden: both)) {
      $0.selectedTransactionId = second
      $0.hiddenSelection = both
      $0.selectedPair = nil
      $0.comparison = nil
    }
    await store.send(.listChanged(selected: both, hidden: nil)) {
      $0.hiddenSelection = nil
      $0.selectedPair = pair
      $0.comparison = pair
    }
  }

  @Test
  func `Compare opens a closed dock at once, on the row it was chosen on`() async {
    let store = makeStore {
      $0.selectedTransactionId = nil
      $0.detailPresentation = .none
    }
    await store.send(.compareButtonTapped(pair, from: second)) {
      $0.selectedTransactionId = second
      $0.detailPresentation = .dock
      $0.selectedPair = pair
      $0.comparison = pair
    }
    await store.send(.pairSelected(pair))
  }

  @Test
  func `Compare doesn't wait, and the open dock keeps its row`() async {
    let store = makeStore()
    await store.send(.pairSelected(pair)) {
      $0.selectedPair = pair
    }
    await store.send(.compareButtonTapped(pair, from: second)) {
      $0.comparison = pair
    }
    await clock.run()
  }

  @Test
  func `closing the dock ends it`() async {
    let store = makeStore {
      $0.selectedPair = pair
      $0.comparison = pair
    }
    await store.send(.detailDismissed) {
      $0.detailPresentation = .none
      $0.selectedPair = nil
      $0.comparison = nil
    }
  }

  @Test
  func `the drag that closed it brings it back at once, over the row it had`() async {
    let store = makeStore {
      $0.selectedTransactionId = nil
      $0.detailPresentation = .none
    }
    await store.send(.dockDraggedBack(opened, comparing: pair)) {
      $0.selectedTransactionId = opened
      $0.detailPresentation = .dock
      $0.selectedPair = pair
      $0.comparison = pair
    }
    await store.send(.pairSelected(pair))
  }

  @Test
  func `the answer to Repeat takes its place, but not that of a comparison opened since`() async {
    let store = makeStore {
      $0.selectedPair = pair
      $0.comparison = pair
      $0.awaitedRepeat = AwaitedRepeat(id: UUID(9), takesSelection: true)
    }
    await store.send(.repeatListed(UUID(9))) {
      $0.awaitedRepeat = nil
      $0.selectedTransactionId = UUID(9)
      $0.selectedPair = nil
      $0.comparison = nil
    }

    let closed = makeStore {
      $0.selectedTransactionId = nil
      $0.detailPresentation = .none
      $0.awaitedRepeat = AwaitedRepeat(id: UUID(9), takesSelection: true)
    }
    await closed.send(.compareButtonTapped(pair, from: second)) {
      $0.selectedTransactionId = second
      $0.detailPresentation = .dock
      $0.selectedPair = pair
      $0.comparison = pair
      $0.awaitedRepeat?.takesSelection = false
    }
    await closed.send(.repeatListed(UUID(9))) {
      $0.awaitedRepeat = nil
    }
  }

  @Test
  func `the older request comes first, however they were selected`() {
    let now = Date(timeIntervalSinceReferenceDate: 0)
    let older = row(7, at: now)
    let newer = row(3, at: now.addingTimeInterval(1))
    let expected = RequestPair(older: older.id, newer: newer.id)
    expectNoDifference(RequestPair(older, newer), expected)
    expectNoDifference(RequestPair(newer, older), expected)

    let next = row(8, at: now)
    expectNoDifference(RequestPair(next, older), RequestPair(older: older.id, newer: next.id))
  }

  @Test
  func `both need their answer, or to have failed, and Lens must have read them`() {
    let answered = row(1)
    #expect(RequestPair(answered, row(2, state: .failed)) != nil)
    for state in [ConnectionState.connecting, .requestSent, .responseHeaderReceived, .breakpointed, .webSocket] {
      #expect(RequestPair(answered, row(2, state: state)) == nil)
    }
    #expect(RequestPair(answered, row(2, method: "CONNECT")) == nil)
  }

  @Test
  func `a head has what the exchange took and how much came back, as far as there was an answer`() {
    let request = row(1)
    request.statusCode = 200
    request.completionTime = request.startTime.addingTimeInterval(0.12)
    request.responseSize = 1229
    expectNoDifference(TrafficTransactionRow.measures(request), ["120 ms", "1.2 KB"])
    request.connectionState = .failed
    expectNoDifference(TrafficTransactionRow.measures(request), ["Failed", "1.2 KB"])
    request.statusCode = nil
    expectNoDifference(TrafficTransactionRow.measures(request), [])
  }

  private func row(
    _ number: Int,
    method: String = "GET",
    at time: Date = .init(timeIntervalSinceReferenceDate: 0),
    state: ConnectionState = .completed,
  ) -> HttpTransaction {
    HttpTransaction(
      sequenceNumber: number,
      startTime: time,
      method: method,
      url: URL(string: "https://api.example.test/orders/\(number)")!,
      host: "api.example.test",
      requestHeaders: [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
      connectionState: state,
    )
  }
}
