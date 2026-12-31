import AppKit
import ComposableArchitecture
import Foundation
import LensFoundation
import ProxyControlClient
import SpaceAccessClient
import SQLiteData
import SwiftUI
import Testing
@testable import RequestWindowFeature

@MainActor
struct RequestRowsTests {
  @Test
  func `a removed header comes back in its place with its text, and goes again`() async {
    let store = makeStore(headers: [("Accept", "*/*"), ("Host", "a"), ("X-Tenant", "b")])
    let all = store.state.headers
    await store.send(.removeHeaderButtonTapped(id: all[1].id)) {
      $0.headers.remove(at: 1)
      $0.selectedSection = .headers
    }
    let undo = RowSwap(from: store.state.headers, backTo: all)
    var typed = store.state.headers
    typed[1].value = "c"
    await store.send(.binding(.set(\.headers, typed))) { $0.headers[1].value = "c" }
    await store.send(.headersUndone(undo)) { $0.headers.insert(all[1], at: 1) }

    let redo = RowSwap(from: store.state.headers, backTo: typed)
    await store.send(.headersUndone(redo)) { $0.headers.remove(at: 1) }
  }

  @Test
  func `a removed parameter comes back to its place in the address, byte for byte`() async {
    let address = "https://example.com/orders?page=1&q=a%20b&flag#top"
    let store = makeStore(url: address)
    let all = store.state.query.rows
    await store.send(.removeParameterButtonTapped(id: all[1].id)) {
      $0.query.rows.remove(at: 1)
      $0.selectedSection = .params
    }
    #expect(store.state.urlString == "https://example.com/orders?page=1&flag#top")
    await store.send(.parametersUndone(RowSwap(from: store.state.query.rows, backTo: all))) {
      $0.query.rows.insert(all[1], at: 1)
    }
    #expect(store.state.urlString == address)
  }

  @Test
  func `an added parameter is in the address once it has something in it`() async {
    let store = makeStore(url: "https://example.com/orders")
    await store.send(.addParameterButtonTapped) {
      $0.query.append()
      $0.selectedSection = .params
    }
    #expect(store.state.urlString == "https://example.com/orders")

    let id = store.state.query.rows[0].id
    let pasted = [PastedField(name: "page", value: "1"), PastedField(name: "q", value: "a b", component: "q=a%20b")]
    await store.send(.parametersPasted(pasted, into: id)) { $0.query.paste(pasted, into: id) }
    #expect(store.state.query.rows.map(\.value) == ["1", "a b"])
    #expect(store.state.urlString == "https://example.com/orders?page=1&q=a%20b")
  }

  @Test
  func `a changed parameter takes the note on a pasted curl command away, an empty one doesn't`() async {
    let store = makeStore(url: "https://")
    store.exhaustivity = .off
    await store.send(.binding(.set(\.urlString, "curl 'https://example.com/orders?page=1'")))
    await store.send(.addParameterButtonTapped)
    #expect(store.state.curlImport != nil)
    await store.send(.removeParameterButtonTapped(id: store.state.query.rows[0].id))
    #expect(store.state.curlImport == nil)
  }

  @Test
  func `a removed rule comes back, and pasted ones read from where their row reads`() async {
    let rule = VariableCapture(id: UUID(50), variable: "token", expression: "$.token")
    let store = makeStore(captures: [rule])
    await store.send(.removeCaptureButtonTapped(id: rule.id)) {
      $0.captures = []
      $0.selectedSection = .captures
    }
    await store.send(.capturesUndone(RowSwap(from: [], backTo: [rule]))) { $0.captures = [rule] }

    let empty = VariableCapture(id: UUID(51), kind: .cookie)
    await store.send(.binding(.set(\.captures, [rule, empty]))) { $0.captures = [rule, empty] }
    let pasted = [PastedField(name: "sid", value: "session"), PastedField(name: "csrf", value: "XSRF-TOKEN")]
    await store.send(.capturesPasted(pasted, into: empty.id)) {
      $0.captures = [
        rule,
        VariableCapture(id: empty.id, variable: "sid", kind: .cookie, expression: "session"),
        VariableCapture(id: UUID(0), variable: "csrf", kind: .cookie, expression: "XSRF-TOKEN"),
      ]
    }
  }

  @Test
  func `rows that make way for others are counted, and rows read again as they were aren't`() {
    withDependencies {
      $0.uuid = .incrementing
    } operation: {
      var saved = RepeatableRequest(
        id: UUID(1),
        source: .saved(UUID(1)),
        name: "Orders",
        method: "GET",
        urlString: "https://example.com/orders",
      )
      var state = RequestEditor.State(request: saved, savedRequestSpaceId: UUID(2))
      state.savedRequestReloaded(saved)
      #expect(state.rowsReplaced == 0)
      saved.headers = [OrderedRequestHeader(name: "Accept", value: "*/*")]
      state.savedRequestReloaded(saved)
      #expect(state.rowsReplaced == 1)
      let other = state
      state.take(other)
      #expect(state.rowsReplaced == 2)
    }
  }

  private func makeStore(
    url: String = "https://example.com/orders",
    headers: [(name: String, value: String)] = [],
    captures: [VariableCapture] = [],
  ) -> TestStoreOf<RequestEditor> {
    var state = withDependencies {
      $0.uuid = .incrementing
    } operation: {
      RequestEditor.State(request: RepeatableRequest(
        id: UUID(99),
        source: .new,
        name: "Orders",
        method: "GET",
        urlString: url,
        captures: captures,
      ))
    }
    state.headers = headers.enumerated().map { HeaderField(id: UUID(60 + $0), name: $1.name, value: $1.value) }
    return TestStore(initialState: state) {
      RequestEditor()
    } withDependencies: {
      $0.uuid = .incrementing
    }
  }
}

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct RequestTypeThroughTests {
  @Test(arguments: ListPage.Place.allCases, [RequestEditorTab.params, .headers, .body, .captures])
  func `Return in the last value adds a row and goes on in its name`(
    place: ListPage.Place,
    list: RequestEditorTab,
  ) async throws {
    let page = try await ListPage(place, showing: list)
    let first = page.texts
    try page.putCaret(inField: 1)
    page.press(.enter, .three, .enter, .four, .enter, .five)
    try await page.until("each key is in its row") { page.texts == first + ["3", "4", "5", ""] }
    #expect(page.caret == 4)

    let editor = try #require(page.store.editor)
    let names =
      switch list {
      case .params: editor.query.rows.map(\.key)
      case .headers: editor.headers.map(\.name)
      case .body: editor.form.rows.map(\.key)
      default: editor.captures.map(\.variable)
      }
    #expect(names == [first[0], "3", "5"])
  }

  @Test(arguments: zip(
    [RequestEditorTab.params, .headers, .body, .captures],
    ["Remove Parameter", "Remove Header", "Remove Field", "Remove Rule"],
  ))
  func `a row goes with its button and comes back with Undo, from another tab too`(
    list: RequestEditorTab,
    name: String,
  ) async throws {
    let page = try await ListPage(.collections, showing: list)
    let first = page.texts
    try page.press(name)
    try await page.until("the row has closed") { page.texts.isEmpty }
    page.show(.auth)
    try await page.until("the step is there") { page.window.undoManager?.undoActionName == name }

    page.window.undoManager?.undo()
    #expect(page.store.editor?.selectedSection == list)
    try await page.until("the row is back") { page.texts == first }
  }

  @Test
  func `a row removed before the request was opened anew doesn't come back into it`() async throws {
    let page = try await ListPage(.window, showing: .headers)
    try page.press("Remove Header")
    try await page.until("the row has closed") { page.texts.isEmpty }
    #expect(page.window.undoManager?.canUndo == true)
    page.openRequest()
    page.store.send(.unsavedChoiceMade(.discard))
    page.show(.headers)
    try await page.until("the step is gone") { page.window.undoManager?.canUndo == false }
    #expect(page.store.editor?.headers.map(\.name) == ["Accept"])
  }

  @Test
  func `a parameter removed before another address was typed doesn't come back into it`() async throws {
    let page = try await ListPage(.collections, showing: .params)
    try page.press("Remove Parameter")
    try await page.until("the step is there") { page.window.undoManager?.canUndo == true }
    page.store.send(.editor(.binding(.set(\.urlString, "https://example.com/v2/orders"))))
    try await page.until("the row has closed") { page.texts.isEmpty }
    #expect(page.window.undoManager?.canUndo == true)

    page.store.send(.editor(.binding(.set(\.urlString, "https://example.com/v2/orders?q=a"))))
    try await page.until("the step is gone") { page.window.undoManager?.canUndo == false }
    #expect(page.texts == ["q", "a"])
  }

  @Test
  func `⌘Return sends from a row and adds none`() async throws {
    let page = try await ListPage(.window, showing: .headers)
    try page.putCaret(inField: 1)
    try page.pressCommandReturn()
    try await page.until("it was asked to be sent") { page.store.editor?.alert != nil }
    #expect(page.texts == ["Accept", "*/*"])
  }
}

@MainActor
final class ListPage {
  nonisolated enum Place: CaseIterable {
    case window
    case collections
  }

  let store: StoreOf<RequestWindowFeature>
  let window: NSWindow
  private let body: Data?

  init(
    _ place: Place,
    showing tab: RequestEditorTab,
    body: Data? = nil,
    isInTeamSpace: Bool = false,
    fields count: Int = 2,
  ) async throws {
    _ = NSApplication.shared
    self.body = body ?? (tab == .body ? Data("page=1".utf8) : nil)
    let database = try DatabaseQueue()
    store = Store(initialState: RequestWindowFeature.State()) {
      RequestWindowFeature(tabbed: place == .collections)
    } withDependencies: {
      $0.defaultDatabase = database
      $0.proxyControl.start = { "There is no proxy in a test." }
      $0.spaceAccess = .personal
      $0.uuid = .incrementing
    }
    window = NSWindow(
      contentRect: NSRect(x: -10000, y: -10000, width: 640, height: 480),
      styleMask: [.titled, .closable],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: RequestWindowView(
      store: store,
      place: place == .window ? .window : .collections(openInNewWindow: {
      }),
      isInTeamSpace: isInTeamSpace,
    ) { _ in
      EmptyView()
    } saveLocation: {
      EmptyView()
    })
    openRequest()
    window.orderFrontRegardless()
    show(tab)
    try await until("the list is there") { texts.count == count }
  }

  isolated deinit {
    window.orderOut(nil)
  }

  func openRequest() {
    let form = OrderedRequestHeader(name: "Content-Type", value: "application/x-www-form-urlencoded")
    store.send(.open(RepeatableRequest(
      id: UUID(1),
      source: .transaction,
      name: "Orders",
      method: "GET",
      urlString: "https://example.com/orders?page=1",
      headers: [OrderedRequestHeader(name: "Accept", value: "*/*")] + (body == nil ? [] : [form]),
      body: body,
      captures: [VariableCapture(id: UUID(1000), variable: "token", expression: "$.token")],
    )))
  }

  func show(_ tab: RequestEditorTab) {
    store.send(.editor(.binding(.set(\.selectedSection, tab))))
  }

  private func views<View: NSView>(_: View.Type) -> [View] {
    var views = [window.contentView].compactMap(\.self)
    var found = [View]()
    while let view = views.popLast() {
      if let view = view as? View {
        found.append(view)
      }
      views += view.subviews
    }
    return found
  }

  private var fields: [NSTextField] {
    let fields = views(NSTextField.self).filter {
      $0.isEditable && ["Name", "Value", "Variable", "Source"].contains($0.accessibilityLabel())
    }
    return fields.sorted { first, second in
      let first = first.convert(first.bounds, to: nil)
      let second = second.convert(second.bounds, to: nil)
      return first.midY == second.midY ? first.minX < second.minX : first.midY > second.midY
    }
  }

  var texts: [String] {
    fields.map(\.stringValue)
  }

  var bodyText: NSTextView? {
    views(NSTextView.self).first { $0.isEditable && !$0.isFieldEditor }
  }

  var caret: Int? {
    fields.firstIndex { $0.currentEditor() != nil && $0.currentEditor() === window.firstResponder }
  }

  func putCaret(inField index: Int) throws {
    let field = try #require(fields.dropFirst(index).first)
    #expect(window.makeFirstResponder(field))
  }

  nonisolated enum Key {
    case enter
    case three
    case four
    case five

    var event: (characters: String, keyCode: UInt16) {
      switch self {
      case .enter: ("\r", 36)
      case .three: ("3", 20)
      case .four: ("4", 21)
      case .five: ("5", 23)
      }
    }
  }

  func press(_ keys: Key...) {
    for key in keys {
      let event = NSEvent.keyEvent(
        with: .keyDown,
        location: .zero,
        modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime,
        windowNumber: window.windowNumber,
        context: nil,
        characters: key.event.characters,
        charactersIgnoringModifiers: key.event.characters,
        isARepeat: false,
        keyCode: key.event.keyCode,
      )
      if let event {
        NSApp.postEvent(event, atStart: false)
      }
    }
    runQueue()
  }

  private func runQueue() {
    let menu = NSApp.mainMenu
    NSApp.mainMenu = WindowKeys()
    defer { NSApp.mainMenu = menu }
    while let event = NSApp.nextEvent(matching: .keyDown, until: .now, inMode: .default, dequeue: true) {
      NSApp.sendEvent(event)
    }
  }

  func pressCommandReturn() throws {
    let press = try #require(NSEvent.keyEvent(
      with: .keyDown,
      location: .zero,
      modifierFlags: .command,
      timestamp: 0,
      windowNumber: window.windowNumber,
      context: nil,
      characters: "\r",
      charactersIgnoringModifiers: "\r",
      isARepeat: false,
      keyCode: 36,
    ))
    NSApp.postEvent(press, atStart: true)
    let event = try #require(NSApp.nextEvent(matching: .keyDown, until: .now + 1, inMode: .default, dequeue: true))
    #expect(window.performKeyEquivalent(with: event))
  }

  func press(_ name: String) throws {
    let found = try #require(button(name))
    #expect(found.accessibilityPerformPress?() == true)
  }

  func has(_ name: String) -> Bool {
    button(name) != nil
  }

  func says(_ text: String) -> Bool {
    elements(.staticText).contains { element in
      ["accessibilityValue", "accessibilityLabel"].contains { name in
        element.responds(to: NSSelectorFromString(name)) && element.value(forKey: name) as? String == text
      }
    }
  }

  private func button(_ name: String) -> AnyObject? {
    elements(.button).first { ($0.accessibilityLabel?() ?? nil) == name }
  }

  private func elements(_ role: NSAccessibility.Role) -> [AnyObject] {
    guard let content = window.contentView else { return [] }
    let setValue = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = NSApplication.shared.perform(setValue, with: true, with: "AXEnhancedUserInterface")
    content.layoutSubtreeIfNeeded()
    return elements(role, in: content)
  }

  private func elements(_ role: NSAccessibility.Role, in element: AnyObject) -> [AnyObject] {
    let children = (element.accessibilityChildren?() ?? nil) ?? []
    let found = children.flatMap { elements(role, in: $0 as AnyObject) }
    return element.accessibilityRole?() == role ? [element] + found : found
  }

  func until(_ what: Comment, _ isReached: () -> Bool) async throws {
    let end = ContinuousClock.now + .seconds(20)
    while !isReached() {
      guard ContinuousClock.now < end else {
        Issue.record(what)
        return
      }
      try await Task.sleep(for: .milliseconds(10))
      window.contentView?.layoutSubtreeIfNeeded()
      runQueue()
    }
  }
}

private final nonisolated class WindowKeys: NSMenu {
  private var isPassingOn = false

  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    guard !isPassingOn else { return false }
    isPassingOn = true
    defer { isPassingOn = false }
    nonisolated(unsafe) let event = event
    MainActor.assumeIsolated { event.window?.sendEvent(event) }
    return true
  }
}
