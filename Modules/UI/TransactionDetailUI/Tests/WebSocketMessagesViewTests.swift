import AppKit
import CustomDump
import SwiftUI
import Testing
@testable import ProxyEngine
@testable import TransactionDetailUI

@MainActor
@Suite(.serialized, .timeLimit(.minutes(1)))
struct WebSocketMessagesViewTests {
  private static let json: String = {
    let items = (0 ..< 100).map { #"{"id":\#($0)}"# }.joined(separator: ",")
    return #"{"items":[\#(items)]}"#
  }()

  @Test
  func `typing on when nothing matches goes into the same field`() async throws {
    let page = try await Page(["hello", "world"])
    let field = try #require(page.searchField)
    #expect(page.window.makeFirstResponder(field))
    for letter in ["w", "z", "q"] {
      let editor = try #require(field.currentEditor())
      editor.insertText(letter)
      try await page.settle()
      #expect(page.searchField === field)
      #expect(field.currentEditor() != nil, "the field lost the focus at \(letter)")
    }
    #expect(field.stringValue == "wzq")
    field.currentEditor()?.deleteBackward(nil)
    field.currentEditor()?.deleteBackward(nil)
    try await page.settle()
    #expect(field.stringValue == "w")
    #expect(page.searchField === field)
    #expect(field.currentEditor() != nil)
  }

  @Test
  func `the chips say how many messages went each way, and list those`() async throws {
    let page = try await Page(["hello", "world", "again"], sent: 1)
    let chips = ["All", "Received 2", "Sent 1"]
    expectNoDifference(page.chips.sorted(), chips)
    #expect(page.chosenChips == ["All"])
    #expect(page.table?.numberOfRows == 3)

    for (chip, rows) in [("Received 2", 2), ("Sent 1", 1), ("All", 3)] {
      try page.press(chip)
      try await page.wait { page.table?.numberOfRows == rows }
      #expect(page.table?.numberOfRows == rows, "\(chip)")
      #expect(page.chosenChips == [chip])
      expectNoDifference(page.chips.sorted(), chips)
    }
  }

  @Test
  func `both panes fill the page, and a selection moves nothing`() async throws {
    let page = try await Page(messages: [
      .received("hello"),
      .received(Self.json),
      WebSocketMessage(direction: .received, opcode: .binary, payload: Data(repeating: 0, count: 5000)),
      WebSocketMessage(direction: .received, opcode: .ping, payload: Data()),
    ])
    let split = try #require(page.splitView)
    let panes = split.arrangedSubviews.map(\.frame)
    #expect(split.frame.height == page.height)

    for row in 0 ..< 4 {
      try await page.choose(row)
      try await page.settle()
      #expect(split.frame.height == page.height, "row \(row)")
      #expect(page.splitView === split)
      expectNoDifference(split.arrangedSubviews.map(\.frame), panes, "row \(row)")
    }
  }

  @Test
  func `messages that are still on their way aren't missing`() async throws {
    let none = try await Page([])
    #expect(none.saysNoMessages)

    let page = try await Page([], waiting: 2)
    #expect(!page.saysNoMessages)
    page.receive(["hello", "world"])
    try await page.wait { page.table?.numberOfRows == 2 }
    #expect(page.table?.numberOfRows == 2)
  }

  @Test
  func `the list follows new messages only while it is at its end`() async throws {
    let page = try await Page((0 ..< 60).map { "message \($0)" })
    try await page.wait { page.table?.numberOfRows == 60 }
    #expect(page.shows(0))
    page.receive(["message 60"])
    try await page.wait { page.table?.numberOfRows == 61 }
    try await page.settle()
    #expect(page.shows(0))

    page.scroll(to: 60)
    for number in 61 ..< 70 {
      page.receive(["message \(number)"])
      if number.isMultiple(of: 3) {
        try await page.settle()
      } else {
        await Task.yield()
      }
    }
    try await page.wait { page.table?.numberOfRows == 70 && page.shows(69) }
    #expect(page.shows(69))

    page.scroll(to: 20)
    #expect(page.shows(20))
    page.receive(["message 70"])
    try await page.wait { page.table?.numberOfRows == 71 }
    try await page.settle()
    #expect(page.shows(20))
    #expect(!page.shows(70))
  }

  @Test
  func `a JSON message has line numbers and folds, and copies its values`() async throws {
    let page = try await Page([#"{"name":"Ann","items":[1,2,3]}"#])
    try await page.choose(0)
    let text = try #require(page.text as? JSONTextView)
    let coordinator = try #require(text.coordinator)
    #expect(text.string.hasPrefix("{\n  \"items\" : [\n    1,"))
    #expect(text.enclosingScrollView?.rulersVisible == true)

    coordinator.toggleFold(at: 1)
    expectNoDifference(text.string, "{\n  \"items\" : [ ← 3 → ],\n  \"name\" : \"Ann\"\n}")
    let name = (text.string as NSString).range(of: "Ann").location
    expectNoDifference(coordinator.menuItems(atCharacter: name).map(\.title), ["Copy Value", "Copy Path"])
    #expect(!page.hasSegments)
  }

  @Test
  func `other text is shown as it came`() async throws {
    let texts = ["hello\n  world", "5"]
    let page = try await Page(texts)
    for (row, text) in texts.enumerated() {
      try await page.choose(row)
      #expect(page.text?.string == text)
      #expect(page.messageOffset == 0)
      #expect(!(page.text is JSONTextView))
      #expect(page.text?.selectedRange() == NSRange(location: 0, length: 0))
    }
  }

  @Test
  func `another message opens at its top, with nothing folded or looked for`() async throws {
    let page = try await Page([Self.json, Self.json])
    try await page.choose(0)
    let first = try #require(page.text as? JSONTextView)
    #expect(page.messageOffset == 0)
    #expect(first.selectedRange() == NSRange(location: 0, length: 0))
    let whole = first.string
    page.finder.find()
    try await page.wait { page.finder.canStep }
    #expect(page.isFindBarOpen)
    #expect(page.finder.canStep)
    try #require(first.coordinator).toggleFold(at: 2)
    page.scrollMessage(to: 300)
    #expect(first.string != whole)
    #expect(page.messageOffset > 100)

    try await page.choose(1)
    let second = try #require(page.text as? JSONTextView)
    #expect(second !== first)
    #expect(second.string == whole)
    #expect(second.coordinator?.foldedLines == [])
    #expect(page.messageOffset == 0)
    #expect(second.selectedRange() == NSRange(location: 0, length: 0))
    #expect(!page.isFindBarOpen)
    try await page.wait { !page.finder.canStep }
    #expect(!page.finder.canStep)
    #expect(page.finder.canFind)
  }

  @Test
  func `the chosen message stays as it is while others come in`() async throws {
    let page = try await Page([Self.json, "hello"])
    try await page.choose(0)
    let text = try #require(page.text as? JSONTextView)
    try #require(text.coordinator).toggleFold(at: 2)
    page.scrollMessage(to: 200)
    let shown = text.string
    let offset = page.messageOffset
    #expect(offset > 100)

    for number in 0 ..< 30 {
      page.receive(["message \(number)"])
      if number.isMultiple(of: 5) {
        try await page.settle()
      } else {
        await Task.yield()
      }
    }
    try await page.wait { page.table?.numberOfRows == 32 }
    #expect(page.table?.numberOfRows == 32)
    #expect(page.text === text)
    #expect(text.string == shown)
    #expect(abs(page.messageOffset - offset) < 1)
  }

  @Test
  func `find looks through the chosen message, and bytes have nothing to find`() async throws {
    let page = try await Page(messages: [
      .received("hello"),
      WebSocketMessage(direction: .received, opcode: .binary, payload: Data("hello".utf8)),
      WebSocketMessage(direction: .received, opcode: .ping, payload: Data()),
    ])
    #expect(!page.finder.canFind)
    try await page.choose(0)
    try await page.wait { page.finder.canFind }
    #expect(page.finder.canFind)
    page.finder.find()
    try await page.wait { page.isFindBarOpen }
    #expect(page.isFindBarOpen)

    for row in [1, 2] {
      try await page.choose(row)
      try await page.wait { !page.finder.canFind }
      #expect(!page.finder.canFind, "row \(row)")
      #expect(page.text == nil, "row \(row)")
    }
  }

  @Test
  func `a long message comes once it is ready`() async throws {
    let text = "[" + Array(repeating: #"{"id":1}"#, count: 3000).joined(separator: ",") + "]"
    #expect(text.utf8.count > MessagePayload.shortLength)
    let page = try await Page([text, "hello"])
    try await page.choose(0)
    try await page.wait { page.text != nil }
    let shown = try #require(page.text as? JSONTextView)
    #expect(shown.string == JSONPrettyPrinter.prettyPrint(Data(text.utf8)))
    try await page.wait { page.finder.canFind }
    #expect(page.finder.canFind)
  }

  @Test
  func `a message's time has its milliseconds`() throws {
    let second = DateComponents(year: 2026, month: 12, day: 28, hour: 21, minute: 5, second: 7)
    let date = try #require(Calendar.current.date(from: second)).addingTimeInterval(0.125)
    let message = WebSocketMessage(timestamp: date, direction: .sent, opcode: .text, payload: Data())
    expectNoDifference(WebSocketMessageRow.time(of: message), "21:05:07.125")
  }

  @Test
  func `a message laid out over several lines is previewed on one`() {
    let json = "{\n  \"id\": 7,\n\t\"ok\": true\n}\n"
    expectNoDifference(WebSocketMessageRow.preview(of: json), #"{ "id": 7, "ok": true }"#)
    expectNoDifference(WebSocketMessageRow.preview(of: String(repeating: "a", count: 5000)).count, 200)
  }

  @Test
  func `only a text message that reads as text has text`() {
    func text(_ opcode: WebSocketMessage.Opcode, _ payload: some Sequence<UInt8>) -> String? {
      WebSocketMessage(direction: .received, opcode: opcode, payload: Data(payload)).text
    }
    #expect(text(.text, "hello".utf8) == "hello")
    #expect(text(.text, "".utf8) == "")
    #expect(text(.text, [0xFF, 0xFE] as [UInt8]) == nil)
    #expect(text(.binary, "hello".utf8) == nil)
    #expect(text(.ping, "".utf8) == nil)
  }
}

struct MessagePayloadTests {
  @Test
  func `a text message is laid out as JSON where it is an object or an array`() {
    expectNoDifference(shown(.text, #"{"id":7}"#.utf8), "JSON {\n  \"id\" : 7\n}")
    expectNoDifference(shown(.text, "hello".utf8), "text hello")
    expectNoDifference(shown(.text, "5".utf8), "text 5")
    expectNoDifference(shown(.text, #"{"id":"#.utf8), #"text {"id":"#)
    expectNoDifference(shown(.text, "".utf8), "empty")
  }

  @Test
  func `what isn't text is shown as its bytes, whatever they say`() {
    expectNoDifference(shown(.binary, #"{"id":7}"#.utf8), #"bytes 00000000: 7b 22 69 64 22 3a 37 7d  {"id":7}"#)
    expectNoDifference(shown(.text, [0xFF, 0xFE] as [UInt8]), "bytes 00000000: ff fe  ..")
    expectNoDifference(shown(.binary, "".utf8), "empty")
  }

  @Test(arguments: [WebSocketMessage.Opcode.ping, .pong, .close])
  func `a control frame is its bytes, or says that it has none`(opcode: WebSocketMessage.Opcode) {
    expectNoDifference(shown(opcode, "".utf8), "empty")
    let payload = [0x03, 0xE8] + Array("bye".utf8)
    expectNoDifference(shown(opcode, payload), "bytes 00000000: 03 e8 62 79 65  ..bye")
  }

  private func shown(_ opcode: WebSocketMessage.Opcode, _ payload: some Sequence<UInt8>) -> String {
    switch MessagePayload(WebSocketMessage(direction: .received, opcode: opcode, payload: Data(payload))) {
    case let .json(json): "JSON \(json.source)"
    case let .text(text): "text \(text)"
    case let .bytes(dump): "bytes \(dump.text)"
    case .empty: "empty"
    }
  }
}

extension WebSocketMessage {
  fileprivate static func received(_ text: String) -> WebSocketMessage {
    WebSocketMessage(direction: .received, opcode: .text, payload: Data(text.utf8))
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

@MainActor
private final class Page {
  let window: NSWindow
  let finder: BodyFinder = .init()
  private let host: NSView
  private let transaction: HttpTransaction

  convenience init(_ texts: [String], sent: Int = 0, waiting: Int = 0) async throws {
    let messages = texts.enumerated().map { index, text in
      WebSocketMessage(direction: index < sent ? .sent : .received, opcode: .text, payload: Data(text.utf8))
    }
    try await self.init(messages: messages, waiting: waiting)
  }

  init(messages: [WebSocketMessage], waiting: Int = 0) async throws {
    transaction = try HttpTransaction(
      sequenceNumber: 1,
      method: "GET",
      url: #require(URL(string: "wss://example.com/socket")),
      host: "example.com",
      requestHeaders: [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
      connectionState: .webSocket,
    )
    transaction.isWebSocket = true
    transaction.webSocketMessages = messages
    transaction.webSocketMessageCount = messages.count + waiting
    transaction.bodiesLoaded = waiting == 0
    let frame = NSRect(x: 0, y: 0, width: 700, height: 400)
    host = NSHostingView(rootView: WebSocketMessagesView(transaction: transaction)
      .environment(\.trafficBodyLoader, TrafficBodyLoader { _ in try? await Task.sleep(for: .seconds(60)) })
      .environment(\.bodyFinder, finder)
      .frame(width: frame.width, height: frame.height))
    host.frame = frame
    window = KeyWindow(
      contentRect: frame.offsetBy(dx: -4000, dy: -4000),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.orderFrontRegardless()
    try await settle()
  }

  isolated deinit {
    window.close()
  }

  func receive(_ texts: [String]) {
    transaction.bodiesLoaded = false
    transaction.webSocketMessages += texts.map { WebSocketMessage.received($0) }
    transaction.webSocketMessageCount = transaction.webSocketMessages.count
    transaction.bodiesLoaded = true
  }

  func settle() async throws {
    host.layoutSubtreeIfNeeded()
    try await Task.sleep(for: .milliseconds(80))
    host.layoutSubtreeIfNeeded()
  }

  func wait(until condition: () -> Bool) async throws {
    for _ in 0 ..< 500 where !condition() {
      try await Task.sleep(for: .milliseconds(20))
      host.layoutSubtreeIfNeeded()
    }
  }

  var height: CGFloat {
    host.frame.height
  }

  var splitView: NSSplitView? {
    first(NSSplitView.self, in: host) { _ in true }
  }

  var searchField: NSTextField? {
    first(NSTextField.self, in: host) { $0.isEditable }
  }

  var chips: [String] {
    chipButtons.compactMap { $0.accessibilityLabel?() ?? nil }
  }

  var chosenChips: [String] {
    chipButtons
      .filter { $0.isAccessibilitySelected?() == true }
      .compactMap { $0.accessibilityLabel?() ?? nil }
  }

  func press(_ chip: String) throws {
    let button = try #require(chipButtons.first { ($0.accessibilityLabel?() ?? nil) == chip }, "No \(chip)")
    #expect(button.accessibilityPerformPress?() == true)
  }

  private var chipButtons: [AnyObject] {
    AccessibilityTree.elements(.button, in: host).filter {
      $0.accessibilityIdentifier?()?.hasPrefix("quick-filter-messages-") == true
    }
  }

  var saysNoMessages: Bool {
    _ = AccessibilityTree.elements(.staticText, in: host)
    return says("No Messages", host)
  }

  private func says(_ text: String, _ element: NSObject) -> Bool {
    let said = ["accessibilityLabel", "accessibilityValue"].compactMap { Self.value(of: $0, in: element) as? String }
    let children = Self.value(of: "accessibilityChildren", in: element) as? [NSObject] ?? []
    return said.contains { $0.contains(text) } || children.contains { says(text, $0) }
  }

  private static func value(of name: String, in element: NSObject) -> Any? {
    element.responds(to: NSSelectorFromString(name)) ? element.value(forKey: name) : nil
  }

  func choose(_ row: Int) async throws {
    let before = message
    try await wait { (table?.numberOfRows ?? 0) > row }
    table?.selectRowIndexes([row], byExtendingSelection: false)
    try await wait { message != nil && message !== before }
    #expect(message != nil && message !== before, "row \(row)")
  }

  private var message: BodyFindView? {
    first(BodyFindView.self, in: host) { _ in true }
  }

  var text: BaseBodyTextView? {
    first(BaseBodyTextView.self, in: host) { _ in true }
  }

  var hasSegments: Bool {
    first(NSSegmentedControl.self, in: host) { _ in true } != nil
  }

  var isFindBarOpen: Bool {
    text?.enclosingScrollView?.isFindBarVisible == true
  }

  var messageOffset: CGFloat {
    text?.enclosingScrollView?.contentView.bounds.minY ?? -1
  }

  func scrollMessage(to y: CGFloat) {
    (text as? JSONTextView)?.coordinator?.lineLayout?.layOut(down: y + height * 2)
    text?.enclosingScrollView?.scrollDocument(to: y)
  }

  var table: NSTableView? {
    first(NSTableView.self, in: host) { _ in true }
  }

  func shows(_ row: Int) -> Bool {
    guard let table, row < table.numberOfRows, let scrollView = table.enclosingScrollView else { return false }
    let seen = scrollView.documentVisibleRect
    let place = table.rect(ofRow: row)
    return place.minY >= seen.minY - 1 && place.maxY <= seen.maxY + 1
  }

  func scroll(to row: Int) {
    for _ in 0 ..< 2 {
      table?.scrollRowToVisible(row)
      host.layoutSubtreeIfNeeded()
    }
  }

  private func first<Found: NSView>(_ type: Found.Type, in view: NSView, where matches: (Found) -> Bool) -> Found? {
    if let found = view as? Found, matches(found) {
      return found
    }
    for subview in view.subviews {
      if let found = first(type, in: subview, where: matches) {
        return found
      }
    }
    return nil
  }
}
