import ComposableArchitecture
import Foundation
import ProxyEngine
import Testing
@testable import TrafficFeature

@MainActor
struct TrafficHiddenSelectionTests {
  private static let row: UUID = .init(0)
  private static let other: UUID = .init(1)
  private static let hidden: TrafficSelection = .init(row: row, isOpen: true)

  private static func state(hiding hidden: TrafficSelection? = hidden) -> TrafficFeature.State {
    var state = TrafficFeature.State()
    state.hiddenSelection = hidden
    return state
  }

  @Test
  func `the list hides a request and shows it again`() async {
    var state = TrafficFeature.State()
    state.selectedTransactionId = Self.row
    state.detailPresentation = .dock
    let store = TestStore(initialState: state) { TrafficFeature() }

    await store.send(.listChanged(selected: TrafficSelection(), hidden: Self.hidden)) {
      $0.selectedTransactionId = nil
      $0.detailPresentation = .none
      $0.hiddenSelection = Self.hidden
    }
    await store.send(.listChanged(selected: Self.hidden, hidden: nil)) {
      $0.landings = 1
      $0.selectedTransactionId = Self.row
      $0.detailPresentation = .dock
      $0.hiddenSelection = nil
    }
  }

  @Test
  func `another page brings its own selection`() async {
    let store = TestStore(initialState: Self.state(hiding: nil)) { TrafficFeature() }

    await store.send(.pageShown(selected: TrafficSelection(row: Self.other), hidden: Self.hidden)) {
      $0.landings = 1
      $0.selectedTransactionId = Self.other
      $0.hiddenSelection = Self.hidden
    }
    await store.send(.pageShown(selected: TrafficSelection(), hidden: nil)) {
      $0.landings = 2
      $0.selectedTransactionId = nil
      $0.hiddenSelection = nil
    }
  }

  @Test
  func `whatever is chosen takes its place`() async {
    let choices: [TrafficFeature.Action] = [
      .activeSpaceChanged(UUID(9)),
      .compareButtonTapped(RequestPair(older: Self.other, newer: UUID(2)), from: Self.other),
      .selectedWithoutOpening(Self.other),
      .selectionChanged(nil),
      .selectionChanged(Self.other),
      .severalRowsSelected,
      .showFirstCallTapped(Self.other),
      .showRepeatTapped(Self.other),
      .showRequested(Self.other),
    ]
    for choice in choices {
      let store = TestStore(initialState: Self.state()) { TrafficFeature() }
      store.exhaustivity = .off
      await store.send(choice) { $0.hiddenSelection = nil }
    }
  }

  @Test
  func `a search, a chip and another order leave it waiting`() async {
    let changes: [TrafficFeature.Action] = [
      .binding(.set(\.filter, TrafficFilter(searchText: "orders"))),
      .clearFiltersButtonTapped,
      .sortChosen(.host, ascending: true),
    ]
    for change in changes {
      let store = TestStore(initialState: Self.state()) { TrafficFeature() }
      store.exhaustivity = .off
      await store.send(change)
      #expect(store.state.hiddenSelection == Self.hidden)
    }
  }

  @Test
  func `Repeat doesn't open over a request that a page or a filter has opened since`() async {
    var state = Self.state(hiding: nil)
    state.awaitedRepeat = AwaitedRepeat(id: Self.other, takesSelection: true)
    let store = TestStore(initialState: state) { TrafficFeature() }

    await store.send(.pageShown(selected: TrafficSelection(), hidden: nil)) { $0.landings = 1 }
    await store.send(.pageShown(selected: Self.hidden, hidden: nil)) {
      $0.landings = 2
      $0.selectedTransactionId = Self.row
      $0.detailPresentation = .dock
      $0.awaitedRepeat?.takesSelection = false
    }
  }

  @Test
  func `nor over a comparison with the same request underneath`() async {
    var state = Self.state(hiding: nil)
    state.selectedTransactionId = Self.row
    state.detailPresentation = .dock
    state.awaitedRepeat = AwaitedRepeat(id: UUID(9), takesSelection: true)
    let store = TestStore(initialState: state) { TrafficFeature() }

    let pair = RequestPair(older: Self.row, newer: Self.other)
    var compared = Self.hidden
    compared.rows = TrafficListSelectionModel()
    compared.rows?.selectAll([Self.row, Self.other], start: nil)
    compared.comparison = pair
    await store.send(.pageShown(selected: compared, hidden: nil)) {
      $0.landings = 1
      $0.selectedPair = pair
      $0.comparison = pair
      $0.awaitedRepeat?.takesSelection = false
    }
  }
}
