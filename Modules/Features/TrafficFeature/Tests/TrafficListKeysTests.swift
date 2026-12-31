import AppKit
import BreakpointQueueFeature
import ComposableArchitecture
import CustomDump
import SwiftUI
import Testing
import ToastUI
import WorkspaceChromeUI
@testable import ProxyEngine
@testable import TrafficFeature
@testable import TransactionDetailUI

@MainActor
@Suite(.serialized)
struct TrafficListKeysTests {
  @Test
  func `a page that is chosen gives its list the keyboard, and the first arrow takes a row`() async throws {
    let screen = try await Screen()
    defer { screen.close() }
    #expect(screen.store.selectedTransactionId == nil)

    try await screen.press(.down)
    #expect(screen.store.selectedTransactionId == screen.rows[0].id)
    #expect(screen.store.isDockOpen)
    try await screen.press(.down)
    #expect(screen.store.selectedTransactionId == screen.rows[1].id)
  }

  @Test
  func `escape closes the dock and then lets the row go`() async throws {
    let screen = try await Screen()
    defer { screen.close() }
    let row = screen.rows[1].id
    try await screen.open(row)

    try await screen.press(.escape)
    #expect(!screen.store.isDockOpen)
    #expect(screen.store.selectedTransactionId == row)
    try await screen.press(.escape, isRepeat: true)
    #expect(screen.store.selectedTransactionId == row)

    try await screen.press(.escape)
    #expect(screen.store.selectedTransactionId == nil)
    #expect(screen.window.unansweredKeys == 0)
    try await screen.press(.escape)
    #expect(screen.window.unansweredKeys == 1)
  }

  @Test
  func `the arrows go on from the row whose dock was closed`() async throws {
    let screen = try await Screen()
    defer { screen.close() }
    try await screen.open(screen.rows[2].id)
    try await screen.press(.escape)

    try await screen.press(.down)
    #expect(screen.store.selectedTransactionId == screen.rows[3].id)
    #expect(screen.store.isDockOpen)
  }

  @Test(arguments: [Key.return, .enter, .space])
  func `return and space close the dock and open it again`(key: Key) async throws {
    let screen = try await Screen()
    defer { screen.close() }
    try await screen.press(key)
    #expect(!screen.store.isDockOpen)
    #expect(screen.window.unansweredKeys == 1)

    let row = screen.rows[2].id
    try await screen.open(row)
    try await screen.press(key)
    #expect(!screen.store.isDockOpen)
    #expect(screen.store.selectedTransactionId == row)
    try await screen.press(key)
    #expect(screen.store.isDockOpen)
    try await screen.press(key, isRepeat: true)
    #expect(screen.store.isDockOpen)
    #expect(screen.window.unansweredKeys == 1)
    try await screen.press(key, [.shift])
    #expect(screen.store.isDockOpen)
    #expect(screen.window.unansweredKeys == 2)
  }

  @Test
  func `a marker's name takes the keys that are typed in it`() async throws {
    let screen = try await Screen()
    defer { screen.close() }
    let row = screen.rows[2].id
    try await screen.open(row)
    screen.tools.addMarker(startingAt: screen.rows[1], editName: true)
    let name = try await screen.fieldEditor()

    try await screen.press(.a)
    try await screen.press(.space)
    try await screen.press(.a)
    #expect(name.string == "a a")
    #expect(screen.store.isDockOpen)
    for key in [Key.down, .end, .home, .pageDown] {
      try await screen.press(key)
    }
    #expect(screen.store.selectedTransactionId == row)

    try await screen.press(.return)
    #expect(screen.tools.markers.map(\.name) == ["a a"])
    #expect(screen.tools.editingMarkerID == nil)

    screen.tools.editingMarkerID = screen.tools.markers.first?.id
    _ = try await screen.fieldEditor()
    try await screen.press(.a)
    try await screen.press(.escape)
    #expect(screen.tools.markers.map(\.name) == ["a a"])
    #expect(screen.tools.editingMarkerID == nil)
    #expect(screen.store.isDockOpen)
    #expect(screen.store.selectedTransactionId == row)
  }

  @Test
  func `space is left to a marker's name that Tab has reached`() async throws {
    let screen = try await Screen()
    defer { screen.close() }
    try await screen.open(screen.rows[2].id)
    screen.tools.addMarker(startingAt: screen.rows[1])
    try await screen.settle()

    guard try await screen.tabToNextControl() else { return }
    try await screen.press(.space)
    #expect(screen.window.unansweredKeys == 1)
    #expect(screen.store.isDockOpen)
  }

  @Test
  func `copy writes the selected URLs in the list's order, and is off without a selection`() async throws {
    let screen = try await Screen()
    defer { screen.close() }
    #expect(try await screen.copied() == nil)

    try await screen.open(screen.rows[2].id)
    #expect(try await screen.copied() == "https://example.com/2")
    try await screen.press(.up, [.shift])
    try await screen.press(.up, [.shift])
    #expect(try await screen.copied() == "https://example.com/0\nhttps://example.com/1\nhttps://example.com/2")
  }

  @Test
  func `select all leaves the dock on its row, and escape lets go of everything in two steps`() async throws {
    let screen = try await Screen()
    defer { screen.close() }
    let everything = screen.rows.map(\.url.absoluteString).joined(separator: "\n")
    let row = screen.rows[1].id
    try await screen.open(row)

    try await screen.choose(#selector(NSResponder.selectAll(_:)))
    #expect(screen.store.selectedTransactionId == row)
    #expect(screen.store.isDockOpen)
    #expect(try await screen.copied() == everything)

    try await screen.press(.escape)
    #expect(!screen.store.isDockOpen)
    #expect(screen.store.selectedTransactionId == nil)
    #expect(try await screen.copied() == everything)

    try await screen.press(.escape)
    #expect(try await screen.copied() == nil)
    #expect(screen.window.unansweredKeys == 0)
  }

  @Test
  func `without a dock one selected row is the store's, and several are not`() async throws {
    let screen = try await Screen()
    defer { screen.close() }
    try await screen.open(screen.rows[1].id)
    try await screen.press(.escape)

    try await screen.press(.down, [.shift])
    #expect(!screen.store.isDockOpen)
    #expect(screen.store.selectedTransactionId == nil)
    #expect(try await screen.copied() == "https://example.com/1\nhttps://example.com/2")
  }

  @Test
  func `a filter that hides the dock's row lets go of the others as well`() async throws {
    let screen = try await Screen()
    defer { screen.close() }
    try await screen.open(screen.rows[1].id)
    try await screen.press(.down, [.shift])
    #expect(try await screen.copied() != nil)

    try await screen.filter(to: [screen.rows[0], screen.rows[2]])
    #expect(!screen.store.isDockOpen)
    #expect(screen.store.selectedTransactionId == nil)
    #expect(try await screen.copied() == nil)
  }

  @Test
  func `no dock opens for the one row that a filter leaves of several`() async throws {
    let screen = try await Screen()
    defer { screen.close() }
    try await screen.open(screen.rows[1].id)
    try await screen.press(.escape)
    try await screen.press(.down, [.shift])

    try await screen.filter(to: [screen.rows[0], screen.rows[2]])
    #expect(!screen.store.isDockOpen)
    #expect(try await screen.copied() == "https://example.com/2")
    #expect(screen.store.selectedTransactionId == screen.rows[2].id)
    try await screen.press(.return)
    #expect(screen.store.isDockOpen)
  }

  @Test
  func `without motion the last row stays at the list's foot when its dock goes`() async throws {
    let screen = try await Screen(rowCount: 60, dock: .still)
    defer { screen.close() }
    try await screen.press(.down, [.command])
    let docked = try await screen.scrollerAtRest()
    #expect(screen.store.selectedTransactionId == screen.rows.last?.id)
    #expect(screen.store.isDockOpen)
    #expect(docked.offset > 0)
    #expect(docked.distance(to: .last) == 0)

    try await screen.press(.escape)
    let undocked = try await screen.scrollerAtRest()
    #expect(!screen.store.isDockOpen)
    #expect(screen.store.selectedTransactionId == screen.rows.last?.id)
    #expect(undocked.offset > 0)
    #expect(undocked.distance(to: .last) == 0)
  }

  @Test
  func `without motion a row that the dock would cover comes up to its edge`() async throws {
    let screen = try await Screen(rowCount: 60, dock: .still)
    defer { screen.close() }
    try await screen.press(.down, [.command])
    try await screen.press(.escape)
    _ = try await screen.scrollerAtRest()

    try await screen.press(.return)
    #expect(screen.store.isDockOpen)
    #expect(try await screen.scrollerAtRest().distance(to: .last) == 0)

    try await screen.press(.escape)
    _ = try await screen.scrollerAtRest()
    try await screen.select(screen.rows[52].id)
    try await screen.press(.return)
    #expect(try await screen.scrollerAtRest().distance(to: .last) == CGFloat(7 * 25))
  }

  @Test(arguments: [false, true])
  func `the opened row stays in sight while the dock's edge goes up quickly`(isPageBack: Bool) async throws {
    let screen = try await Screen(rowCount: 60, dock: .still)
    defer { screen.close() }
    try await screen.captureRows()
    try await screen.open(screen.rows[0].id)
    _ = try await screen.scrollerAtRest()
    let row = try #require(screen.rowsInSight.last)
    try await screen.open(row)
    if isPageBack {
      try await screen.leavePageAndComeBack()
      #expect(screen.rowsInSight.last == row)
    }

    for share in [0.5, 0.6, 0.7] {
      screen.store.send(.dockResized(fraction: share))
      screen.window.contentView?.layoutSubtreeIfNeeded()
    }
    _ = try await screen.scrollerAtRest()
    #expect(screen.rowsInSight.last == row)
  }

  @Test
  func `an opened row that is asked for again comes back in sight from wherever the list has gone`() async throws {
    let screen = try await Screen(rowCount: 60)
    defer { screen.close() }
    let row = screen.rows[2].id
    try await screen.open(row)
    try await screen.press(.end, [.shift])
    _ = try await screen.scrollerAtRest()
    #expect(!screen.rowsInSight.contains(row))

    screen.tools.jump = .init(id: row)
    _ = try await screen.scrollerAtRest()
    #expect(screen.rowsInSight.contains(row))
    #expect(screen.store.selectedTransactionId == row)
  }

  @Test
  func `a list that had no room for a while still shows the rows it had`() async throws {
    let screen = try await Screen(rowCount: 60, dock: .still)
    defer { screen.close() }
    try await screen.open(screen.rows[2].id)
    _ = try await screen.scrollerAtRest()
    let rows = screen.rowsInSight

    screen.resize(to: 250)
    _ = try await screen.scrollerAtRest()
    screen.resize(to: 700)
    #expect(try await screen.scrollerAtRest().offset == 0)
    expectNoDifference(screen.rowsInSight, rows)
  }

  @Test
  func `a search at the end of the list shows the rows that are left`() async throws {
    let screen = try await Screen(rowCount: 60)
    defer { screen.close() }
    try await screen.press(.down, [.command])
    try await screen.press(.escape)
    _ = try await screen.scrollerAtRest()

    let left = Array(screen.rows.prefix(5))
    try await screen.filter(to: left)
    #expect(try await screen.scrollerAtRest().offset == 0)
    expectNoDifference(screen.rowsInSight, left.map(\.id))
  }

  @Test(arguments: [true, false])
  func `a request that a search had hidden comes back to where it stood`(reducesMotion: Bool) async throws {
    let screen = try await Screen(rowCount: 60, dock: reducesMotion ? .still : .springing)
    defer { screen.close() }
    try await screen.captureRows()
    try await screen.press(.pageDown)
    _ = try await screen.scrollerAtRest()
    let row = try #require(screen.rowsInSight.dropFirst(5).first)
    try await screen.open(row)
    let offset = try await screen.scrollerAtRest().offset
    #expect(offset > 0)

    for left in [5, 0] {
      try await screen.filter(to: Array(screen.rows.prefix(left)))
      #expect(!screen.store.isDockOpen)
      #expect(screen.store.hiddenSelection?.row == row)

      let next = screen.offsetInNextFrame(showing: screen.rows)
      #expect(next == offset)
      let back = try await screen.scrollerAtRest().offset
      #expect(back == offset)
      #expect(screen.store.isDockOpen)
      #expect(screen.store.selectedTransactionId == row)

      try await screen.press(.escape)
      #expect(!screen.store.isDockOpen)
      let closed = try await screen.scrollerAtRest().offset
      #expect(closed == offset)
      try await screen.open(row)
    }
  }

  @Test(arguments: [Key.up, .home])
  func `a key that goes back to the open one of several rows lets go of the hidden ones too`(key: Key) async throws {
    let screen = try await Screen(rowCount: 6)
    defer { screen.close() }
    try await screen.captureRows()
    try await screen.open(screen.rows[0].id)
    for _ in 1 ... 3 {
      try await screen.press(.down, [.shift])
    }
    try await screen.filter(to: screen.rows.filter { $0.id != screen.rows[3].id })
    #expect(try await screen.copied() == "https://example.com/0\nhttps://example.com/1\nhttps://example.com/2")

    try await screen.press(key)
    #expect(try await screen.copied() == "https://example.com/0")
    try await screen.filter(to: screen.rows)
    #expect(try await screen.copied() == "https://example.com/0")
    #expect(screen.store.isDockOpen)
  }

  @Test
  func `after a search in the middle of the list the first arrow takes the first row in sight`() async throws {
    let screen = try await Screen(rowCount: 60)
    defer { screen.close() }
    try await screen.press(.pageDown)
    _ = try await screen.scrollerAtRest()

    try await screen.filter(to: screen.rows.enumerated().filter { !$0.offset.isMultiple(of: 3) }.map(\.element))
    #expect(try await screen.scrollerAtRest().offset > 0)
    let first = try #require(screen.firstRow)
    try await screen.press(.down)
    #expect(screen.store.selectedTransactionId == first)
    #expect(first != screen.rows[1].id)
  }

  @Test(arguments: [Key.delete, .forwardDelete])
  func `delete removes the selected request without a question, and offers to undo it`(key: Key) async throws {
    let screen = try await Screen()
    defer { screen.close() }
    try await screen.captureRows()
    try await screen.open(screen.rows[1].id)

    try await screen.press(key)
    expectNoDifference(screen.captured, [0, 2, 3])
    #expect(screen.toast?.message == "Deleted 1 request")
    #expect(screen.toast?.actionTitle == "Undo")

    try await screen.showCaptured()
    #expect(!screen.store.isDockOpen)
    #expect(screen.store.selectedTransactionId == nil)
    #expect(try await screen.copied() == nil)
  }

  @Test(arguments: zip([Key.up, .down], [1, 4]))
  func `after a delete the arrows go on from where the rows were`(key: Key, next: Int) async throws {
    let screen = try await Screen(rowCount: 6)
    defer { screen.close() }
    try await screen.captureRows()
    try await screen.open(screen.rows[2].id)
    try await screen.press(.down, [.shift])
    try await screen.press(.delete)
    expectNoDifference(screen.captured, [0, 1, 4, 5])
    #expect(screen.toast?.message == "Deleted 2 requests")

    try await screen.showCaptured()
    #expect(try await screen.copied() == nil)
    try await screen.press(key)
    #expect(screen.store.selectedTransactionId == screen.rows[next].id)
    #expect(screen.store.isDockOpen)
  }

  @Test
  func `an arrow that comes before the list has let go of the rows takes none of them`() async throws {
    let screen = try await Screen()
    defer { screen.close() }
    try await screen.captureRows()
    try await screen.select(screen.rows[2].id)
    try await screen.press(.up, [.shift])
    #expect(!screen.store.isDockOpen)
    try await screen.press(.delete)
    expectNoDifference(screen.captured, [0, 3])

    try await screen.press(.down)
    #expect(screen.store.selectedTransactionId == screen.rows[3].id)
  }

  @Test
  func `after the last row was deleted, down takes the one that is last now`() async throws {
    let screen = try await Screen()
    defer { screen.close() }
    try await screen.captureRows()
    try await screen.open(screen.rows[3].id)
    try await screen.press(.delete)
    try await screen.showCaptured()

    try await screen.press(.down)
    #expect(screen.store.selectedTransactionId == screen.rows[2].id)
  }

  @Test
  func `a key held down deletes nothing more`() async throws {
    let screen = try await Screen()
    defer { screen.close() }
    try await screen.captureRows()
    try await screen.open(screen.rows[1].id)

    try await screen.press(.delete, isRepeat: true)
    expectNoDifference(screen.captured, [0, 1, 2, 3])
    #expect(screen.toast == nil)
    try await screen.press(.delete)
    expectNoDifference(screen.captured, [0, 2, 3])

    try await screen.showCaptured()
    try await screen.press(.delete, isRepeat: true)
    expectNoDifference(screen.captured, [0, 2, 3])
    #expect(screen.window.unansweredKeys == 0)
  }

  @Test
  func `Edit › Delete does the same, and is off without a selection and under Peek and the queue`() async throws {
    let screen = try await Screen()
    defer { screen.close() }
    let delete = #selector(NSText.delete(_:))
    try await screen.captureRows()
    #expect(try await !screen.choose(delete))

    try await screen.open(screen.rows[1].id)
    screen.peek.present(screen.rows[0], at: nil)
    try await screen.settle()
    #expect(try await !screen.choose(delete))
    screen.peek.clear()
    screen.store.send(.queue(.openRequested(orderedIds: [UUID()])))
    try await screen.settle()
    #expect(try await !screen.choose(delete))
    expectNoDifference(screen.captured, [0, 1, 2, 3])

    screen.store.send(.queue(.dismissed))
    try await screen.settle()
    #expect(try await screen.choose(delete))
    expectNoDifference(screen.captured, [0, 2, 3])
  }

  @Test
  func `a marker's name keeps delete for its own text`() async throws {
    let screen = try await Screen()
    defer { screen.close() }
    try await screen.captureRows()
    try await screen.open(screen.rows[2].id)
    screen.tools.addMarker(startingAt: screen.rows[1], editName: true)
    let name = try await screen.fieldEditor()

    try await screen.press(.a)
    try await screen.press(.a)
    try await screen.press(.delete)
    #expect(name.string == "a")
    try await screen.press(.delete, isRepeat: true)
    #expect(name.string.isEmpty)
    expectNoDifference(screen.captured, [0, 1, 2, 3])
    #expect(screen.store.selectedTransactionId == screen.rows[2].id)
  }

  @Test
  func `delete is the list's again when the marker being named goes out of it`() async throws {
    let screen = try await Screen()
    defer { screen.close() }
    try await screen.captureRows()
    try await screen.open(screen.rows[2].id)
    screen.tools.addMarker(startingAt: screen.rows[1], editName: true)
    _ = try await screen.fieldEditor()
    try await screen.press(.a)

    screen.store.send(.sortChosen(.host, ascending: true))
    try await screen.settle()
    #expect(screen.tools.editingMarkerID == nil)
    #expect(screen.tools.markers.first?.name == "a")
  }

  @Test(arguments: [20, 60])
  func `the dock lies over the list, which keeps its size and the width of its rows`(rowCount: Int) async throws {
    let scrollBars = AlwaysVisibleScrollBars()
    defer { scrollBars.restore() }
    let screen = try await Screen(rowCount: rowCount, dock: .springing)
    defer { screen.close() }
    let list = try #require(await screen.scrollerAtRest().scrollView)
    let frame = list.frame
    let rowsWidth = list.contentView.bounds.width
    #expect(rowsWidth < frame.width)

    try await screen.open(screen.rows[2].id)
    _ = try await screen.scrollerAtRest()
    #expect(list.contentInsets.bottom > 0)
    expectNoDifference(list.frame, frame)
    expectNoDifference(list.contentView.bounds.width, rowsWidth)
    #expect(screen.rowsInSight.count == 15)

    try await screen.press(.end)
    let scroller = try await screen.scrollerAtRest()
    #expect(screen.store.selectedTransactionId == screen.rows.last?.id)
    #expect(screen.rowsInSight.last == screen.rows.last?.id)
    #expect(scroller.distance(to: .last) == 0)

    screen.store.send(.detailDismissed)
    _ = try await screen.scrollerAtRest()
    expectNoDifference(list.frame, frame)
    expectNoDifference(list.contentView.bounds.width, rowsWidth)
  }
}

@MainActor
private struct AlwaysVisibleScrollBars {
  private let method = class_getClassMethod(NSScroller.self, #selector(getter: NSScroller.preferredScrollerStyle))!
  private let original: IMP

  init() {
    let always: @convention(block) (AnyObject) -> Int = { _ in NSScroller.Style.legacy.rawValue }
    original = method_setImplementation(method, imp_implementationWithBlock(always))
  }

  func restore() {
    method_setImplementation(method, original)
  }
}

enum Key: String {
  case a
  case delete = "\u{7F}"
  case down = "\u{F701}"
  case end = "\u{F72B}"
  case enter = "\u{3}"
  case escape = "\u{1B}"
  case forwardDelete = "\u{F728}"
  case home = "\u{F729}"
  case pageDown = "\u{F72D}"
  case `return` = "\r"
  case space = " "
  case up = "\u{F700}"

  var code: UInt16 {
    switch self {
    case .a: 0
    case .delete: 51
    case .down: 125
    case .end: 119
    case .enter: 76
    case .escape: 53
    case .forwardDelete: 117
    case .home: 115
    case .pageDown: 121
    case .return: 36
    case .space: 49
    case .up: 126
    }
  }

  var flags: NSEvent.ModifierFlags {
    switch self {
    case .down, .up: [.function, .numericPad]
    case .enter: .numericPad
    case .end, .forwardDelete, .home, .pageDown: .function
    case .a, .delete, .escape, .return, .space: []
    }
  }
}

private struct ListScreen: View {
  @Observable
  final class Listing {
    private(set) var rows: [HttpTransaction]
    private(set) var revision = 0
    @ObservationIgnored var placement: TrafficListPlacement?
    @ObservationIgnored var rowsChanged: () -> Void = {
    }

    init(_ rows: [HttpTransaction]) {
      self.rows = rows
    }

    @ObservationIgnored var pageTurned: (TrafficPlace?) -> Void = { _ in
    }

    @ObservationIgnored var currentPlace: () -> TrafficPlace? = { nil }

    func show(_ rows: [HttpTransaction]) {
      self.rows = rows
      revision += 1
      rowsChanged()
    }

    func turnPage(to rows: [HttpTransaction], at place: TrafficPlace?) {
      self.rows = rows
      revision += 1
      pageTurned(place)
    }
  }

  let listing: Listing
  let store: StoreOf<TrafficFeature>
  @Environment(TrafficListPlacement.self) private var dockPlacement: TrafficListPlacement?
  @Environment(TrafficStore.self) private var capture
  @State private var placement: TrafficListPlacement = .init()
  @State private var ruleDraft: TransactionRuleDraft?
  @State private var selection: TrafficListSelection = .init()

  var body: some View {
    VStack(spacing: 0) {
      if listing.rows.isEmpty {
        Color.clear
      } else {
        TrafficListEntrance {
          TrafficListContentView(
            transactions: listing.rows,
            saveSegment: nil,
            totalTransactionCount: listing.rows.count,
            projectionRevision: listing.revision,
            store: store,
            placement: dockPlacement ?? placement,
            listSelection: selection,
            ruleDraft: $ruleDraft,
          )
        }
      }
    }
    .onAppear {
      listing.placement = dockPlacement ?? placement
      listing.rowsChanged = { keeper.rowsChanged(to: listing.rows) }
      listing.pageTurned = { keeper.pageTurned(to: listing.rows, place: $0) }
      listing.currentPlace = { keeper.place(in: listing.rows) }
    }
  }

  private var keeper: TrafficSelectionKeeper {
    TrafficSelectionKeeper(
      store: store,
      capture: capture,
      placement: dockPlacement ?? placement,
      list: selection,
      latest: listing.rows.count,
    )
  }
}

private struct DockScreen: View {
  let listing: ListScreen.Listing
  let store: StoreOf<TrafficFeature>
  let reducesMotion: Bool

  var body: some View {
    TrafficDockPanel(store: store, detail: detail, spaceTint: .clear, onClose: {
    }) {
      ListScreen(listing: listing, store: store)
    }
    .environment(\._accessibilityReduceMotion, reducesMotion)
  }

  private var detail: TrafficDockDetail? {
    guard store.isDockOpen else { return nil }
    return listing.rows.first { $0.id == store.selectedTransactionId }.map { .transaction($0) }
  }
}

@MainActor
private final class Screen {
  enum Dock {
    case none
    case springing
    case still
  }

  let store: StoreOf<TrafficFeature> = .init(initialState: TrafficFeature.State()) { TrafficFeature() }
  let tools: TrafficTools = .init()
  let peek: TrafficPeek = .init()
  let rows: [HttpTransaction]
  let window: FrontWindow
  private let capture: TrafficStore = .init()
  private let toasts: ToastCenter = .init()
  private let undo: TrafficUndo
  private let listing: ListScreen.Listing
  private let keyboard: PageKeyboard = .init()
  private let pasteboard: NSPasteboard = .withUniqueName()

  init(rowCount: Int = 4, dock: Dock = .none) async throws {
    _ = NSApplication.shared
    rows = (0 ..< rowCount).map { number in
      HttpTransaction(
        sequenceNumber: number,
        method: "GET",
        url: URL(string: "https://example.com/\(number)")!,
        host: "example.com",
        requestHeaders: [],
        requestBody: nil,
        requestSize: 0,
        isHTTPS: true,
      )
    }
    listing = ListScreen.Listing(rows)
    tools.update(rows, capture: rows)
    undo = TrafficUndo(capture: capture, store: store, core: TrafficUndo.Core(capture), toasts: toasts)
    window = FrontWindow(
      contentRect: NSRect(x: -4000, y: -4000, width: 900, height: dock == .none ? 400 : 700),
      styleMask: [.titled],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: page(with: dock)
      .environment(capture)
      .environment(BreakpointEngine())
      .environment(tools)
      .environment(peek)
      .environment(undo)
      .environment(keyboard))
    window.orderFrontRegardless()
    keyboard.window = window
    keyboard.giveToList()
    for _ in 0 ..< 100 where window.firstResponder === window {
      try await Task.sleep(for: .milliseconds(20))
    }
    try #require(window.firstResponder !== window)
    try await settle()
  }

  @ViewBuilder
  private func page(with dock: Dock) -> some View {
    switch dock {
    case .none: ListScreen(listing: listing, store: store)
    case .springing: DockScreen(listing: listing, store: store, reducesMotion: false)
    case .still: DockScreen(listing: listing, store: store, reducesMotion: true)
    }
  }

  func close() {
    window.close()
    pasteboard.releaseGlobally()
  }

  func resize(to height: CGFloat) {
    window.setContentSize(NSSize(width: 900, height: height))
    window.contentView?.layoutSubtreeIfNeeded()
  }

  var rowsInSight: [UUID] {
    let inSight = listing.placement?.fullyVisible ?? []
    return listing.rows.map(\.id).filter(inSight.contains)
  }

  var firstRow: UUID? {
    listing.placement?.scroller.indexAtTop(ofRows: listing.rows.count).map { listing.rows[$0].id }
  }

  func scrollerAtRest() async throws -> TrafficListScroller {
    let scroller = try #require(window.contentView.flatMap(Self.scroller))
    for _ in 0 ..< 100 where listing.placement?.openedRow != (store.isDockOpen ? store.selectedTransactionId : nil) {
      try await Task.sleep(for: .milliseconds(20))
    }
    var offset = scroller.offset
    var isMoving = true
    for _ in 0 ..< 20 where isMoving {
      try await Task.sleep(for: .milliseconds(250))
      isMoving = scroller.offset != offset
      offset = scroller.offset
    }
    return scroller
  }

  private static func scroller(in view: NSView) -> TrafficListScroller? {
    (view as? TrafficListScrollerAnchor.AnchorView)?.scroller ?? view.subviews.lazy.compactMap(scroller).first
  }

  func fieldEditor() async throws -> NSTextView {
    for _ in 0 ..< 100 where !(window.firstResponder is NSTextView) {
      try await Task.sleep(for: .milliseconds(20))
    }
    return try #require(window.firstResponder as? NSTextView)
  }

  func tabToNextControl() async throws -> Bool {
    let holder = window.firstResponder
    window.letsTabReachControls = true
    window.selectNextKeyView(nil)
    try await settle()
    return window.firstResponder !== holder
  }

  func settle() async throws {
    try await Task.sleep(for: .milliseconds(60))
  }

  func open(_ row: UUID) async throws {
    store.send(.selectionChanged(row))
    try await settle()
  }

  func select(_ row: UUID) async throws {
    store.send(.selectedWithoutOpening(row))
    for _ in 0 ..< 100 where listing.placement?.place(of: row) == nil {
      try await Task.sleep(for: .milliseconds(20))
    }
    try await settle()
  }

  func captureRows() async throws {
    for row in rows {
      capture.recordNewRequest(
        id: row.id,
        method: row.method,
        url: row.url,
        host: row.host,
        headers: [],
        body: nil,
        isHTTPS: row.isHTTPS,
        requestSentTime: Date(),
      )
    }
    for _ in 0 ..< 500 where capture.transactions.count < rows.count {
      try await Task.sleep(for: .milliseconds(20))
    }
    try #require(capture.transactions.count == rows.count)
  }

  var captured: [Int] {
    rows.filter { capture.transaction(byId: $0.id) != nil }.map(\.sequenceNumber)
  }

  func showCaptured() async throws {
    try await filter(to: rows.filter { capture.transaction(byId: $0.id) != nil })
  }

  var toast: Toast? {
    toasts.queue.toasts.last
  }

  func filter(to rows: [HttpTransaction]) async throws {
    listing.placement?.rowsWillChange(from: listing.rows.count, to: rows.count)
    listing.show(rows)
    try await settle()
  }

  func leavePageAndComeBack() async throws {
    let place = try #require(listing.currentPlace())
    listing.turnPage(to: Array(rows.prefix(3)), at: nil)
    try await settle()
    #expect(!store.isDockOpen)
    listing.turnPage(to: rows, at: place)
    _ = try await scrollerAtRest()
  }

  func offsetInNextFrame(showing rows: [HttpTransaction]) -> CGFloat? {
    listing.placement?.rowsWillChange(from: listing.rows.count, to: rows.count)
    listing.show(rows)
    window.contentView?.layoutSubtreeIfNeeded()
    return window.contentView.flatMap(Self.scroller)?.offset
  }

  func copied() async throws -> String? {
    let general = TransactionCopyService.pasteboard
    TransactionCopyService.pasteboard = pasteboard
    defer { TransactionCopyService.pasteboard = general }
    return try await choose(#selector(NSText.copy(_:))) ? pasteboard.string(forType: .string) : nil
  }

  @discardableResult
  func choose(_ command: Selector) async throws -> Bool {
    try releaseMouse()
    let item = NSMenuItem(title: "", action: command, keyEquivalent: "")
    var responder = window.firstResponder
    while let next = responder {
      let target = next.supplementalTarget(forAction: command, sender: item) as? NSObject
      if let target = target ?? (next.responds(to: command) ? next : nil) {
        guard (target as? any NSUserInterfaceValidations)?.validateUserInterfaceItem(item) != false else { return false }
        target.perform(command, with: item)
        try await settle()
        return true
      }
      responder = next.nextResponder
    }
    return false
  }

  private func releaseMouse() throws {
    let event = try #require(NSEvent.mouseEvent(
      with: .leftMouseUp,
      location: .zero,
      modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber,
      context: nil,
      eventNumber: 0,
      clickCount: 1,
      pressure: 0,
    ))
    NSApp.postEvent(event, atStart: true)
    _ = NSApp.nextEvent(matching: .leftMouseUp, until: .now + 1, inMode: .default, dequeue: true)
  }

  func press(_ key: Key, _ modifiers: NSEvent.ModifierFlags = [], isRepeat: Bool = false) async throws {
    let event = try #require(NSEvent.keyEvent(
      with: .keyDown,
      location: .zero,
      modifierFlags: key.flags.union(modifiers),
      timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber,
      context: nil,
      characters: key.rawValue,
      charactersIgnoringModifiers: key.rawValue,
      isARepeat: isRepeat,
      keyCode: key.code,
    ))
    NSApp.postEvent(event, atStart: true)
    let next = NSApp.nextEvent(matching: .keyDown, until: .now + 1, inMode: .default, dequeue: true)
    try window.sendEvent(#require(next))
    try await settle()
  }
}

private final class FrontWindow: NSWindow {
  private(set) var unansweredKeys = 0
  var letsTabReachControls = false

  override var isKeyWindow: Bool {
    true
  }

  override var canBecomeKey: Bool {
    true
  }

  @objc(_allowsAnyValidResponder)
  func allowsAnyValidResponder() -> Bool {
    letsTabReachControls
  }

  override func keyDown(with _: NSEvent) {
    unansweredKeys += 1
  }
}
