import AppFeature
import AppKit
import ComposableArchitecture
import CustomDump
import LensCoreKit
import LensDatabase
import LensFoundation
import LensPersistence
import SessionsFeature
import SQLiteData
import SwiftUI
import Testing
import ThemeUI
import TrafficFeature
import WorkspaceChromeUI
@testable import Lens
@testable import ProxyEngine

@MainActor
@Suite(.serialized)
struct OpenedSessionTests {
  private static let hosts = ["a.example", "b.example", "c.example", "c.example"]

  @Test
  func `a request that a search hides is selected and open again once it is listed`() async throws {
    let page = try await Page(hosts: Self.hosts)
    let row = try page.row(on: "a.example")
    page.traffic(.selectionChanged(row))
    try await page.settle()

    page.reading.filter.searchText = "b.example"
    try await page.settle()
    #expect(page.table?.selectedRowIndexes.isEmpty == true)
    #expect(page.state.selectedTransactionId == nil)
    #expect(!page.state.isDockOpen)

    page.reading.filter.searchText = ""
    try await page.settle()
    #expect(page.state.selectedTransactionId == row)
    #expect(page.state.isDockOpen)
    #expect(page.state.hiddenSelection == nil)
  }

  @Test
  func `a request chosen since keeps the hidden one from coming back`() async throws {
    let page = try await Page(hosts: Self.hosts)
    try page.traffic(.selectionChanged(page.row(on: "a.example")))
    page.reading.filter.searchText = "b.example"
    try await page.settle()
    try page.traffic(.selectionChanged(page.row(on: "b.example")))
    try await page.settle()

    page.reading.filter.searchText = ""
    try await page.settle()
    #expect(try page.state.selectedTransactionId == page.row(on: "b.example"))
  }

  @Test
  func `several rows clear with the one in the dock, and come back with it`() async throws {
    let page = try await Page(hosts: Self.hosts)
    try page.select([3])
    try await page.settle()
    try page.select([0, 1, 3])
    try await page.settle()
    let opened = try page.row(on: "a.example")
    #expect(page.state.selectedTransactionId == opened)

    page.reading.filter.searchText = "c.example"
    try await page.settle()
    #expect(page.table?.selectedRowIndexes.isEmpty == true)
    #expect(!page.state.isDockOpen)

    page.reading.filter.searchText = ""
    try await page.settle()
    #expect(page.table?.selectedRowIndexes == [0, 1, 3])
    #expect(page.state.selectedTransactionId == opened)
    #expect(page.state.isDockOpen)
  }

  @Test
  func `several rows that a search hid have their bodies after Back`() async throws {
    let page = try await Page(hosts: Self.hosts)
    try page.select([3])
    try await page.settle()
    try page.select([0, 1, 3])
    page.reading.filter.searchText = "c.example"
    try await page.settle()
    page.appState.selectedSidebarSection = .allTraffic
    page.appState.goBack()
    try await page.settle()

    page.reading.filter.searchText = ""
    try await page.settle()
    let opened = try #require(page.state.selectedTransactionId)
    #expect(try opened == page.row(on: "a.example"))
    #expect(page.appState.captureRunLibrary.snapshotTransaction(byId: opened)?.requestBody == Page.body)
  }

  @Test
  func `a search or a scope says how many of the requests it leaves`() async throws {
    let page = try await Page(hosts: Self.hosts, connections: ["gateway.example"])
    #expect(!page.texts.contains { $0.contains(" / ") })
    page.reading.filter.searchText = "c.example"
    try await page.settle()
    #expect(page.texts.contains("· 2 / 4 requests"))
  }

  @Test
  func `a search that leaves one of several rows opens no dock`() async throws {
    let page = try await Page(hosts: Self.hosts)
    try page.select([3])
    try await page.settle()
    page.appState.dismissDetail()
    try page.select([2, 3])
    try await page.settle()
    #expect(!page.state.isDockOpen)

    page.reading.filter.searchText = "b.example"
    try await page.settle()
    #expect(page.table?.selectedRowIndexes == [0])
    #expect(try page.state.selectedTransactionId == page.row(on: "b.example"))
    #expect(!page.state.isDockOpen)
  }

  @Test
  func `Repeat has nothing to work on while several rows are selected and none is open`() async throws {
    let page = try await Page(hosts: Self.hosts)
    try page.select([3])
    try await page.settle()
    try page.select([0, 3])
    try await page.settle()
    let opened = try page.row(on: "a.example")
    #expect(page.appState.repeatableTransaction?.id == opened)

    page.appState.dismissDetail()
    try await page.settle()
    #expect(page.appState.repeatableTransaction == nil)

    try page.select([2])
    try await page.settle()
    #expect(try page.appState.repeatableTransaction?.id == page.row(on: "b.example"))
  }

  @Test
  func `Show First Call clears the search that hides it`() async throws {
    let page = try await Page(hosts: Self.hosts)
    page.reading.filter.searchText = "b.example"
    try await page.settle()

    let first = try page.row(on: "a.example")
    page.traffic(.selectionChanged(first))
    try await page.settle()
    #expect(page.reading.filter == TrafficFilter())
    #expect(page.table?.selectedRowIndexes == [3])
    #expect(page.state.selectedTransactionId == first)
  }

  @Test
  func `Return in the search field goes to the first row`() async throws {
    let page = try await Page(hosts: Self.hosts)

    #expect(page.appState.pageKeyboard.enterList())
    try await page.settle()
    #expect(page.table?.selectedRowIndexes == [0])
    #expect(page.state.isDockOpen)
  }

  @Test
  func `a search that only finds folded connections says that nothing matches`() async throws {
    let page = try await Page(hosts: ["a.example"], connections: ["gateway.example"])
    page.reading.filter.searchText = "gateway"
    try await page.settle()
    #expect(page.table == nil)
    #expect(page.texts.contains("No Matching Results"))
    #expect(!page.texts.contains("No Inspected Requests"))

    let connections = try await Page(hosts: [], connections: ["gateway.example"])
    #expect(connections.texts.contains("No Inspected Requests"))
  }

  @Test
  func `in a narrow window the rows fold and nothing is cut off`() async throws {
    let page = try await Page(hosts: Self.hosts, width: 594)
    let table = try #require(page.table)
    #expect(table.convert(table.bounds, to: nil).maxX <= 594)
    #expect(table.rect(ofRow: 0).height > 30)

    let wide = try await Page(hosts: Self.hosts)
    #expect(try #require(wide.table).rect(ofRow: 0).height < 30)
  }

  @Test
  func `the list gets the keyboard on the way back, and from the search field as a session opens`() async throws {
    let page = try await Page(hosts: Self.hosts)
    let keyboard = page.appState.pageKeyboard
    #expect(!keyboard.isMoving)

    page.appState.showSessionList()
    #expect(keyboard.isMoving)
    try await page.keyboardSettled()

    keyboard.focusSearch()
    try await page.keyboardSettled()
    #expect(!keyboard.isMoving)
    try page.appState.openSession(#require(page.run))
    #expect(keyboard.isMoving)
  }
}

@MainActor
private final class Page {
  static let body: Data = .init("order".utf8)

  let appState: AppState
  let run: CaptureRunSummary?
  private let window: NSWindow
  private let host: NSView

  init(hosts: [String], connections: [String] = [], width: CGFloat = 1100) async throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    appState = withDependencies { $0.defaultDatabase = database } operation: { AppState(persistence: persistence) }
    let requests = hosts.map { ($0, "GET") } + connections.map { ($0, "CONNECT") }
    run = try appState.captureRunLibrary.saveCapture(
      metadata: CaptureMetadata(name: "Session"),
      transactions: requests.enumerated().map { try Self.transaction($0.offset, host: $0.element.0, method: $0.element.1) },
      spaceId: appState.activeSpaceId,
    )
    let space = SessionSpace(name: "Default", access: .personal)
    appState.appStore.send(.sessions(.spacesChanged([appState.activeSpaceId: space])))
    try appState.appStore.send(.sessions(.libraryLoaded(SessionsRequest.Value(runs: [#require(run)]))))
    appState.selectedSidebarSection = .sessions
    try appState.captureRunLibrary.openRun(#require(run))

    let size = CGSize(width: width, height: 500)
    host = try NSHostingView(
      rootView: SessionsScreen()
        .environment(appState)
        .environment(appState.trafficMirror)
        .environment(appState.pageKeyboard)
        .environment(ThemeManager())
        .defaultAppStorage(#require(UserDefaults(suiteName: "OpenedSessionTests")))
        .frame(width: size.width, height: size.height)
    )
    window = NSWindow(
      contentRect: CGRect(origin: CGPoint(x: -20000, y: -24000), size: size),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentView = host
    appState.pageKeyboard.window = window
    window.orderFrontRegardless()
    let setValue = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = NSApplication.shared.perform(setValue, with: true, with: "AXEnhancedUserInterface")
    try await settle()
  }

  isolated deinit {
    window.close()
  }

  func settle() async throws {
    for _ in 0 ..< 15 {
      host.layoutSubtreeIfNeeded()
      try await Task.sleep(for: .milliseconds(20))
    }
  }

  func keyboardSettled() async throws {
    for _ in 0 ..< 10 where appState.pageKeyboard.isMoving {
      try await settle()
    }
  }

  var state: TrafficFeature.State {
    appState.appStore.traffic
  }

  var reading: SessionReading {
    appState.captureRunLibrary.reading
  }

  func traffic(_ action: TrafficFeature.Action) {
    appState.appStore.send(.traffic(action))
  }

  func row(on host: String) throws -> UUID {
    try #require(appState.captureRunLibrary.snapshotTransactions.first { $0.host == host }).id
  }

  var table: NSTableView? {
    Self.table(in: host)
  }

  func select(_ rows: IndexSet) throws {
    try #require(table).selectRowIndexes(rows, byExtendingSelection: false)
  }

  var texts: [String] {
    Self.texts(in: host)
  }

  private static func table(in view: NSView) -> NSTableView? {
    view as? NSTableView ?? view.subviews.lazy.compactMap { table(in: $0) }.first
  }

  private static func texts(in element: AnyObject) -> [String] {
    let key = "accessibilityValue"
    let object = (element as? NSObject).flatMap { $0.responds(to: NSSelectorFromString(key)) ? $0 : nil }
    let value = object?.value(forKey: key) as? String
    return [value ?? element.accessibilityLabel?() ?? nil].compactMap(\.self)
      + ((element.accessibilityChildren?() ?? nil) ?? []).flatMap { texts(in: $0 as AnyObject) }
  }

  private static func transaction(_ number: Int, host: String, method: String) throws -> HttpTransaction {
    try HttpTransaction(
      sequenceNumber: number,
      startTime: Date(timeIntervalSince1970: 1_800_000_000 + Double(number)),
      method: method,
      url: #require(URL(string: "https://\(host)/orders/\(number)")),
      host: host,
      requestHeaders: [],
      requestBody: body,
      requestSize: body.count,
      isHTTPS: true,
      connectionState: .completed,
      clientAddress: "127.0.0.1",
    )
  }
}
