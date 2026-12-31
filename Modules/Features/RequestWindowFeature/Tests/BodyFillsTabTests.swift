import AppKit
import CodeEditorUI
import ComposableArchitecture
import Foundation
import LensFoundation
import RequestSenderClient
import SpaceAccessClient
import SQLiteData
import SwiftUI
import Testing
@testable import RequestWindowFeature

@MainActor
@Suite(.serialized, .timeLimit(.minutes(1)))
struct BodyFillsTabTests {
  @Test(arguments: ListPage.Place.allCases)
  func `a text takes all of its tab and gets taller and shorter with the window`(place: ListPage.Place) async throws {
    let page = try await Page(place)
    let text = page.text
    #expect(abs(text.minY - Page.margin) <= 1)

    page.setHeight(Page.height - 200)
    try await page.until("it is shorter") { abs(page.text.height - (text.height - 200)) <= 1 }
    #expect(abs(page.text.minY - Page.margin) <= 1)

    page.setHeight(Page.height)
    try await page.until("it is as it was") { abs(page.text.height - text.height) <= 1 }

    try await page.until("its buttons are there") { page.elements("bodyEditorFormat") > 0 }
    #expect(page.elements("bodyEditorSize") == 0)
    #expect(page.elements("bodyEditorResizeHandle") == 0)
  }

  @Test
  func `a text follows the edge of the response dock in the same step`() async throws {
    let page = try await Page(.window)
    try await page.send()
    let text = page.text
    let foot = text.minY
    #expect(foot > 300)

    page.press(at: foot - Page.margin - 5)
    for distance: CGFloat in [40, 90, 110, 60, -50] {
      page.drag(by: distance)
      #expect(abs(page.text.minY - (foot + distance)) <= 1)
      #expect(abs(page.text.maxY - text.maxY) <= 1)
    }
    page.release(at: -50)
  }

  @Test
  func `a text is never under 120 points, and then the tab scrolls`() async throws {
    let page = try await Page(.window)
    try await page.send()
    #expect(try !page.canScrollTab)

    let edge = page.text.minY - Page.margin - 5
    page.press(at: edge)
    page.drag(by: Page.height)
    #expect(abs(page.text.height - 120) <= 1)
    #expect(try page.canScrollTab)
    page.release(at: Page.height)
  }

  @Test
  func `the row being typed stays in sight in a tab lower than the text`() async throws {
    let page = try await Page(.window)
    let textView = try #require(page.textView)
    page.focus(textView)
    textView.insertText(
      (0 ..< 60).map { "line \($0)" }.joined(separator: "\n"),
      replacementRange: NSRange(location: 0, length: textView.string.utf16.count),
    )
    let caret = (textView.string as NSString).range(of: "line 20").upperBound
    textView.setSelectedRange(NSRange(location: caret, length: 0))
    textView.scrollRangeToVisible(textView.selectedRange())
    try await page.send()

    try page.press(at: page.tabPlace.minY - 5)
    page.drag(by: Page.height)
    page.release(at: Page.height)
    #expect(try page.canScrollTab)

    for (key, code) in [("!", 18), ("\r", 36), ("\r", 36), ("\r", 36)] as [(String, UInt16)] {
      try page.type(key, code: code, in: textView)
      #expect(try page.shows(page.caretRow(in: textView)), "after \(key.debugDescription)")
    }
    let keys: [(String, UInt16, NSEvent.ModifierFlags)] = [
      ("{", 33, []),
      ("\u{7F}", 51, []),
      ("{", 33, []),
      ("}", 30, []),
      ("\r", 36, []),
      ("\t", 48, []),
      ("\u{19}", 48, .shift),
    ]
    for (key, code, modifiers) in keys {
      textView.scroll(.zero)
      #expect(try !page.shows(page.caretRow(in: textView)))
      try page.type(key, code: code, modifiers: modifiers, in: textView)
      #expect(try page.shows(page.caretRow(in: textView)), "after \(key.debugDescription)")
    }
  }

  @Test
  func `undoing and redoing Format leaves the tab where the caret is`() async throws {
    let page = try await Page(.window)
    let textView = try #require(page.textView)
    page.focus(textView)
    textView.insertText(
      "[" + (0 ..< 60).map { "{\"id\": \($0)}" }.joined(separator: ",\n") + "]",
      replacementRange: NSRange(location: 0, length: textView.string.utf16.count),
    )
    textView.setSelectedRange(NSRange(location: 1, length: 0))
    textView.scrollRangeToVisible(textView.selectedRange())
    try await page.send()
    page.press(at: page.text.minY - Page.margin - 5)
    page.drag(by: Page.height)
    page.release(at: Page.height)
    #expect(try page.canScrollTab)
    #expect(try page.shows(page.caretRow(in: textView)))
    let typed = textView.string

    #expect(page.press("bodyEditorFormat"))
    try await page.until("it is formatted") { textView.string != typed }
    #expect(try page.shows(page.caretRow(in: textView)))
    let formatted = textView.string

    textView.undoManager?.undo()
    #expect(textView.string == typed)
    #expect(try page.shows(page.caretRow(in: textView)))
    textView.undoManager?.redo()
    #expect(textView.string == formatted)
    #expect(try page.shows(page.caretRow(in: textView)))
  }

  @Test
  func `undoing a step on all of the text doesn't go to its end`() async throws {
    let page = try await Page(.window)
    let textView = try #require(page.textView)
    page.focus(textView)
    textView.insertText(
      (0 ..< 200).map { "line \($0)" }.joined(separator: "\n"),
      replacementRange: NSRange(location: 0, length: textView.string.utf16.count),
    )
    let typed = textView.string
    try await page.settle()
    textView.scroll(.zero)
    textView.setSelectedRange(NSRange(location: 0, length: typed.utf16.count))
    try page.type("\t", code: 48, in: textView)
    #expect(textView.string != typed)

    try await page.settle()
    textView.undoManager?.undo()
    #expect(textView.string == typed)
    #expect(try page.shows(page.row(at: 0, in: textView)))
  }

  @Test
  func `the rows of a form scroll with the tab, and as text it fills the tab`() async throws {
    let body = (0 ..< 60).map { "name\($0)=\($0)" }.joined(separator: "&")
    let page = try await Page(.window, form: body)
    try await page.until("the rows are there") { page.firstField != nil }
    #expect(page.textView == nil)
    let scroll = try #require(page.firstField?.enclosingScrollView)
    let rows = try #require(scroll.documentView)
    #expect(rows.frame.height > scroll.contentView.bounds.height + 500)

    page.store.send(.editor(.binding(.set(\.bodyFormat, .text))))
    try await page.until("the text fills the tab") {
      page.textView != nil && abs(page.text.minY - Page.margin) <= 1 && page.text.height > 400
    }
    #expect(try !page.canScrollTab)
  }

  @Test
  func `what a tab holds is made once, however tall its place gets`() async throws {
    let page = CountedPage()
    try await page.expectHeight(500)
    let made = page.count.made
    let updated = page.count.updated
    for height: CGFloat in [460, 420, 300, 480] {
      try await page.expectHeight(height)
    }
    #expect(page.count.made == made)
    #expect(page.count.updated == updated)
  }
}

@MainActor
private final class Count {
  var made = 0
  var updated = 0
  var height: CGFloat = 0

  func add() {
    made += 1
  }
}

private struct CountedNSView: NSViewRepresentable {
  let count: Count

  func makeNSView(context _: Context) -> NSView {
    NSView()
  }

  func updateNSView(_: NSView, context _: Context) {
    count.updated += 1
  }
}

private struct Counted: View {
  let count: Count

  var body: some View {
    let _ = count.add()
    CountedNSView(count: count)
      .frame(minHeight: 120, maxHeight: .infinity)
      .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { count.height = $0 }
  }
}

@MainActor
private final class CountedPage {
  let count: Count = .init()
  private let window: NSWindow

  init() {
    window = NSWindow(
      contentRect: NSRect(x: -4000, y: -4000, width: 400, height: 500),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: RequestTabPage { [count] in
      Counted(count: count).fillsRequestTab(true)
    })
    window.orderFrontRegardless()
  }

  isolated deinit {
    window.orderOut(nil)
  }

  func expectHeight(_ height: CGFloat, sourceLocation: SourceLocation = #_sourceLocation) async throws {
    window.setContentSize(NSSize(width: 400, height: height))
    let end = ContinuousClock.now + .seconds(20)
    repeat {
      window.contentView?.layoutSubtreeIfNeeded()
      try await Task.sleep(for: .milliseconds(10))
    } while count.height != height - Page.margin * 2 && ContinuousClock.now < end
    #expect(count.height == height - Page.margin * 2, sourceLocation: sourceLocation)
  }
}

@MainActor
private final class Page {
  static let height: CGFloat = 900
  static let margin: CGFloat = 16

  let store: StoreOf<RequestWindowFeature>
  private let window: NSWindow
  private let defaults: UserDefaults
  private let suite: String
  private var pressed: CGFloat = 0

  init(_ place: ListPage.Place, form: String? = nil) async throws {
    _ = NSApplication.shared
    let database = try DatabaseQueue()
    store = Store(initialState: RequestWindowFeature.State()) {
      RequestWindowFeature(tabbed: place == .collections)
    } withDependencies: {
      $0.continuousClock = TestClock()
      $0.date.now = Date(timeIntervalSince1970: 0)
      $0.defaultDatabase = database
      $0.requestSender = SilentServer().client
      $0.spaceAccess = .personal
      $0.uuid = .incrementing
    }
    let suite = "com.whitehyun.Lens.BodyFillsTabTests.\(UUID().uuidString)"
    self.suite = suite
    defaults = try #require(UserDefaults(suiteName: suite))
    window = NSWindow(
      contentRect: NSRect(x: -10000, y: -10000, width: 640, height: Self.height),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    let view = RequestWindowView(
      store: store,
      place: place == .window ? .window : .collections(openInNewWindow: {
      }),
    ) { _ in
      Text(verbatim: "Sending…")
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    } saveLocation: {
      EmptyView()
    }
    .environment(\._accessibilityReduceMotion, true)
    .defaultAppStorage(defaults)
    window.contentView = NSHostingView(rootView: view)
    store.send(.open(RepeatableRequest(
      id: UUID(1),
      source: .transaction,
      name: "Orders",
      method: "GET",
      urlString: "https://example.com/orders",
      headers: [OrderedRequestHeader(
        name: "Content-Type",
        value: form == nil ? "application/json" : "application/x-www-form-urlencoded",
      )],
      body: Data((form ?? #"{"id": 1}"#).utf8),
    )))
    store.send(.editor(.binding(.set(\.selectedSection, .body))))
    window.orderFrontRegardless()
    if form == nil {
      try await until("the text is there") { textView != nil && text.height > 120 }
    }
  }

  isolated deinit {
    window.orderOut(nil)
    defaults.removePersistentDomain(forName: suite)
  }

  func focus(_ view: NSView) {
    window.makeFirstResponder(view)
  }

  func setHeight(_ height: CGFloat) {
    window.setContentSize(NSSize(width: 640, height: height))
  }

  var textView: NSTextView? {
    views(NSTextView.self).first { $0.isEditable && !$0.isFieldEditor }
  }

  var text: NSRect {
    layOut()
    return textView?.enclosingScrollView.map { $0.convert($0.bounds, to: nil) } ?? .zero
  }

  var firstField: NSTextField? {
    views(NSTextField.self).first { $0.isEditable && $0.stringValue == "name0" }
  }

  var canScrollTab: Bool {
    get throws {
      layOut()
      let tab = try #require(textView?.enclosingScrollView?.superview?.enclosingScrollView)
      let content = try #require(tab.documentView)
      return content.frame.height > tab.contentView.bounds.height + 1
    }
  }

  var tabPlace: NSRect {
    get throws {
      layOut()
      let tab = try #require(textView?.enclosingScrollView?.superview?.enclosingScrollView)
      return tab.convert(tab.bounds, to: nil)
    }
  }

  func caretRow(in textView: NSTextView) throws -> NSRect {
    try row(at: textView.selectedRange().location, in: textView)
  }

  func row(at location: Int, in textView: NSTextView) throws -> NSRect {
    layOut()
    let layoutManager = try #require(textView.layoutManager)
    let glyph = layoutManager.glyphIndexForCharacter(at: location)
    let row = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
    let origin = textView.textContainerOrigin
    return textView.convert(row.offsetBy(dx: origin.x, dy: origin.y), to: nil)
  }

  func shows(_ row: NSRect) throws -> Bool {
    let shown = try text.intersection(tabPlace)
    return row.minY >= shown.minY - 1 && row.maxY <= shown.maxY + 1
  }

  private func views<Kind: NSView>(_: Kind.Type) -> [Kind] {
    var waiting = [window.contentView].compactMap(\.self)
    var found = [Kind]()
    while let view = waiting.popLast() {
      if let view = view as? Kind {
        found.append(view)
      }
      waiting += view.subviews
    }
    return found
  }

  func elements(_ identifier: String) -> Int {
    found(identifier).count
  }

  private func found(_ identifier: String) -> [NSObject] {
    let setValue = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = NSApplication.shared.perform(setValue, with: true, with: "AXEnhancedUserInterface")
    layOut()
    func value(_ name: String, of element: NSObject) -> Any? {
      element.responds(to: NSSelectorFromString(name)) ? element.value(forKey: name) : nil
    }
    func matches(in element: NSObject) -> [NSObject] {
      let isIt = value("accessibilityIdentifier", of: element) as? String == identifier
      let children = value("accessibilityChildren", of: element) as? [NSObject] ?? []
      return (isIt ? [element] : []) + children.flatMap(matches)
    }
    return window.contentView.map(matches) ?? []
  }

  func press(_ identifier: String) -> Bool {
    (found(identifier).first as AnyObject?)?.accessibilityPerformPress?() == true
  }

  func type(
    _ characters: String,
    code: UInt16,
    modifiers: NSEvent.ModifierFlags = [],
    in textView: NSTextView,
  ) throws {
    try textView.keyDown(with: #require(NSEvent.keyEvent(
      with: .keyDown,
      location: .zero,
      modifierFlags: modifiers,
      timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber,
      context: nil,
      characters: characters,
      charactersIgnoringModifiers: characters,
      isARepeat: false,
      keyCode: code,
    )))
    layOut()
  }

  func send() async throws {
    let height = text.height
    store.send(.editor(.sendButtonTapped))
    try await until("the dock is up") { text.height < height - 100 }
    try await settle()
  }

  func press(at height: CGFloat) {
    pressed = height
    send(.leftMouseDown, at: height)
  }

  func drag(by distance: CGFloat) {
    send(.leftMouseDragged, at: pressed + distance)
  }

  func release(at distance: CGFloat) {
    send(.leftMouseUp, at: pressed + distance)
  }

  private func send(_ type: NSEvent.EventType, at height: CGFloat) {
    let event = NSEvent.mouseEvent(
      with: type,
      location: CGPoint(x: 320, y: height),
      modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber,
      context: nil,
      eventNumber: 0,
      clickCount: 1,
      pressure: 1,
    )
    event.map(window.sendEvent)
    layOut()
  }

  private func layOut() {
    window.contentView?.layoutSubtreeIfNeeded()
  }

  func settle() async throws {
    for _ in 0 ..< 5 {
      layOut()
      try await Task.sleep(for: .milliseconds(20))
    }
  }

  func until(_ what: Comment, _ isReached: () -> Bool) async throws {
    let end = ContinuousClock.now + .seconds(20)
    while !isReached() {
      guard ContinuousClock.now < end else {
        Issue.record(what)
        return
      }
      try await Task.sleep(for: .milliseconds(10))
      layOut()
    }
  }
}
