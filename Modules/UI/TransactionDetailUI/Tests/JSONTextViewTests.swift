import AppKit
import CustomDump
import ProxyEngine
import SwiftUI
import Testing
@testable import TransactionDetailUI

@MainActor
@Suite(.serialized)
struct JSONTextViewTests {
  private static let order =
    #"{"id":"7f9c1a2b-44d1-4a0e","items":[{"id":1,"tags":["a"]},{"id":2},{"id":3}],"n":12,"say":"a \"b\" c","z":""}"#

  @Test
  func `a double-click in a string takes all between its quotes`() async throws {
    let viewer = try HostedJSON(Self.order)
    defer { viewer.close() }
    try await viewer.click("4a0e", count: 2)
    try await viewer.wait { $0.selected == "7f9c1a2b-44d1-4a0e" }
    try await viewer.click("say", count: 2)
    try await viewer.wait { $0.selected == "say" }
    try await viewer.click(" c", count: 2)
    try await viewer.wait { $0.selected == #"a \"b\" c"# }
    try await viewer.click("12", count: 2)
    try await viewer.wait { $0.selected == "12" }
  }

  @Test
  func `a drag that goes on from there takes whole strings at both ends`() throws {
    let viewer = try HostedJSON(Self.order)
    defer { viewer.close() }
    func words(_ first: String, to last: String? = nil, inside: Int = 0) throws -> String {
      let start = try viewer.range(of: first)
      let end = try last.map(viewer.range(of:)) ?? start
      let proposed = NSRange(location: start.location + inside, length: NSMaxRange(end) - start.location - inside)
      return viewer.string(in: viewer.textView.selectionRange(forProposedRange: proposed, granularity: .selectByWord))
    }
    #expect(try words("44d1") == "7f9c1a2b-44d1-4a0e")
    let index = try viewer.range(of: "44d1").location
    let atIndex = viewer.textView.selectionRange(
      forProposedRange: NSRange(location: index, length: 0),
      granularity: .selectByWord,
    )
    #expect(viewer.string(in: atIndex) == "7f9c1a2b-44d1-4a0e")
    #expect(try words("44d1", to: "4a0") == "7f9c1a2b-44d1-4a0e")
    #expect(try words("12", to: "sa") == "12,\n  \"say")
    let line = viewer.textView.selectionRange(
      forProposedRange: NSRange(location: index, length: 0),
      granularity: .selectByParagraph,
    )
    #expect(viewer.string(in: line) == "  \"id\" : \"7f9c1a2b-44d1-4a0e\",\n")
  }

  @Test
  func `a click on a folded branch opens it, and the rest of a double-click does nothing`() async throws {
    let viewer = try HostedJSON(Self.order)
    defer { viewer.close() }
    let whole = viewer.text
    viewer.coordinator.toggleFold(at: 2)
    #expect(viewer.text.contains(#""items" : [ ← 3 → ],"#))

    #expect(try viewer.takesActivatingClick("← 3"))
    try await viewer.click("← 3", count: 2)
    #expect(viewer.text == whole)
    #expect(viewer.selected == "")
    #expect(viewer.window.firstResponder === viewer.textView)
    #expect(try !viewer.takesActivatingClick("items"))
  }

  @Test
  func `a click beside a folded branch leaves it folded`() async throws {
    let viewer = try HostedJSON(Self.order)
    defer { viewer.close() }
    viewer.coordinator.toggleFold(at: 2)
    let folded = viewer.text
    try await viewer.click("items")
    try await viewer.click(at: viewer.point(of: "3 → ]").offset(x: 200))
    try await viewer.click("← 3", modifiers: .shift)
    #expect(viewer.text == folded)
  }

  @Test
  func `a press on a folded branch that moves selects text`() async throws {
    let viewer = try HostedJSON(Self.order)
    defer { viewer.close() }
    viewer.coordinator.toggleFold(at: 2)
    let folded = viewer.text
    try await viewer.drag(from: "← 3", to: "12")
    try await viewer.wait { $0.selected.hasPrefix("← 3 → ],\n  \"n\" : ") }
    #expect(viewer.text == folded)
  }

  @Test
  func `with ⌥ the branches beside it open too`() async throws {
    let viewer = try HostedJSON(Self.order)
    defer { viewer.close() }
    let whole = viewer.text
    viewer.coordinator.toggleFold(at: 3, withSiblings: true)
    expectNoDifference(
      viewer.text.components(separatedBy: "\n")[2 ... 6],
      [#"  "items" : ["#, "    { ← 2 → },", "    { ← 1 → },", "    { ← 1 → }", "  ],"],
    )
    try await viewer.click("← 2", modifiers: .option)
    #expect(viewer.text == whole)
  }

  @Test
  func `the whole width of the gutter folds a branch, and only where one opens`() async throws {
    let viewer = try HostedJSON(Self.order)
    defer { viewer.close() }
    let whole = viewer.text
    let items = try viewer.gutterPoint(of: "\"items\"")
    for x in [2, 20, viewer.ruler.bounds.maxX - 2] {
      try await viewer.click(at: NSPoint(x: x, y: items.y))
      #expect(viewer.text.contains("[ ← 3 → ]"), "at \(x)")
      try await viewer.click(at: NSPoint(x: x, y: items.y))
      #expect(viewer.text == whole, "at \(x)")
    }
    try await viewer.click(at: viewer.gutterPoint(of: "\"id\" : \"7f9c"))
    try await viewer.click(at: viewer.gutterPoint(of: "],"))
    #expect(viewer.text == whole)
    viewer.coordinator.toggleFold(at: 0)
    let folded = viewer.text
    try await viewer.click(at: NSPoint(x: 20, y: 20))
    #expect(viewer.text == folded)
  }

  @Test
  func `with ⌥ the gutter folds the branches beside it too`() async throws {
    let viewer = try HostedJSON(Self.order)
    defer { viewer.close() }
    let whole = viewer.text
    let second = try viewer.gutterPoint(of: "{\n      \"id\" : 2")
    try await viewer.click(at: second, modifiers: .option)
    #expect(viewer.text.components(separatedBy: "{ ← ").count == 4)
    try await viewer.click(at: viewer.gutterPoint(of: "{ ← 1 → },"), modifiers: .option)
    #expect(viewer.text == whole)
  }

  @Test
  func `the pointer darkens the line that a click folds`() throws {
    let viewer = try HostedJSON(Self.order)
    defer { viewer.close() }
    let items = try viewer.gutterPoint(of: "\"items\"")
    let quiet = try viewer.strength(ofLine: 2)
    try viewer.movePointer(to: items)
    #expect(viewer.ruler.pointedLine == 2)
    #expect(try viewer.strength(ofLine: 2) > quiet + 0.3)
    #expect(try viewer.strength(ofLine: 0) == quiet)
    try viewer.movePointer(to: viewer.gutterPoint(of: "\"n\""))
    #expect(viewer.ruler.pointedLine == nil)
    #expect(try viewer.strength(ofLine: 2) == quiet)
    try viewer.movePointer(to: items)
    try viewer.movePointer(to: nil)
    #expect(viewer.ruler.pointedLine == nil)
  }

  @Test
  func `the text that scrolls under a still pointer changes the line it is on`() throws {
    let members = (0 ..< 60).map { #""k\#($0 + 10)":{"v":\#($0)}"# }.joined(separator: ",")
    let viewer = try HostedJSON("{\(members)}")
    defer { viewer.close() }
    let pointer = try viewer.gutterPoint(of: "\"k11\"")
    try viewer.movePointer(to: pointer)
    #expect(viewer.ruler.pointedLine == 4)
    viewer.scroll(by: viewer.rowHeight * 3)
    viewer.draw()
    #expect(viewer.ruler.pointedLine == 7)
    viewer.scroll(by: viewer.rowHeight)
    viewer.draw()
    #expect(viewer.ruler.pointedLine == nil)
  }

  @Test
  func `a line keeps its height and the selection its text while the branches above it fold`() throws {
    let members = (0 ..< 400).map { #""k\#($0 + 1000)":{"v":"\#($0) is here"}"# }.joined(separator: ",")
    let viewer = try HostedJSON("{\(members)}")
    defer { viewer.close() }
    let line = 1 + 3 * 300
    try viewer.coordinator.scroll(to: BodyAnchor(offset: viewer.range(of: "\"k1300\"").location, distance: 90))
    let height = try #require(viewer.height(ofLine: line))
    #expect(abs(height - 90) < 1)
    let selection = try viewer.range(of: "k1301")
    viewer.textView.setSelectedRange(selection)

    viewer.coordinator.toggleFold(at: line)
    #expect(viewer.stands(line: line, at: height))
    #expect(viewer.selected == "k1301")
    viewer.coordinator.toggleFold(at: line)
    #expect(viewer.stands(line: line, at: height))

    viewer.coordinator.toggleFold(at: line, withSiblings: true)
    #expect(viewer.stands(line: line, at: height))
    #expect(viewer.selected == "k1301")
    viewer.coordinator.toggleFold(at: line, withSiblings: true)
    #expect(viewer.stands(line: line, at: height))
    #expect(viewer.selected == "k1301")
  }

  @Test
  func `a selection in what is folded becomes the caret on its line`() throws {
    let viewer = try HostedJSON(Self.order)
    defer { viewer.close() }
    try viewer.textView.setSelectedRange(viewer.range(of: "tags"))
    viewer.coordinator.toggleFold(at: 2)
    #expect(try viewer.textView.selectedRange() == NSRange(location: viewer.range(of: "  \"items\"").location, length: 0))
  }

  @Test
  func `opening the find bar opens every branch, and the line at the top and the selection stay`() throws {
    let members = (0 ..< 400).map { #""k\#($0 + 1000)":{"v":"\#($0) is here"}"# }.joined(separator: ",")
    let viewer = try HostedJSON("{\(members)}")
    defer { viewer.close() }
    let whole = viewer.text
    let start = try viewer.range(of: "\"k1300\"").location
    viewer.coordinator.toggleFold(at: 1, withSiblings: true)
    #expect(!viewer.text.contains("is here"))
    viewer.coordinator.scroll(to: BodyAnchor(offset: start, distance: 4))
    let line = try #require(viewer.lineAtTop)
    #expect(line == 1 + 3 * 299)
    let height = try #require(viewer.height(ofLine: line))
    try viewer.textView.setSelectedRange(viewer.range(of: "k1301"))

    viewer.openFindBar()
    #expect(viewer.isFindBarVisible)
    #expect(viewer.text == whole)
    expectNoDifference(viewer.coordinator.foldedLines, [])
    #expect(viewer.stands(line: line, at: height))
    #expect(viewer.selected == "k1301")
  }

  @Test
  func `a branch still folds by hand under the find bar, which folds none when it closes`() throws {
    let viewer = try HostedJSON(Self.order)
    defer { viewer.close() }
    let whole = viewer.text
    viewer.coordinator.toggleFold(at: 2)
    viewer.openFindBar()
    #expect(viewer.text == whole)
    viewer.coordinator.toggleFold(at: 2)
    #expect(viewer.isFindBarVisible)
    #expect(viewer.text.contains("[ ← 3 → ]"))
    viewer.coordinator.toggleFold(at: 2)
    viewer.textView.enclosingScrollView?.isFindBarVisible = false
    #expect(viewer.text == whole)
  }

  @Test
  func `the menu copies a line's value and its path`() throws {
    let viewer = try HostedJSON(#"{"a.b":[{"price":12345678901234567890}],"no":null,"url":"https://a.example/b","o":{"x":1}}"#)
    defer { viewer.close() }
    let copies = [
      ("price", "12345678901234567890", #".["a.b"][0].price"#),
      ("no", "null", ".no"),
      ("url", "https://a.example/b", ".url"),
      ("\"o\"", "{\n  \"x\" : 1\n}", ".o"),
    ]
    for (text, value, path) in copies {
      #expect(try viewer.copied(by: "Copy Value", at: text) == value)
      #expect(try viewer.copied(by: "Copy Path", at: text) == path)
    }
    let line = try #require(viewer.lineNumber(of: "\"o\""))
    viewer.coordinator.toggleFold(at: line)
    #expect(try viewer.copied(by: "Copy Value", at: "\"o\"") == "{\n  \"x\" : 1\n}")
    #expect(try viewer.coordinator.menuItems(atCharacter: viewer.range(of: "{").location).map(\.title) == ["Copy Value"])
    #expect(try viewer.copied(by: "Copy Value", at: "{") == viewer.coordinator.prepared?.source)
    #expect(try viewer.coordinator.menuItems(atCharacter: viewer.range(of: "],").location).isEmpty)
  }

  @Test
  func `a menu that was open while another body came copies from its own`() throws {
    let viewer = try HostedJSON(#"{"id":"first"}"#)
    defer { viewer.close() }
    let item = try #require(viewer.coordinator.menuItems(atCharacter: viewer.range(of: "first").location).first)
    viewer.coordinator.setContent(PreparedContent(prettyJSON: "{\n  \"id\" : \"second\"\n}"))
    #expect(try viewer.copied(by: item) == "first")
  }

  @Test
  func `VoiceOver folds the branch with the caret and copies from it`() throws {
    let viewer = try HostedJSON(Self.order)
    defer { viewer.close() }
    func actions(at text: String) throws -> [NSAccessibilityCustomAction] {
      try viewer.textView.setSelectedRange(NSRange(location: viewer.range(of: text).location, length: 0))
      return try #require(viewer.textView.accessibilityCustomActions())
    }
    #expect(try actions(at: "12").map(\.name) == ["Copy Value", "Copy Path"])
    #expect(try actions(at: "items").map(\.name) == ["Collapse items", "Copy Value", "Copy Path"])
    #expect(try actions(at: "items").first?.handler?() == true)
    #expect(viewer.text.contains("[ ← 3 → ]"))
    #expect(viewer.textView.accessibilityCustomActions()?.first?.name == "Expand items")
    #expect(viewer.textView.accessibilityCustomActions()?.first?.handler?() == true)

    #expect(try actions(at: "{\n      \"id\" : 2").map(\.name).prefix(2) == ["Collapse items[1]", "Collapse All Siblings"])
    #expect(try actions(at: "{\n      \"id\" : 2")[1].handler?() == true)
    #expect(viewer.text.components(separatedBy: "{ ← ").count == 4)
    #expect(viewer.textView.accessibilityCustomActions()?[1].name == "Expand All Siblings")
  }
}

@MainActor
private final class HostedJSON {
  let window: NSWindow
  let textView: JSONTextView
  let coordinator: JSONBodyView.Coordinator
  let ruler: JSONBodyRulerView

  init(_ json: String) throws {
    _ = NSApplication.shared
    let size = NSSize(width: 560, height: 420)
    let pretty = try #require(JSONPrettyPrinter.prettyPrint(Data(json.utf8)))
    let host = NSHostingView(
      rootView: JSONBodyView(document: .text(pretty)).frame(width: size.width, height: size.height)
    )
    window = NSWindow(
      contentRect: NSRect(origin: NSPoint(x: -4000, y: -4000), size: size),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.orderFrontRegardless()
    host.layoutSubtreeIfNeeded()
    func find<Kind: NSView>(_: Kind.Type, in view: NSView) -> Kind? {
      (view as? Kind) ?? view.subviews.lazy.compactMap { find(Kind.self, in: $0) }.first
    }
    textView = try #require(find(JSONTextView.self, in: host))
    coordinator = try #require(textView.coordinator)
    ruler = try #require(find(JSONBodyRulerView.self, in: host))
  }

  func close() {
    window.close()
  }

  var text: String {
    textView.string
  }

  var selected: String {
    string(in: textView.selectedRange())
  }

  func string(in range: NSRange) -> String {
    (textView.string as NSString).substring(with: range)
  }

  func range(of text: String) throws -> NSRange {
    let range = (textView.string as NSString).range(of: text)
    try #require(range.location != NSNotFound, "\(text)")
    return range
  }

  func lineNumber(of text: String) -> Int? {
    coordinator.prepared?.rawLines.firstIndex { $0.contains(text) }
  }

  var rowHeight: CGFloat {
    coordinator.row(ofLine: 0)?.height ?? 0
  }

  func height(ofLine line: Int) -> CGFloat? {
    guard let row = coordinator.row(ofLine: line), let clip = coordinator.scrollView?.contentView else { return nil }
    return row.minY - clip.bounds.minY
  }

  var lineAtTop: Int? {
    coordinator.prepared?.lines.line(at: coordinator.currentAnchor().offset)
  }

  func stands(line: Int, at expected: CGFloat) -> Bool {
    height(ofLine: line).map { abs($0 - expected) < 1 } ?? false
  }

  var isFindBarVisible: Bool {
    textView.enclosingScrollView?.isFindBarVisible == true
  }

  func openFindBar() {
    let sender = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    sender.tag = NSTextFinder.Action.showFindInterface.rawValue
    textView.performTextFinderAction(sender)
    window.contentView?.layoutSubtreeIfNeeded()
  }

  func scroll(by distance: CGFloat) {
    guard let scrollView = coordinator.scrollView else { return }
    let top = scrollView.contentView.bounds.minY + distance
    coordinator.lineLayout?.layOut(down: top + scrollView.contentView.bounds.height * 2)
    scrollView.scrollDocument(to: top)
  }

  @discardableResult
  func draw() -> NSBitmapImageRep? {
    guard let picture = ruler.bitmapImageRepForCachingDisplay(in: ruler.bounds) else { return nil }
    ruler.cacheDisplay(in: ruler.bounds, to: picture)
    return picture
  }

  func strength(ofLine line: Int) throws -> CGFloat {
    let picture = try #require(draw())
    let top = try #require(height(ofLine: line))
    let scale = CGFloat(picture.pixelsHigh) / ruler.bounds.height
    var strongest: CGFloat = 0
    for y in Int(top * scale) ..< Int((top + rowHeight) * scale) {
      for x in 0 ..< picture.pixelsWide {
        strongest = max(strongest, picture.colorAt(x: x, y: y)?.alphaComponent ?? 0)
      }
    }
    return strongest
  }

  func wait(
    until isTrue: (HostedJSON) -> Bool,
    sourceLocation: SourceLocation = #_sourceLocation,
  ) async throws {
    for _ in 0 ..< 250 {
      if isTrue(self) {
        return
      }
      deliver([])
      try await Task.sleep(for: .milliseconds(20))
    }
    Issue.record("selected \(selected)", sourceLocation: sourceLocation)
  }

  func point(of text: String) throws -> NSPoint {
    let manager = try #require(textView.layoutManager)
    let container = try #require(textView.textContainer)
    let glyph = try manager.glyphIndexForCharacter(at: range(of: text).location)
    let box = manager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container)
    let origin = textView.textContainerOrigin
    return textView.convert(NSPoint(x: box.midX + origin.x, y: box.midY + origin.y), to: nil)
  }

  func gutterPoint(of text: String) throws -> NSPoint {
    try NSPoint(x: 10, y: point(of: text).y)
  }

  func click(_ text: String, count: Int = 1, modifiers: NSEvent.ModifierFlags = []) async throws {
    try await click(at: point(of: text), count: count, modifiers: modifiers)
  }

  func click(at point: NSPoint, count: Int = 1, modifiers: NSEvent.ModifierFlags = []) async throws {
    for click in 1 ... count {
      deliver([
        event(.leftMouseDown, at: point, clicks: click, modifiers),
        event(.leftMouseUp, at: point, clicks: click, modifiers),
      ])
    }
    try await Task.sleep(for: .milliseconds(20))
  }

  func drag(from text: String, to end: String) async throws {
    let start = try point(of: text)
    let end = try point(of: end)
    let steps = (1 ... 6).map { step in
      event(
        .leftMouseDragged,
        at: NSPoint(
          x: start.x + (end.x - start.x) * CGFloat(step) / 6,
          y: start.y + (end.y - start.y) * CGFloat(step) / 6,
        ),
      )
    }
    deliver([event(.leftMouseDown, at: start)] + steps + [event(.leftMouseUp, at: end)])
  }

  func takesActivatingClick(_ text: String) throws -> Bool {
    let point = try point(of: text)
    let press = event(.leftMouseDown, at: point)
    NSApp.postEvent(press, atStart: true)
    let current = NSApp.nextEvent(matching: .leftMouseDown, until: .distantPast, inMode: .default, dequeue: true)
    #expect(current?.locationInWindow == point)
    return try #require(window.contentView?.hitTest(point)).acceptsFirstMouse(for: press)
  }

  func movePointer(to point: NSPoint?) throws {
    let area = try #require(ruler.trackingAreas.first { $0.options.contains([.mouseMoved, .mouseEnteredAndExited]) })
    let owner = try #require(area.owner as? NSResponder)
    guard let point else {
      try owner.mouseExited(with: #require(crossing(.mouseExited, at: NSPoint(x: -20, y: 0))))
      return
    }
    owner.mouseMoved(with: event(.mouseMoved, at: point))
  }

  private func crossing(_ type: NSEvent.EventType, at point: NSPoint) -> NSEvent? {
    NSEvent.enterExitEvent(
      with: type,
      location: point,
      modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber,
      context: nil,
      eventNumber: 0,
      trackingNumber: 0,
      userData: nil,
    )
  }

  private func event(
    _ type: NSEvent.EventType,
    at point: NSPoint,
    clicks: Int = 1,
    _ modifiers: NSEvent.ModifierFlags = [],
  ) -> NSEvent {
    NSEvent.mouseEvent(
      with: type,
      location: point,
      modifierFlags: modifiers,
      timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber,
      context: nil,
      eventNumber: 0,
      clickCount: clicks,
      pressure: 1,
    ) ?? NSEvent()
  }

  private func deliver(_ events: [NSEvent]) {
    for event in events {
      NSApp.postEvent(event, atStart: false)
    }
    while let next = NSApp.nextEvent(matching: .any, until: .distantPast, inMode: .default, dequeue: true) {
      NSApp.sendEvent(next)
    }
    window.contentView?.layoutSubtreeIfNeeded()
  }

  func copied(by title: String, at text: String) throws -> String? {
    let items = try coordinator.menuItems(atCharacter: range(of: text).location)
    return try copied(by: #require(items.first { $0.title == title }))
  }

  func copied(by item: NSMenuItem) throws -> String? {
    let pasteboard = NSPasteboard.withUniqueName()
    let general = TransactionCopyService.pasteboard
    TransactionCopyService.pasteboard = pasteboard
    defer {
      TransactionCopyService.pasteboard = general
      pasteboard.releaseGlobally()
    }
    _ = try #require(item.target).perform(#require(item.action))
    return pasteboard.string(forType: .string)
  }
}

extension NSPoint {
  fileprivate func offset(x: CGFloat) -> NSPoint {
    NSPoint(x: self.x + x, y: y)
  }
}
