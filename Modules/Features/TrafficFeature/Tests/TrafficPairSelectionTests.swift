import AlertUI
import AppKit
import ComposableArchitecture
import CustomDump
import LensDatabase
import SQLiteData
import SwiftUI
import Testing
import WorkspaceChromeUI
@testable import ProxyEngine
@testable import TrafficFeature
@testable import TransactionDetailUI

@MainActor
@Suite(.serialized, .timeLimit(.minutes(1)))
struct TrafficPairSelectionTests {
  @Test
  func `a second row is compared with the first, and its going brings the first one back`() async throws {
    let page = try await Page()
    try await page.click(1)
    #expect(page.shown == .detail(1))
    page.store.send(.binding(.set(\.dockHeightFraction, 0.6)))

    try await page.click(3, .command)
    try await page.wait { page.shown == .comparison(1, 3) }
    #expect(page.shown == .comparison(1, 3))
    expectNoDifference(page.selected, [1, 3])

    try await page.click(3, .command)
    #expect(page.shown == .detail(1))
    expectNoDifference(page.selected, [1])
    #expect(page.store.dockHeightFraction == 0.6)
  }

  @Test
  func `without the first one the dock is on the row that is left`() async throws {
    let page = try await Page()
    try await page.click(3)
    try await page.click(1, .command)
    try await page.wait { page.shown == .comparison(1, 3) }
    #expect(page.shown == .comparison(1, 3))
    try await page.click(3, .command)
    #expect(page.shown == .detail(1))
    expectNoDifference(page.selected, [1])
  }

  @Test
  func `a third row leaves the dock on the request it had, and two of them are compared again`() async throws {
    let page = try await Page()
    try await page.click(0)
    try await page.click(1, .command)
    try await page.wait { page.shown == .comparison(0, 1) }
    try await page.click(2, .command)
    #expect(page.shown == .detail(0))
    expectNoDifference(page.selected, [0, 1, 2])

    try await page.click(0, .command)
    try await page.wait { page.shown == .comparison(1, 2) }
    #expect(page.shown == .comparison(1, 2))
  }

  @Test
  func `a held arrow key goes past two rows without comparing them`() async throws {
    let page = try await Page()
    try await page.click(0)
    page.arrow(.keyDown, .shift)
    expectNoDifference(page.selected, [0, 1])
    #expect(page.store.selectedPair == nil)
    page.arrow(.keyDown, .shift, isRepeat: true)
    page.arrow(.keyDown, .shift, isRepeat: true)
    page.arrow(.keyUp)
    try await page.settle()
    expectNoDifference(page.selected, [0, 1, 2, 3])
    #expect(page.store.selectedPair == nil)
    expectNoDifference(page.model.history, [.closed, .detail(0)])
  }

  @Test
  func `one press of it compares the two, and a press at the list's end changes nothing`() async throws {
    let page = try await Page()
    try await page.click(3)
    page.arrow(.keyDown, .shift)
    page.arrow(.keyUp)
    try await page.wait { page.shown == .comparison(3, 4) }
    #expect(page.shown == .comparison(3, 4))

    page.arrow(.keyDown, .shift)
    page.arrow(.keyUp)
    try await page.settle()
    expectNoDifference(page.model.history, [.closed, .detail(3), .comparison(3, 4)])
  }

  @Test
  func `a key whose release never comes isn't waited for`() async throws {
    let page = try await Page()
    try await page.click(0)
    page.arrow(.keyDown, .shift)
    try await page.wait(turns: 400) { page.shown == .comparison(0, 1) }
    #expect(page.shown == .comparison(0, 1))
  }

  @Test
  func `a request that waits for its answer is compared once it has it`() async throws {
    let page = try await Page()
    page.rows[2].connectionState = .requestSent
    try await page.click(0)
    try await page.click(2, .command)
    expectNoDifference(page.selected, [0, 2])
    #expect(page.store.selectedPair == nil)

    page.rows[2].connectionState = .completed
    try await page.wait { page.shown == .comparison(0, 2) }
    #expect(page.shown == .comparison(0, 2))
  }

  @Test
  func `what is being made of the opened request meanwhile stays`() async throws {
    let page = try await Page()
    page.rows[0].responseHeaders = [("Content-Type", "application/json")]
    page.rows[0].responseBody = Data(#"{"id":1}"#.utf8)
    page.rows[2].connectionState = .requestSent
    try await page.click(0)
    try await page.click(2, .command)
    try await page.focusBody()
    try await page.openSaveAsVariable()
    #expect(page.showsDialog)

    page.rows[2].connectionState = .completed
    try await page.wait { page.shown == .comparison(0, 2) && page.element("sideBySideRequestSection-headers") == nil }
    #expect(page.shown == .comparison(0, 2))
    #expect(page.element("sideBySideRequestSection-headers") == nil)
    #expect(page.showsDialog)

    try await page.wait(turns: 300) { !page.isKeyboardMoving }
    #expect(!page.isKeyboardMoving)
    try await page.press(.escape)
    #expect(!page.showsDialog)
    try await page.wait { page.listHasKeyboard }
    try await page.press(.down)
    expectNoDifference(page.selected, [3])
  }

  @Test
  func `the list has the keyboard again when the detail that had it goes`() async throws {
    let page = try await Page()
    page.rows[0].responseHeaders = [("Content-Type", "application/json")]
    page.rows[0].responseBody = Data(#"{"id":1}"#.utf8)
    page.rows[2].connectionState = .requestSent
    try await page.click(0)
    try await page.click(2, .command)
    try await page.focusBody()

    page.rows[2].connectionState = .completed
    try await page.wait { page.shown == .comparison(0, 2) && page.listHasKeyboard }
    try await page.press(.down)
    expectNoDifference(page.selected, [3])
  }

  @Test
  func `Peek compares its request with the opened one all the same`() async throws {
    let page = try await Page()
    try await page.click(0)
    try await page.click(1, .command)
    try await page.wait { page.shown == .comparison(0, 1) }
    try await page.click(4, .shift)
    try await page.press("trafficPeekCompare")
    try await page.wait { page.peekComparison != nil }
    #expect(page.peekComparison == "0 and 4")
  }

  @Test(arguments: [Key.return, .space])
  func `with the dock closed Return and Space open it on both, and both stay selected`(key: Key) async throws {
    let page = try await Page()
    try await page.click(1)
    try await page.click(2, .command)
    try await page.wait { page.shown == .comparison(1, 2) }
    try await page.press(key)
    #expect(page.shown == .closed)
    #expect(page.store.selectedPair == nil)
    expectNoDifference(page.selected, [1, 2])

    try await page.press(key)
    #expect(page.shown == .comparison(1, 2))
    expectNoDifference(page.selected, [1, 2])
    #expect(page.store.selectedTransactionId == page.rows[2].id)
  }

  @Test
  func `the dock's edge takes a comparison away, and the same movement brings it back`() async throws {
    let page = try await Page()
    try await page.click(1)
    try await page.click(2, .command)
    try await page.wait { page.shown == .comparison(1, 2) }

    try await page.pressEdge()
    try await page.dragEdge(by: -500)
    #expect(page.shown == .closed)
    expectNoDifference(page.selected, [1, 2])
    try await page.dragEdge(by: -20)
    #expect(page.shown == .comparison(1, 2))
    expectNoDifference(page.selected, [1, 2])
    #expect(page.store.selectedTransactionId == page.rows[1].id)

    try await page.dragEdge(by: -500)
    #expect(page.shown == .closed)
    try await page.takeEdgeBack()
    #expect(page.shown == .comparison(1, 2))
    try await page.releaseEdge(at: -500)
    #expect(page.shown == .comparison(1, 2))
    expectNoDifference(page.selected, [1, 2])
    expectNoDifference(
      page.model.history,
      [.closed, .detail(1), .comparison(1, 2), .closed, .comparison(1, 2), .closed, .comparison(1, 2)],
    )
  }

  @Test
  func `with more rows selected the edge brings the dock back too, on the request it had`() async throws {
    let page = try await Page()
    try await page.click(0)
    try await page.click(1, .command)
    try await page.click(2, .command)
    try await page.wait { page.shown == .detail(0) }

    try await page.pressEdge()
    try await page.dragEdge(by: -500)
    #expect(page.shown == .closed)
    expectNoDifference(page.selected, [0, 1, 2])
    try await page.dragEdge(by: -20)
    #expect(page.shown == .detail(0))
    expectNoDifference(page.selected, [0, 1, 2])
    try await page.releaseEdge(at: -20)
    #expect(page.shown == .detail(0))

    try await page.click(0)
    try await page.press(.escape)
    expectNoDifference(page.selected, [0])
  }

  @Test
  func `Compare in a row's menu opens the closed dock on both`() async throws {
    let page = try await Page()
    try await page.click(1)
    try await page.click(2, .command)
    page.store.send(.detailDismissed)
    try await page.settle()
    expectNoDifference(page.selected, [1, 2])
    #expect(page.shown == .closed)

    let pair = try #require(RequestPair(page.rows[1], page.rows[2]))
    page.store.send(.compareButtonTapped(pair, from: page.rows[1].id))
    try await page.settle()
    #expect(page.shown == .comparison(1, 2))
    expectNoDifference(page.selected, [1, 2])
  }

  @Test
  func `the heads say which request is which, and a click on one selects it alone`() async throws {
    let page = try await Page()
    page.rows[1].statusCode = 404
    page.rows[1].completionTime = page.rows[1].startTime.addingTimeInterval(0.12)
    page.rows[1].responseSize = 1229
    page.rows[2].statusCode = nil
    page.rows[2].connectionState = .failed
    try await page.click(2)
    try await page.click(1, .command)
    try await page.wait { page.shown == .comparison(1, 2) }
    try await page.wait { page.heads.count == 2 }
    let time = TrafficTransactionRow.timeLabel(page.rows[1])
    expectNoDifference(page.heads, [
      "#1, GET /orders/1, 404, \(time), 120 ms, 1.2 KB",
      "#2, GET /orders/2, Failed, \(time)",
    ])

    try await page.press("comparedRequest-1")
    try await page.wait { page.shown == .detail(1) }
    #expect(page.shown == .detail(1))
    expectNoDifference(page.selected, [1])
  }

  @Test
  func `the sections are the ones that were chosen before`() async throws {
    let page = try await Page()
    try await page.click(1)
    try await page.press("sideBySideRequestSection-headers")
    try await page.wait { page.isChosen("sideBySideRequestSection-headers") }
    try await page.click(2, .command)
    try await page.wait { page.shown == .comparison(1, 2) }
    #expect(page.element("sideBySideRequestSection-headers") == nil)
    try await page.click(2, .command)
    try await page.wait { page.element("sideBySideRequestSection-headers") != nil }
    #expect(page.isChosen("sideBySideRequestSection-headers"))
  }

  @Test
  func `a list that comes back with both rows finds them compared`() async throws {
    let page = try await Page()
    try await page.click(1)
    try await page.click(2, .command)
    try await page.wait { page.shown == .comparison(1, 2) }
    page.model.showsList = false
    try await page.wait { page.selected.isEmpty }
    page.model.showsList = true
    try await page.wait { page.selected.count == 2 }
    try await page.settle()
    expectNoDifference(page.selected, [1, 2])
    expectNoDifference(page.model.history, [.closed, .detail(1), .comparison(1, 2)])
  }

  @Test
  func `Undo of Clear brings the comparison back too`() async throws {
    let page = HostedPage()
    let rows = [UUID(1), UUID(2), UUID(3)]
    for row in rows {
      page.record(row)
      page.answer(row, statusCode: 200)
    }
    try await page.wait { page.tools.listedRows.count == 3 }
    let pair = RequestPair(older: rows[0], newer: rows[1])
    try await page.compare(pair, over: rows[0])

    page.undo.clear()
    #expect(page.store.selectedPair == nil)
    try await page.wait { page.tools.rows.isEmpty }
    page.window.undoManager?.undo()
    try await page.wait { page.store.selectedPair == pair }
    #expect(page.store.comparison == pair)
    #expect(page.store.selectedTransactionId == rows[0])
    #expect(page.store.isDockOpen)
  }

  @Test(arguments: [false, true])
  func `the comparison stays when a row that isn't in it leaves the list`(isDeleted: Bool) async throws {
    let pair = RequestPair(older: UUID(2), newer: UUID(3))
    let page = try await hostedPage(comparing: pair, opened: UUID(1))
    if isDeleted {
      page.undo.delete([UUID(1)])
    } else {
      page.store.send(.binding(.set(\.filter, TrafficFilter(searchText: "api"))))
    }
    try await page.wait { page.tools.listedRows.count == 2 && page.store.selectedTransactionId != UUID(1) }
    #expect(page.store.comparison == pair)
    #expect(page.store.isDockOpen)
    expectNoDifference(page.tools.listSelection.ids, pair.ids)
    #expect(page.store.selectedTransactionId == pair.newer)

    if isDeleted {
      page.window.undoManager?.undo()
      try await page.wait { page.tools.listedRows.count == 3 && page.tools.returningSelection == nil }
      #expect(page.tools.listedRows.count == 3)
      #expect(page.store.comparison == pair)
    }
  }

  @Test(arguments: [UUID(1), UUID(2), UUID(3)])
  func `when one of the two leaves the list, the dock shows the other`(opened: UUID) async throws {
    let page = try await hostedPage(comparing: RequestPair(older: UUID(1), newer: UUID(2)), opened: opened)
    page.store.send(.binding(.set(\.filter, TrafficFilter(searchText: "api"))))
    try await page.wait { page.tools.listedRows.count == 2 && page.store.comparison == nil }
    #expect(page.store.selectedTransactionId == UUID(2))
    #expect(page.store.isDockOpen)
    try await page.wait { page.tools.listSelection.ids.count < 2 }
    expectNoDifference(page.tools.listSelection.ids, [UUID(2)])
  }

  @Test
  func `a list that comes back without them has nothing to compare`() async throws {
    let page = try await Page()
    try await page.click(1)
    try await page.click(2, .command)
    try await page.wait { page.shown == .comparison(1, 2) }
    page.model.showsList = false
    try await page.wait { page.selected.isEmpty }
    page.model.selection.model.synchronize(with: page.rows[1].id)
    page.model.showsList = true
    try await page.wait { page.shown == .detail(1) }
    #expect(page.shown == .detail(1))
    expectNoDifference(page.selected, [1])
  }

  private func hostedPage(comparing pair: RequestPair, opened: UUID) async throws -> HostedPage {
    let page = HostedPage()
    for (row, host) in [(1, "other.example.test"), (2, "api.example.test"), (3, "api.example.test")] {
      page.record(UUID(row), host: host)
      page.answer(UUID(row), statusCode: 200)
    }
    try await page.wait { page.tools.listedRows.count == 3 }
    try await page.compare(pair, over: opened)
    return page
  }
}

@MainActor
private final class Page {
  enum Shown: Equatable {
    case closed
    case detail(Int)
    case comparison(Int, Int)

    @MainActor
    init(_ detail: TrafficDockDetail?) {
      switch detail {
      case nil, .interception: self = .closed
      case let .transaction(row): self = .detail(row.sequenceNumber)
      case let .comparison(older, newer): self = .comparison(older.sequenceNumber, newer.sequenceNumber)
      }
    }
  }

  @MainActor
  @Observable
  final class Model {
    var showsList = true
    let selection: TrafficListSelection = .init()
    @ObservationIgnored var tools: TrafficTools?
    @ObservationIgnored private(set) var history: [Shown] = []

    func shows(_ detail: TrafficDockDetail?) {
      let shown = Shown(detail)
      if shown != history.last {
        history.append(shown)
      }
    }
  }

  let store: StoreOf<TrafficFeature> = .init(initialState: TrafficFeature.State()) {
    TrafficFeature()
  } withDependencies: {
    $0.continuousClock = ContinuousClock()
  }

  let model: Model = .init()
  let rows: [HttpTransaction]
  private let capture: TrafficStore = .init()
  private let keyboard: PageKeyboard = .init()
  private let window: KeyWindow
  private let host: NSView
  private static var clickTime: TimeInterval = 0
  private var pressed: CGPoint = .zero
  private var places: [CGPoint] = []

  init() async throws {
    _ = NSApplication.shared
    rows = (0 ..< 5).map { number in
      let row = HttpTransaction(
        sequenceNumber: number,
        method: "GET",
        url: URL(string: "https://api.example.test/orders/\(number)")!,
        host: "api.example.test",
        requestHeaders: [("Accept", "*/*")],
        requestBody: nil,
        requestSize: 0,
        isHTTPS: true,
        connectionState: .completed,
      )
      row.statusCode = 200
      row.responseHeaders = []
      return row
    }
    rows.forEach(capture.capture)
    host = NSHostingView(rootView: ListAndDock(model: model, rows: rows, store: store)
      .environment(\._accessibilityReduceMotion, true)
      .environment(capture)
      .environment(BreakpointEngine())
      .environment(keyboard))
    window = KeyWindow(
      contentRect: CGRect(x: -20000, y: -30000, width: 1000, height: 700),
      styleMask: [.titled],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.orderFrontRegardless()
    keyboard.window = window
    let setValue = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = NSApplication.shared.perform(setValue, with: true, with: "AXEnhancedUserInterface")
    keyboard.giveToList()
    try await wait {
      places = window.firstResponder === window ? [] : rowPlaces
      return places.count == rows.count
    }
    try #require(places.count == rows.count)
  }

  isolated deinit {
    window.close()
  }

  var shown: Shown {
    Shown(ListAndDock.detail(store, rows: rows))
  }

  var selected: [Int] {
    let ids = model.tools?.listSelection.ids ?? []
    return rows.filter { ids.contains($0.id) }.map(\.sequenceNumber)
  }

  var heads: [String] {
    elements
      .filter { $0.accessibilityIdentifier?()?.hasPrefix("comparedRequest-") == true }
      .sorted { ($0.accessibilityFrame?().minX ?? 0) < ($1.accessibilityFrame?().minX ?? 0) }
      .compactMap { $0.accessibilityLabel?() ?? nil }
  }

  func element(_ identifier: String) -> AnyObject? {
    elements.first { $0.accessibilityIdentifier?() == identifier }
  }

  func isChosen(_ identifier: String) -> Bool {
    element(identifier)?.isAccessibilitySelected?() == true
  }

  var peekComparison: String? {
    element("peekComparison").flatMap(Self.text)
  }

  var showsDialog: Bool {
    LensDialogPresence.takesKeys(in: window)
  }

  var listHasKeyboard: Bool {
    window.firstResponder !== window && !(window.firstResponder is NSTextView)
  }

  var isKeyboardMoving: Bool {
    keyboard.isMoving
  }

  func press(_ identifier: String) async throws {
    try await wait { element(identifier) != nil }
    let button = try #require(element(identifier), "No \(identifier) among \(identifiers) shown \(shown)")
    #expect(button.accessibilityPerformPress?() == true)
  }

  func openSaveAsVariable() async throws {
    try await press("sideBySideRequestSection-headers")
    try await wait { view(SecondaryClickMenuView.self) != nil }
    let item = try #require(view(SecondaryClickMenuView.self)?.items().first { $0.title == "Save as Variable…" })
    let target = try #require(item.target)
    try withDependencies {
      $0.defaultDatabase = try LensDatabase.makeTemporary()
    } operation: {
      _ = target.perform(item.action)
    }
    try await wait { showsDialog }
  }

  func focusBody() async throws {
    try await wait { view(BaseBodyTextView.self) != nil }
    let text = try #require(view(BaseBodyTextView.self))
    #expect(window.makeFirstResponder(text))
  }

  func click(_ row: Int, _ keys: NSEvent.ModifierFlags = []) async throws {
    Self.clickTime = max(Self.clickTime, ProcessInfo.processInfo.systemUptime) + NSEvent.doubleClickInterval + 1
    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
      let event = try #require(NSEvent.mouseEvent(
        with: type,
        location: places[row],
        modifierFlags: keys,
        timestamp: Self.clickTime,
        windowNumber: window.windowNumber,
        context: nil,
        eventNumber: 0,
        clickCount: 1,
        pressure: type == .leftMouseUp ? 0 : 1,
      ))
      NSApp.postEvent(event, atStart: true)
      if let next = NSApp.nextEvent(matching: .any, until: .now + 1, inMode: .default, dequeue: true) {
        NSApp.sendEvent(next)
      }
    }
    try await settle()
  }

  func pressEdge() async throws {
    try await wait { element("dockDragHandle") != nil }
    let frame = try #require(element("dockDragHandle")?.accessibilityFrame?())
    let inWindow = window.convertFromScreen(frame)
    pressed = CGPoint(x: inWindow.midX, y: inWindow.midY)
    try await send(.leftMouseDown, at: pressed)
  }

  func dragEdge(by distance: CGFloat) async throws {
    try await send(.leftMouseDragged, at: CGPoint(x: pressed.x, y: pressed.y + distance))
  }

  func releaseEdge(at distance: CGFloat) async throws {
    try await send(.leftMouseUp, at: CGPoint(x: pressed.x, y: pressed.y + distance))
  }

  func takeEdgeBack() async throws {
    try NSApp.sendEvent(#require(event(.escape, .keyDown)))
    try await settle()
  }

  private func send(_ type: NSEvent.EventType, at point: CGPoint) async throws {
    let event = try #require(NSEvent.mouseEvent(
      with: type,
      location: point,
      modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber,
      context: nil,
      eventNumber: 0,
      clickCount: 1,
      pressure: 1,
    ))
    NSApp.sendEvent(event)
    try await settle()
  }

  func press(_ key: Key) async throws {
    send(key, .keyDown)
    send(key, .keyUp)
    try await settle()
  }

  func arrow(_ type: NSEvent.EventType, _ modifiers: NSEvent.ModifierFlags = [], isRepeat: Bool = false) {
    send(.down, type, modifiers, isRepeat: isRepeat)
    host.layoutSubtreeIfNeeded()
  }

  private func send(
    _ key: Key,
    _ type: NSEvent.EventType,
    _ modifiers: NSEvent.ModifierFlags = [],
    isRepeat: Bool = false,
  ) {
    event(key, type, modifiers, isRepeat: isRepeat).map(window.sendEvent)
  }

  private func event(
    _ key: Key,
    _ type: NSEvent.EventType,
    _ modifiers: NSEvent.ModifierFlags = [],
    isRepeat: Bool = false,
  ) -> NSEvent? {
    NSEvent.keyEvent(
      with: type,
      location: .zero,
      modifierFlags: key.flags.union(modifiers),
      timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber,
      context: nil,
      characters: key.rawValue,
      charactersIgnoringModifiers: key.rawValue,
      isARepeat: isRepeat,
      keyCode: key.code,
    )
  }

  func settle() async throws {
    try await Task.sleep(for: .milliseconds(40))
    host.layoutSubtreeIfNeeded()
  }

  func wait(turns: Int = 150, until condition: () -> Bool) async throws {
    for _ in 0 ..< turns where !condition() {
      try await Task.sleep(for: .milliseconds(20))
      host.layoutSubtreeIfNeeded()
    }
  }

  private func view<V: NSView>(_: V.Type) -> V? {
    func find(in view: NSView) -> V? {
      view as? V ?? view.subviews.lazy.compactMap(find).first
    }
    return find(in: host)
  }

  private var elements: [AnyObject] {
    Self.elements(in: host) { Self.text(of: $0) != "Traffic requests" }
  }

  private var identifiers: [String] {
    elements.compactMap { $0.accessibilityIdentifier?() }.filter { !$0.isEmpty }
  }

  private var rowPlaces: [CGPoint] {
    guard let list = elements.first(where: { Self.text(of: $0) == "Traffic requests" }) else { return [] }
    let texts = Self.elements(in: list)
    return rows.compactMap { row in
      let path = texts.first { Self.text(of: $0)?.hasSuffix(row.url.path()) == true }
      guard let frame = path?.accessibilityFrame?() else { return nil }
      let inWindow = window.convertFromScreen(frame)
      return CGPoint(x: inWindow.midX, y: inWindow.midY)
    }
  }

  private static func elements(
    in root: AnyObject,
    opening isOpened: (AnyObject) -> Bool = { _ in true },
  ) -> [AnyObject] {
    var found = [root]
    guard isOpened(root) else { return found }
    for child in (root.accessibilityChildren?() ?? nil) ?? [] {
      found += elements(in: child as AnyObject, opening: isOpened)
    }
    return found
  }

  private static func text(of element: AnyObject) -> String? {
    (element.accessibilityLabel?() ?? nil) ?? (element as? NSObject)?.value(forKey: "accessibilityValue") as? String
  }
}

private struct ListAndDock: View {
  let model: Page.Model
  let rows: [HttpTransaction]
  let store: StoreOf<TrafficFeature>

  var body: some View {
    let detail = Self.detail(store, rows: rows)
    let _ = model.shows(detail)
    TrafficDockPanel(
      store: store,
      detail: detail,
      spaceTint: .clear,
      onClose: { store.send(.detailDismissed) },
      comparison: { opened, peeked in
        AnyView(Text(verbatim: "\(opened.sequenceNumber) and \(peeked.sequenceNumber)")
          .accessibilityIdentifier("peekComparison"))
      },
    ) {
      ListPage(model: model, rows: rows, store: store)
    }
    .frame(width: 1000, height: 700)
  }

  static func detail(_ store: StoreOf<TrafficFeature>, rows: [HttpTransaction]) -> TrafficDockDetail? {
    func row(_ id: UUID?) -> HttpTransaction? {
      rows.first { $0.id == id }
    }
    guard store.isDockOpen else { return nil }
    if let pair = store.comparison, let older = row(pair.older), let newer = row(pair.newer) {
      return .comparison(older: older, newer: newer)
    }
    return row(store.selectedTransactionId).map { .transaction($0) }
  }
}

private struct ListPage: View {
  let model: Page.Model
  let rows: [HttpTransaction]
  let store: StoreOf<TrafficFeature>
  @Environment(TrafficTools.self) private var tools
  @State private var placement: TrafficListPlacement = .init()
  @State private var ruleDraft: TransactionRuleDraft?

  var body: some View {
    ZStack {
      if model.showsList {
        TrafficListContentView(
          transactions: rows,
          saveSegment: nil,
          totalTransactionCount: rows.count,
          projectionRevision: 0,
          store: store,
          placement: placement,
          listSelection: model.selection,
          ruleDraft: $ruleDraft,
        )
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .onAppear {
      tools.update(rows, capture: rows)
      model.tools = tools
    }
  }
}

private final class KeyWindow: NSWindow {
  override var isKeyWindow: Bool {
    true
  }

  override var canBecomeKey: Bool {
    true
  }
}
