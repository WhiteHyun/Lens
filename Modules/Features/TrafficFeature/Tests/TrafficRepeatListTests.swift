import AppKit
import AppShellClient
import ComposableArchitecture
import Foundation
import LensFoundation
import ProxyControlClient
import ProxyEngine
import RequestSenderClient
import SwiftUI
import Testing
import ToastUI
@testable import TrafficFeature

@MainActor
struct TrafficRepeatListTests {
  private let new: UUID = .init(0)
  private let old: UUID = .init(100)

  @Test
  func `the request Repeat sent opens while it waits for its answer, and none is left to count`() async throws {
    let page = HostedPage()
    try await page.open(old)

    page.store.send(.repeatButtonTapped(HostedPage.request, from: .menu(openedRow: old)))
    try await page.wait { page.store.selectedTransactionId == new }

    #expect(page.capture.transaction(byId: new)?.connectionState == .requestSent)
    #expect(page.store.isDockOpen)
    #expect(page.store.awaitedRepeat == nil)
    try await page.wait { page.placement.openedRow == new }
    #expect(page.placement.following.since == page.tools.highWater)
    #expect(page.hidden.value == [])
  }

  @Test
  func `with rows coming in all the time it opens the one it sent`() async throws {
    let page = HostedPage()
    try await page.open(old)

    page.store.send(.repeatButtonTapped(HostedPage.request, from: .menu(openedRow: old)))
    for number in 200 ..< 240 {
      page.record(UUID(number))
    }
    try await page.wait { page.store.selectedTransactionId == new }
    #expect(page.hidden.value == [])
  }

  @Test
  func `on another host's page it stays where it is and says so once`() async throws {
    let page = HostedPage(host: "other.example.test")
    try await page.open(old, host: "other.example.test")

    page.store.send(.repeatButtonTapped(HostedPage.request, from: .menu(openedRow: old)))
    try await page.wait { page.store.awaitedRepeat?.stage == .hidden }
    page.answer(new, statusCode: 200)
    try await page.wait { page.hidden.value == [new] }
    #expect(page.store.awaitedRepeat == nil)
    #expect(page.store.selectedTransactionId == old)

    page.record(UUID(200), host: "other.example.test")
    try await page.wait { page.tools.listedRows.count == 2 }
    #expect(page.hidden.value == [new])
    #expect(page.store.selectedTransactionId == old)
  }

  @Test
  func `on Errors it opens when it fails like the one before, without a word`() async throws {
    let page = HostedPage(filter: TrafficFilter(scope: .errors))
    try await page.open(old, statusCode: 500)

    page.store.send(.repeatButtonTapped(HostedPage.request, from: .menu(openedRow: old)))
    try await page.wait { page.store.awaitedRepeat?.stage == .hidden }
    #expect(page.store.selectedTransactionId == old)

    page.answer(new, statusCode: 500)
    try await page.wait { page.store.selectedTransactionId == new }
    #expect(page.hidden.value == [])
  }

  @Test
  func `on Errors it says so when it goes through this time`() async throws {
    let page = HostedPage(filter: TrafficFilter(scope: .errors))
    try await page.open(old, statusCode: 500)

    page.store.send(.repeatButtonTapped(HostedPage.request, from: .menu(openedRow: old)))
    try await page.wait { page.capture.transaction(byId: new) != nil }
    page.answer(new, statusCode: 200)
    try await page.wait { page.hidden.value == [new] }
    #expect(page.store.selectedTransactionId == old)

    page.store.send(.showRepeatTapped(new))
    try await page.wait { page.store.selectedTransactionId == new }
    #expect(page.store.filter.scope == .all)
    #expect(page.store.pendingSelection == nil)
  }

  @Test
  func `Show leaves a filter alone that lists the request`() async throws {
    let page = HostedPage(filter: TrafficFilter(searchText: "orders"))
    try await page.open(old)
    page.record(new)
    try await page.wait { page.tools.listedRows.count == 2 }

    page.store.send(.showRepeatTapped(new))
    try await page.wait { page.store.selectedTransactionId == new }
    #expect(page.store.filter.searchText == "orders")
  }

  @Test
  func `Show from another host's page clears no filter that lists the request`() async throws {
    let page = HostedPage(host: "other.example.test", filter: TrafficFilter(searchText: "orders"))
    try await page.open(old, host: "other.example.test")
    try await page.capture(new)

    page.address.host = nil
    page.store.send(.showRepeatTapped(new))
    try await page.wait { page.store.selectedTransactionId == new }
    #expect(page.store.filter.searchText == "orders")
    #expect(page.store.pendingSelection == nil)
  }

  @Test
  func `Show in Traffic opens the request from another host's page`() async throws {
    let page = HostedPage(host: "other.example.test")
    try await page.open(old, host: "other.example.test")
    try await page.capture(new)

    page.address.host = nil
    page.store.send(.showRequested(new))
    try await page.wait { page.store.pendingSelection == nil }
    #expect(page.store.selectedTransactionId == new)
  }

  @Test
  func `Show opens a request the list hasn't taken in yet`() async throws {
    let page = HostedPage(filter: TrafficFilter(searchText: "orders"))
    try await page.open(old)
    try await page.capture(new)

    page.store.send(.showRepeatTapped(new))
    try await page.wait { page.store.pendingSelection == nil }
    #expect(page.store.selectedTransactionId == new)
    #expect(page.store.filter.searchText == "orders")
  }
}

@MainActor
@Observable
final class PageAddress {
  var host: String?
  var isTraffic = true

  init(host: String?) {
    self.host = host
  }
}

private struct AddressedPage: View {
  let address: PageAddress
  let store: StoreOf<TrafficFeature>

  var body: some View {
    if address.isTraffic {
      TrafficListView(
        store: store,
        hostFilter: address.host,
        mutedHosts: [],
        isRecording: false,
        onStartProxy: nil,
        onClearTraffic: {
        },
      )
    }
  }
}

@MainActor
final class HostedPage {
  static let request: RepeatableRequest = .init(
    id: UUID(9),
    source: .new,
    name: "",
    method: "GET",
    urlString: "https://api.example.test/orders",
  )

  let address: PageAddress
  let breakpoints: BreakpointEngine = .init()
  let capture: TrafficStore = .init()
  let hidden: LockIsolated<[UUID]> = .init([])
  let placement: TrafficListPlacement = .init()
  let places: TrafficPlaces = .init()
  let store: StoreOf<TrafficFeature>
  let toasts: ToastCenter = .init()
  let tools: TrafficTools = .init()
  let undo: TrafficUndo
  let window: NSWindow

  private let host: NSView

  init(host pageHost: String? = nil, filter: TrafficFilter = .init(), core: any CoreClient = UnavailableCoreClient()) {
    _ = NSApplication.shared
    address = PageAddress(host: pageHost)
    var state = TrafficFeature.State()
    state.filter = filter
    store = Store(initialState: state) { TrafficFeature() } withDependencies: { [capture, hidden] in
      $0.appShell.repeatIsHidden = { id in hidden.withValue { $0.append(id) } }
      $0.continuousClock = TestClock()
      $0.proxyControl.start = { nil }
      $0.requestSender = RequestSenderClient { _, _, id in
        Self.record(id, in: capture)
        return nil
      } response: { _ in
        nil
      } cancel: { _ in
      }
      $0.uuid = .incrementing
    }
    undo = TrafficUndo(capture: capture, store: store, core: TrafficUndo.Core(capture), toasts: toasts)
    host = NSHostingView(
      rootView: AddressedPage(address: address, store: store)
        .environment(\.coreClient, core)
        .environment(capture)
        .environment(breakpoints)
        .environment(placement)
        .environment(places)
        .environment(tools)
        .environment(undo)
        .frame(width: 900, height: 500)
    )
    window = NSWindow(
      contentRect: CGRect(x: -20000, y: -20000, width: 900, height: 500),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.orderFrontRegardless()
  }

  isolated deinit {
    window.close()
  }

  func open(_ id: UUID, host: String = "api.example.test", statusCode: Int = 200) async throws {
    record(id, host: host)
    answer(id, statusCode: statusCode)
    try await wait { tools.listedRows.contains { $0.id == id } }
    store.send(.selectionChanged(id))
    try await wait { placement.openedRow == id }
  }

  func show(_ selection: TrafficSelection) {
    guard let latest = capture.transactions.last else { return }
    let place = TrafficPlace(latest: TrafficPlace.Mark(id: latest.id, number: latest.sequenceNumber), selection: selection)
    places.restore(place, on: TrafficPage(host: address.host))
  }

  func compare(_ pair: RequestPair, over opened: UUID) async throws {
    var rows = TrafficListSelectionModel()
    rows.selectAll([pair.older, pair.newer], start: nil)
    show(TrafficSelection(row: opened, isOpen: true, rows: rows))
    try await wait { store.selectedPair == pair && placement.openedRow == opened }
    store.send(.compareButtonTapped(pair, from: opened))
    try #require(store.comparison == pair)
  }

  func record(_ id: UUID, host: String = "api.example.test") {
    Self.record(id, host: host, in: capture)
  }

  func capture(_ id: UUID, host: String = "api.example.test") async throws {
    record(id, host: host)
    for _ in 0 ..< 400 where capture.transaction(byId: id) == nil {
      try await Task.sleep(for: .milliseconds(1))
    }
    try #require(capture.transaction(byId: id) != nil)
  }

  private nonisolated static func record(_ id: UUID, host: String = "api.example.test", in capture: TrafficStore) {
    capture.recordNewRequest(
      id: id,
      method: "GET",
      url: URL(string: "https://\(host)/orders")!,
      host: host,
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: Date(),
    )
  }

  func answer(_ id: UUID, statusCode: Int) {
    capture.recordResponse(
      transactionId: id,
      statusCode: statusCode,
      statusMessage: "",
      headers: [],
      body: nil,
    )
  }

  var firstRow: UUID? {
    let rows = tools.listedRows
    return placement.scroller.indexAtTop(ofRows: rows.count).map { rows[$0].id }
  }

  func rowsAbove(_ row: UUID) -> Int? {
    let rows = tools.listedRows.map(\.id)
    guard let first = firstRow.flatMap(rows.firstIndex(of:)) else { return nil }
    return rows.firstIndex(of: row).map { $0 - first }
  }

  func movePointer(to point: CGPoint) {
    let event = NSEvent.mouseEvent(
      with: .mouseMoved,
      location: point,
      modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber,
      context: nil,
      eventNumber: 0,
      clickCount: 0,
      pressure: 0,
    )
    if let event {
      host.mouseMoved(with: event)
    }
  }

  func wait(sourceLocation: SourceLocation = #_sourceLocation, until isDone: () -> Bool) async throws {
    for _ in 0 ..< 400 where !isDone() {
      host.layoutSubtreeIfNeeded()
      try await Task.sleep(for: .milliseconds(25))
    }
    try #require(isDone(), sourceLocation: sourceLocation)
  }
}
