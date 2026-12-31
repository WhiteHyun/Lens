import AppShellClient
import ComposableArchitecture
import DockUI
import Foundation
import LensFoundation
import ProxyEngine
import RequestSenderClient
import Testing
import TrafficFeature

@MainActor
struct TrafficFeatureTests {
  private let first: UUID = .init(0)
  private let second: UUID = .init(1)

  @Test
  func `selecting a row opens the dock on it`() async {
    let store = TestStore(initialState: TrafficFeature.State()) { TrafficFeature() }

    await store.send(.selectionChanged(first)) {
      $0.selectedTransactionId = first
      $0.detailPresentation = .dock
    }
    await store.send(.selectionChanged(second)) {
      $0.selectedTransactionId = second
    }
  }

  @Test
  func `reopening the same row preserves the dragged split and changing rows keeps the dock open`() async {
    let initial = TrafficFeature.State()
    initial.$dockHeightFraction.withLock { $0 = 0.63 }
    let store = TestStore(initialState: initial) { TrafficFeature() }

    await store.send(.selectionChanged(first)) {
      $0.selectedTransactionId = first
      $0.detailPresentation = .dock
    }
    await store.send(.detailDismissed) {
      $0.detailPresentation = .none
    }
    await store.send(.selectionChanged(first)) {
      $0.detailPresentation = .dock
    }
    await store.send(.selectionChanged(second)) {
      $0.selectedTransactionId = second
    }
    #expect(store.state.dockHeightFraction == 0.63)
  }

  @Test
  func `Show and Hide switch whether uninspected connections are listed`() async {
    let store = TestStore(initialState: TrafficFeature.State()) { TrafficFeature() }
    #expect(!store.state.showsUninspectedConnections)

    await store.send(.uninspectedConnectionsButtonTapped) {
      $0.$showsUninspectedConnections.withLock { $0 = true }
    }
    await store.send(.uninspectedConnectionsButtonTapped) {
      $0.$showsUninspectedConnections.withLock { $0 = false }
    }
  }

  @Test
  func `clearing the filters returns the scope to all`() async {
    var state = TrafficFeature.State()
    state.filter.scope = .errors
    state.filter.searchText = "orders"
    let store = TestStore(initialState: state) { TrafficFeature() }

    await store.send(.clearFiltersButtonTapped) {
      $0.filter = TrafficFilter()
    }
  }

  @Test
  func `clearing the filters keeps where the search looks`() async {
    var state = TrafficFeature.State()
    state.filter.searchTarget = .bodies
    state.filter.searchText = "error_code"
    let store = TestStore(initialState: state) { TrafficFeature() }

    await store.send(.clearFiltersButtonTapped) {
      $0.filter = TrafficFilter(searchTarget: .bodies)
    }
  }

  @Test
  func `losing the selection closes the dock`() async {
    var state = TrafficFeature.State()
    state.selectedTransactionId = first
    state.detailPresentation = .dock
    let store = TestStore(initialState: state) { TrafficFeature() }

    await store.send(.selectionChanged(nil)) {
      $0.selectedTransactionId = nil
      $0.detailPresentation = .none
    }
  }

  @Test
  func `closing the dock keeps the row selected, and the row can still be let go`() async {
    var state = TrafficFeature.State()
    state.selectedTransactionId = first
    state.detailPresentation = .dock
    let store = TestStore(initialState: state) { TrafficFeature() }

    await store.send(.detailDismissed) {
      $0.detailPresentation = .none
    }
    await store.send(.selectionChanged(nil)) {
      $0.selectedTransactionId = nil
    }
  }

  @Test
  func `Return closes the selected row's dock and opens it again`() async {
    let store = TestStore(initialState: TrafficFeature.State()) { TrafficFeature() }
    await store.send(.openKeyPressed)

    await store.send(.selectionChanged(first)) {
      $0.selectedTransactionId = first
      $0.detailPresentation = .dock
    }
    await store.send(.openKeyPressed) {
      $0.detailPresentation = .none
    }
    await store.send(.openKeyPressed) {
      $0.detailPresentation = .dock
    }
  }

  @Test
  func `the row that a filter leaves of several is selected, and its dock stays closed`() async {
    let store = TestStore(initialState: TrafficFeature.State()) { TrafficFeature() }

    await store.send(.selectedWithoutOpening(second)) {
      $0.selectedTransactionId = second
    }
    await store.send(.openKeyPressed) {
      $0.detailPresentation = .dock
    }
  }

  @Test
  func `Show in Traffic selects the capture once the list shows it`() async {
    var state = TrafficFeature.State()
    state.filter.searchText = "orders"
    let store = TestStore(initialState: state) { TrafficFeature() }

    await store.send(.showRequested(first)) {
      $0.pendingSelection = first
      $0.clearsFilterForPendingSelection = true
    }
    await store.send(.pendingSelectionResolved(isListed: true)) {
      $0.pendingSelection = nil
      $0.clearsFilterForPendingSelection = false
      $0.selectedTransactionId = first
      $0.detailPresentation = .dock
    }
    await store.send(.pendingSelectionResolved(isListed: true))
  }

  @Test
  func `Show in Traffic clears a filter that hides the request`() async {
    var state = TrafficFeature.State()
    state.selectedTransactionId = second
    state.detailPresentation = .dock
    state.filter.searchText = "orders"
    let store = TestStore(initialState: state) { TrafficFeature() }

    await store.send(.showRequested(first)) {
      $0.pendingSelection = first
      $0.clearsFilterForPendingSelection = true
    }
    await store.send(.pendingSelectionResolved(isListed: false)) {
      $0.filter = TrafficFilter()
      $0.clearsFilterForPendingSelection = false
    }
    await store.send(.pendingSelectionResolved(isListed: true)) {
      $0.pendingSelection = nil
      $0.selectedTransactionId = first
    }

    await store.send(.showRequested(second)) {
      $0.pendingSelection = second
      $0.clearsFilterForPendingSelection = true
    }
    await store.send(.pendingSelectionResolved(isListed: false)) {
      $0.pendingSelection = nil
      $0.clearsFilterForPendingSelection = false
    }
  }

  @Test
  func `a place that Back leads to has its filter, and no link goes on from before`() async {
    var state = TrafficFeature.State()
    state.pendingSelection = second
    state.clearsFilterForPendingSelection = true
    state.awaitedRepeat = AwaitedRepeat(id: second, takesSelection: true)
    state.hiddenSelection = TrafficSelection(row: second, isOpen: true)
    var filter = TrafficFilter()
    filter.searchText = "orders"
    let store = TestStore(initialState: state) { TrafficFeature() }

    await store.send(.placeRestored(filter)) {
      $0.filter = filter
      $0.restoredFilter = filter
      $0.pendingSelection = nil
      $0.clearsFilterForPendingSelection = false
      $0.awaitedRepeat?.takesSelection = false
      $0.hiddenSelection = nil
    }
  }

  @Test
  func `the filter is bindable`() async {
    let store = TestStore(initialState: TrafficFeature.State()) { TrafficFeature() }
    var filter = TrafficFilter()
    filter.searchText = "checkout"

    await store.send(.binding(.set(\.filter, filter))) { $0.filter = filter }
    await store.send(.clearFiltersButtonTapped) { $0.filter = TrafficFilter() }
  }

  @Test
  func `the dock starts closed, at its standard height`() {
    let state = TrafficFeature.State()
    #expect(state.detailPresentation == .none)
    #expect(state.dockHeightFraction == Double(DockGeometry.peekFraction))
  }

  @Test
  func `the height the dock was dragged to is there in the next launch`() async {
    let store = TestStore(initialState: TrafficFeature.State()) { TrafficFeature() }

    await store.send(.dockResized(fraction: 0.55)) {
      $0.$dockHeightFraction.withLock { $0 = 0.55 }
    }
    #expect(TrafficFeature.State().dockHeightFraction == 0.55)
  }

  @Test
  func `a drag that closed the dock brings it back, but not over a request opened since`() async {
    let store = TestStore(initialState: TrafficFeature.State()) { TrafficFeature() }

    await store.send(.selectionChanged(first)) {
      $0.selectedTransactionId = first
      $0.detailPresentation = .dock
    }
    await store.send(.detailDismissed) {
      $0.detailPresentation = .none
    }
    await store.send(.dockDraggedBack(first, comparing: nil)) {
      $0.detailPresentation = .dock
    }
    await store.send(.selectionChanged(second)) {
      $0.selectedTransactionId = second
    }
    await store.send(.dockDraggedBack(first, comparing: nil))
  }

  private let request: RepeatableRequest = .init(
    id: UUID(9),
    source: .new,
    name: "",
    method: "GET",
    urlString: "https://example.com",
  )

  @Test
  func `Edit and Repeat, Save and a pasted curl go to the Request window`() async throws {
    let curl = try CurlCommandParser.parse("curl https://example.com")
    let store = TestStore(initialState: TrafficFeature.State()) { TrafficFeature() }

    await store.send(.editAndRepeatButtonTapped(request))
    await store.receive(\.delegate.editAndRepeat)
    await store.send(.saveRequestButtonTapped(request))
    await store.receive(\.delegate.saveRequest)
    await store.send(.curlPasted(curl))
    await store.receive(\.delegate.curlPasted)
  }

  @Test
  func `New Collection from Selection hands the selected requests on`() async {
    let store = TestStore(initialState: TrafficFeature.State()) { TrafficFeature() }

    await store.send(.newCollectionFromSelectionTapped([request, request]))
    await store.receive(\.delegate.newCollectionFromSelection, [request, request])
    await store.send(.newCollectionFromSelectionTapped([]))
  }

  @Test
  func `a pasted curl is ignored in a Space Lens can't reach`() async throws {
    let curl = try CurlCommandParser.parse("curl https://example.com")
    let store = TestStore(initialState: TrafficFeature.State()) { TrafficFeature() }

    await store.send(.workspaceAccessChanged(.unavailable)) { $0.access = .unavailable }
    await store.send(.curlPasted(curl))
  }

  @Test
  func `choosing a sort replaces the column and direction`() async {
    let store = TestStore(initialState: TrafficFeature.State()) { TrafficFeature() }
    await store.send(.sortChosen(.duration, ascending: false)) { $0.sortColumn = .duration }
    await store.send(.sortChosen(.time, ascending: true)) {
      $0.sortColumn = .time
      $0.sortAscending = true
    }
  }

  @Test
  func `the record toggle starts or stops a recording`() async {
    let calls = LockIsolated<[String]>([])
    let store = TestStore(initialState: TrafficFeature.State()) { TrafficFeature() } withDependencies: {
      $0.appShell.beginRecording = { calls.withValue { $0.append("begin") } }
      $0.appShell.stopRecording = { calls.withValue { $0.append("stop") } }
      $0.appShell.saveCapture = { calls.withValue { $0.append("save") } }
    }

    await store.send(.recordButtonTapped(isRecording: false))
    await store.send(.recordButtonTapped(isRecording: true))
    await store.send(.saveCaptureButtonTapped)
    await store.finish()
    #expect(calls.value == ["begin", "stop", "save"])
  }

  @Test
  func `Show First Call turns the Duplicates filter off, so the first call can be selected`() async {
    let host = FilterRule(property: .host, operator: .contains, value: "api")
    var state = TrafficFeature.State()
    state.filter.rules = [host, FilterRule(property: .isDuplicate, operator: .isTrue)]
    let store = TestStore(initialState: state) { TrafficFeature() }
    await store.send(.showFirstCallTapped(first)) {
      $0.filter.rules = [host]
      $0.pendingSelection = first
      $0.clearsFilterForPendingSelection = true
    }
    await store.send(.pendingSelectionResolved(isListed: false)) {
      $0.filter = TrafficFilter()
      $0.clearsFilterForPendingSelection = false
    }
    await store.send(.pendingSelectionResolved(isListed: true)) {
      $0.pendingSelection = nil
      $0.selectedTransactionId = first
      $0.detailPresentation = .dock
    }
  }
}
