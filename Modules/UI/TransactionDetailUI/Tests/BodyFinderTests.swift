import AppKit
import SwiftUI
import Testing
@testable import ProxyEngine
@testable import TransactionDetailUI

struct BodyFindStateTests {
  private let request: BodyFindState = .init(half: .request)
  private let response: BodyFindState = .init(half: .response)

  @Test
  func `find looks in the half with the keyboard, else in the response`() {
    #expect(BodyFindState.toSearch(among: [request, response]) == 1)
    #expect(BodyFindState.toSearch(among: [response, request]) == 0)
    #expect(BodyFindState.toSearch(among: [typed(request), response]) == 0)
    #expect(BodyFindState.toSearch(among: [request, typed(response)]) == 1)
  }

  @Test
  func `with no body in the response, find looks in the request`() {
    #expect(BodyFindState.toSearch(among: [request]) == 0)
    #expect(BodyFindState.toSearch(among: []) == nil)
  }

  @Test
  func `find next goes on where the keyboard, an open bar or a match is`() {
    #expect(BodyFindState.toStep(among: [stepping(request), stepping(response)]) == 1)
    #expect(BodyFindState.toStep(among: [stepping(typed(request)), stepping(response)]) == 0)
    #expect(BodyFindState.toStep(among: [stepping(searching(request)), stepping(response)]) == 0)
    #expect(BodyFindState.toStep(among: [typed(request), stepping(response)]) == 1)
    #expect(BodyFindState.toStep(among: [stepping(request), response]) == 0)
    #expect(BodyFindState.toStep(among: [request, response]) == nil)
  }

  private func typed(_ state: BodyFindState) -> BodyFindState {
    var state = state
    state.hasKeyboard = true
    return state
  }

  private func searching(_ state: BodyFindState) -> BodyFindState {
    var state = state
    state.isFindBarOpen = true
    return state
  }

  private func stepping(_ state: BodyFindState) -> BodyFindState {
    var state = state
    state.canStep = true
    return state
  }
}

@MainActor
@Suite(.serialized)
struct BodyFinderTests {
  @Test
  func `find opens the response's bar, wherever the keyboard is outside the bodies`() async throws {
    let screen = try await Screen()
    defer { screen.window.close() }
    screen.window.makeFirstResponder(nil)
    #expect(screen.finder.canFind)
    #expect(!screen.finder.canStep)

    screen.finder.find()
    screen.layout()
    #expect(try screen.response.isFindBarOpen)
    #expect(try !screen.request.isFindBarOpen)
    try await screen.until { screen.finder.canStep }
  }

  @Test
  func `find opens the bar of the half that has the keyboard`() async throws {
    let screen = try await Screen()
    defer { screen.window.close() }
    try screen.window.makeFirstResponder(screen.request)

    screen.finder.find()
    screen.layout()
    #expect(try screen.request.isFindBarOpen)
    #expect(try !screen.response.isFindBarOpen)
  }

  @Test
  func `find next goes through the filter's matches and leaves the keyboard in the list`() async throws {
    let screen = try await Screen(terms: [BodySearchTerm(kind: .contains, value: "price")])
    defer { screen.window.close() }
    let list = screen.focusList()
    try await screen.until { screen.finder.canStep }
    let navigator = try #require(screen.response.matchNavigator)
    #expect(navigator.count == 3)
    #expect(navigator.current == 0)

    screen.finder.findNext()
    #expect(navigator.current == 1)
    screen.finder.findPrevious()
    screen.finder.findPrevious()
    #expect(navigator.current == 2)
    #expect(screen.window.firstResponder === list)
  }

  @Test
  func `find next goes on after the bar closed, until another endpoint's body is on show`() async throws {
    let screen = try await Screen()
    defer { screen.window.close() }
    screen.finder.find()
    screen.layout()
    try screen.response.enclosingScrollView?.isFindBarVisible = false
    try await screen.until { screen.finder.canStep }

    screen.model.transaction = try BodyRow.make(2, path: "/orders")
    try await screen.until { !screen.finder.canStep }
    #expect(screen.finder.canFind)
  }

  @Test
  func `there is nothing to find under Peek, behind another window or without a text`() async throws {
    let screen = try await Screen()
    defer { screen.window.close() }
    screen.model.isCovered = true
    try await screen.until { !screen.finder.canFind }
    screen.model.isCovered = false
    try await screen.until { screen.finder.canFind }

    screen.window.isFront = false
    NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: screen.window)
    #expect(!screen.finder.canFind)
    screen.window.isFront = true
    NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: screen.window)
    #expect(screen.finder.canFind)

    screen.model.transaction = try BodyRow.make(3, body: nil)
    try await screen.until { !screen.finder.canFind }
  }

  @Test
  func `a request that is closed has nothing to find`() async throws {
    let screen = try await Screen()
    defer { screen.window.close() }
    screen.model.isOpen = false
    try await screen.until { !screen.finder.canFind }
  }

  @Test
  func `a row without a body takes the keyboard from the text before it, and one that waits leaves it`() async throws {
    let screen = try await Screen()
    defer { screen.window.close() }
    let text = try screen.response
    screen.window.makeFirstResponder(text)

    let waiting = try BodyRow.make(3)
    waiting.responseBody = nil
    waiting.hasResponseBody = false
    waiting.connectionState = .requestSent
    waiting.completionTime = nil
    screen.model.transaction = waiting
    try await screen.until { text.isHeld }
    #expect(screen.window.firstResponder === text)
    #expect(screen.textsGone == 0)

    waiting.connectionState = .failed
    waiting.completionTime = .now
    try await screen.until { screen.textsGone > 0 }
    #expect(screen.textsGone == 1)
    #expect(screen.window.firstResponder !== text)
  }

  @Test
  func `find on a form's rows opens its text with the bar, and closing the bar brings the rows back`() async throws {
    let screen = try await Screen(BodyRow.make(4, body: "name=Ann+Lee&name=Bo", type: .formUrlEncoded))
    defer { screen.window.close() }
    #expect(screen.textViews.isEmpty)
    #expect(!screen.finder.canStep)

    screen.finder.find()
    try await screen.until { screen.textViews.first?.isFindBarOpen == true }
    let text = try screen.response
    #expect(screen.textViews.count == 1)
    #expect(text.string == "name=Ann+Lee&name=Bo")
    let bar = try #require(text.enclosingScrollView?.findBarView)
    #expect((screen.window.firstResponder as? NSView)?.isDescendant(of: bar) == true)
    try await screen.until { screen.finder.canStep }

    text.enclosingScrollView?.isFindBarVisible = false
    try await screen.until { screen.textViews.isEmpty }
    try await screen.until { !screen.finder.canStep }
    #expect(screen.finder.canFind)
    #expect(screen.textsGone == 1)

    screen.finder.find()
    try await screen.until { screen.textViews.first?.isFindBarOpen == true }
  }

  @Test
  func `the find bar stays over the forms of its endpoint, and another's is rows`() async throws {
    let screen = try await Screen(BodyRow.make(4, body: "name=Ann", type: .formUrlEncoded))
    defer { screen.window.close() }
    screen.finder.find()
    try await screen.until { screen.textViews.first?.isFindBarOpen == true }

    screen.model.transaction = try BodyRow.make(5, body: "name=Bo", type: .formUrlEncoded)
    try await screen.until { screen.textViews.first?.string == "name=Bo" }
    #expect(screen.textViews.count == 1)
    #expect(try screen.response.isFindBarOpen)

    screen.model.transaction = try BodyRow.make(6)
    try await screen.until {
      screen.textViews.count == 2 && screen.textViews.allSatisfy { !$0.isHeld && $0.string.contains("price") }
    }
    #expect(try screen.response.isFindBarOpen)
    #expect(try !screen.request.isFindBarOpen)
    screen.model.transaction = try BodyRow.make(7, body: "name=Cy", type: .formUrlEncoded)
    try await screen.until { screen.textViews.count == 1 && screen.textViews.first?.string == "name=Cy" }
    #expect(try screen.response.isFindBarOpen)

    screen.model.transaction = try BodyRow.make(8, path: "/orders", body: "name=Di", type: .formUrlEncoded)
    try await screen.until { screen.textViews.isEmpty }
    #expect(screen.finder.canFind)
  }

  @Test
  func `a filter that looks in a form's body shows its text, with the matches marked`() async throws {
    let form = try BodyRow.make(4, body: "name=Ann+Lee&name=Bo", type: .formUrlEncoded)
    let screen = try await Screen(form, terms: [BodySearchTerm(kind: .contains, value: "name")])
    defer { screen.window.close() }
    try await screen.until { screen.finder.canStep }
    #expect(screen.textViews.count == 1)
    #expect(try screen.response.string == "name=Ann+Lee&name=Bo")
    #expect(try #require(screen.response.matchNavigator).count == 2)
    #expect(try !screen.response.isFindBarOpen)
  }
}

private enum BodyRow {
  @MainActor
  static func make(
    _ number: UInt8,
    path: String = "/users",
    body: String? = #"{"items":[{"price":1},{"price":2},{"price":3}]}"#,
    type: ContentType = .json,
  ) throws -> HttpTransaction {
    let bytes = body.map { Data($0.utf8) }
    let header = ("Content-Type", type == .json ? "application/json" : "application/x-www-form-urlencoded")
    let transaction = try HttpTransaction(
      id: UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, number)),
      sequenceNumber: Int(number),
      startTime: Date(timeIntervalSince1970: 0),
      method: "POST",
      url: #require(URL(string: "https://api.example.com" + path)),
      host: "api.example.com",
      requestHeaders: [header],
      requestBody: bytes,
      requestSize: 0,
      isHTTPS: true,
      connectionState: .completed,
    )
    transaction.statusCode = 200
    transaction.contentType = type
    transaction.responseHeaders = [header]
    transaction.hasRequestBody = bytes != nil
    transaction.hasResponseBody = bytes != nil
    transaction.completionTime = Date(timeIntervalSince1970: 1)
    transaction.bodiesLoaded = true
    transaction.responseBody = bytes
    return transaction
  }
}

@MainActor
private final class Screen {
  @Observable
  final class Model {
    var transaction: HttpTransaction
    var isCovered = false
    var isOpen = true

    init(_ transaction: HttpTransaction) {
      self.transaction = transaction
    }
  }

  private struct Dock: View {
    let model: Model
    @State private var sections: DetailSections = .init()

    var body: some View {
      VStack {
        if model.isOpen {
          TransactionSideBySidePane(transaction: model.transaction, sections: $sections)
        }
      }
      .disabled(model.isCovered)
    }
  }

  let model: Model
  let finder: BodyFinder = .init()
  private(set) var textsGone = 0
  let window: FrontWindow
  private let host: NSView

  init(_ transaction: HttpTransaction? = nil, terms: [BodySearchTerm] = []) async throws {
    model = try Model(transaction ?? BodyRow.make(1))
    var filter = BodySearchTerms()
    filter.response = terms
    let places = BodyReadingPlaces()
    let host = NSHostingView(
      rootView: Dock(model: model)
        .environment(\.bodyFinder, finder)
        .environment(\.bodyReadingPlaces, places)
        .environment(\.bodySearchTerms, filter)
        .frame(width: 900, height: 360)
    )
    host.frame = NSRect(x: 0, y: 0, width: 900, height: 360)
    self.host = host
    window = FrontWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    places.textGaveWay = { [weak self] in self?.textsGone += 1 }
    guard transaction == nil else {
      try await until { bodies.count == 2 && bodies.allSatisfy(\.isReady) }
      return
    }
    try await until { textViews.count == 2 && textViews.allSatisfy { !$0.isHeld && $0.string.contains("price") } }
  }

  var request: BaseBodyTextView {
    get throws { try #require(textViews.min { place(of: $0) < place(of: $1) }) }
  }

  var response: BaseBodyTextView {
    get throws { try #require(textViews.max { place(of: $0) < place(of: $1) }) }
  }

  func focusList() -> NSView {
    final class List: NSView {
      override var acceptsFirstResponder: Bool {
        true
      }
    }
    let list = List(frame: NSRect(x: 0, y: 0, width: 80, height: 20))
    host.addSubview(list)
    window.makeFirstResponder(list)
    return list
  }

  func layout() {
    host.layoutSubtreeIfNeeded()
  }

  func until(_ condition: () -> Bool) async throws {
    for _ in 0 ..< 600 {
      layout()
      if condition() {
        return
      }
      try await Task.sleep(for: .milliseconds(10))
    }
    #expect(condition())
  }

  private func place(of view: NSView) -> CGFloat {
    view.convert(view.bounds, to: nil).minX
  }

  var textViews: [BaseBodyTextView] {
    views(in: host).compactMap { $0 as? BaseBodyTextView }
  }

  private var bodies: [BodyFindView] {
    views(in: host).compactMap { $0 as? BodyFindView }
  }

  private func views(in view: NSView) -> [NSView] {
    [view] + view.subviews.flatMap { views(in: $0) }
  }
}

extension BaseBodyTextView {
  fileprivate var isFindBarOpen: Bool {
    enclosingScrollView?.isFindBarVisible == true
  }
}

private final class FrontWindow: NSWindow {
  var isFront = true

  override var isKeyWindow: Bool {
    isFront
  }

  override var canBecomeKey: Bool {
    true
  }
}
