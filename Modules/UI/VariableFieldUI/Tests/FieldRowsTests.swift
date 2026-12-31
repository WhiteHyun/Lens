import AppKit
import LensFoundation
import MotionUI
import SwiftUI
import Testing
@testable import VariableFieldUI

@MainActor
@Observable
private final class Box {
  var rows: [HeaderField]
  private(set) var shown: [HeaderField]
  var isLate = false
  var isEditable = true
  var source = 0
  var isCovered = false

  init(_ rows: [HeaderField]) {
    self.rows = rows
    shown = rows
  }

  func show() {
    shown = rows
  }

  func changed() {
    if !isLate {
      show()
    }
  }

  func list() -> FieldRows<HeaderField>.List {
    FieldRows.List(
      rows: { self.rows },
      isEmpty: { $0.name.isEmpty && $0.value.isEmpty },
      read: PastedFields.headers(in:),
      add: {
        guard self.isEditable else { return }
        self.rows.append(HeaderField(id: UUID()))
        self.changed()
      },
      remove: { id in
        self.rows.removeAll { $0.id == id }
        self.changed()
      },
      paste: { fields, id in
        self.rows.paste(fields, into: id) { id, field in
          HeaderField(id: id ?? UUID(), name: field.name, value: field.value)
        }
        self.changed()
      },
      swap: { step in
        step.apply(to: &self.rows)
        self.changed()
      },
      removeName: "Remove Header",
    )
  }
}

private struct Harness: View {
  @Bindable var box: Box
  let rows: FieldRows<HeaderField>

  var body: some View {
    ScrollView {
      VStack(spacing: 0) {
        ForEach(box.shown) { row in
          HStack {
            VariableTextField("Name", text: $box.rows[row: row.id, \.name, gone: ""], row: rows.name(of: row.id))
            VariableTextField("Value", text: $box.rows[row: row.id, \.value, gone: ""], row: rows.value(of: row.id))
          }
          .padding(.vertical, 2)
          .transition(.lensRow)
        }
      }
    }
    .fieldRows(rows, box.list(), source: box.source)
    .templateVariables(Fixture.variables)
    .disabled(box.isCovered)
    .frame(width: 360, height: 200)
  }
}

@MainActor
private final class Hosted {
  let box: Box
  let rows: FieldRows<HeaderField> = .init()
  let window: NSWindow

  init(_ pairs: [(String, String)]) async throws {
    _ = NSApplication.shared
    box = Box(pairs.map { HeaderField(id: UUID(), name: $0.0, value: $0.1) })
    window = QuietWindow(
      contentRect: NSRect(x: -10000, y: -10000, width: 360, height: 200),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: Harness(box: box, rows: rows))
    window.orderFrontRegardless()
    try await until("the rows are there") { self.fields.count == pairs.count * 2 }
  }

  isolated deinit {
    window.orderOut(nil)
  }

  var pairs: [String] {
    box.rows.map { "\($0.name)=\($0.value)" }
  }

  var fields: [VariableNSTextField] {
    var views = [window.contentView].compactMap(\.self)
    var fields = [VariableNSTextField]()
    while let view = views.popLast() {
      if let field = view as? VariableNSTextField {
        fields.append(field)
      }
      views += view.subviews
    }
    return fields.sorted { first, second in
      let first = first.convert(first.bounds, to: nil)
      let second = second.convert(second.bounds, to: nil)
      return first.midY == second.midY ? first.minX < second.minX : first.midY > second.midY
    }
  }

  var editor: VariableFieldEditor? {
    window.firstResponder as? VariableFieldEditor
  }

  var caret: String? {
    guard let field = editor?.owner, let row = field.coordinator?.parent.row else { return nil }
    let index = box.rows.firstIndex { AnyHashable($0.id) == row.row }
    return index.map { "\($0 + 1) \(row.part)" } ?? "gone"
  }

  var isCaretInSight: Bool {
    editor?.owner.map { $0.visibleRect.contains($0.bounds) } == true
  }

  func putCaret(_ row: Int, _ part: RowField.Part) throws {
    let id = box.rows[row - 1].id
    let field = try #require(fields.first { field in
      field.coordinator?.parent.row.map { $0.row == AnyHashable(id) && $0.part == part } == true
    })
    #expect(window.makeFirstResponder(field))
    editor?.selectedRange = NSRange(location: field.stringValue.utf16.count, length: 0)
  }

  func until(_ what: Comment, _ isReached: () -> Bool) async throws {
    let end = ContinuousClock.now + .seconds(20)
    while !isReached() {
      if ContinuousClock.now > end {
        Issue.record(what)
        return
      }
      try await Task.sleep(for: .milliseconds(5))
      window.contentView?.layoutSubtreeIfNeeded()
      runQueue()
    }
  }

  enum Key {
    case text(String)
    case enter
    case backspace
    case up
    case down
  }

  func type(_ keys: Key..., held: Bool = false) {
    for key in keys {
      switch key {
      case let .text(text): editor?.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
      case .enter: press("\r", 36, held: held)
      case .backspace: press("\u{7f}", 51, held: held)
      case .up: press("\u{f700}", 126, held: held)
      case .down: press("\u{f701}", 125, held: held)
      }
    }
  }

  func press(_ characters: String, _ keyCode: UInt16, held: Bool = false) {
    post(characters, keyCode, held: held)
    runQueue()
  }

  func post(_ characters: String, _ keyCode: UInt16, held: Bool = false) {
    let event = NSEvent.keyEvent(
      with: .keyDown,
      location: .zero,
      modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber,
      context: nil,
      characters: characters,
      charactersIgnoringModifiers: characters,
      isARepeat: held,
      keyCode: keyCode,
    )
    if let event {
      NSApp.postEvent(event, atStart: false)
    }
  }

  func runQueue() {
    let menu = NSApp.mainMenu
    NSApp.mainMenu = WindowKeys()
    defer { NSApp.mainMenu = menu }
    while let event = NSApp.nextEvent(matching: .keyDown, until: .now, inMode: .default, dequeue: true) {
      NSApp.sendEvent(event)
    }
  }

  @discardableResult
  func choose(_ command: String) -> String? {
    let item = NSMenuItem(title: command, action: Selector((command)), keyEquivalent: "")
    let responders = sequence(first: window.firstResponder ?? window, next: \.nextResponder)
    let target = responders.first { $0.responds(to: item.action) }
    guard (target as? any NSMenuItemValidation)?.validateMenuItem(item) == true else { return nil }
    _ = target?.tryToPerform(item.action!, with: item)
    return item.title
  }

  func paste(_ text: String) -> Bool {
    let pasteboard = NSPasteboard(name: NSPasteboard.Name("lens-field-rows-tests-\(UUID().uuidString)"))
    defer { pasteboard.releaseGlobally() }
    pasteboard.clearContents()
    pasteboard.setString(text, forType: .string)
    guard let editor else { return false }
    let isRead = editor.readSelection(from: pasteboard, type: .string)
    editor.didChangeText()
    return isRead
  }

  func nextTurn() async throws {
    try await Task.sleep(for: .milliseconds(20))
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

private final class QuietWindow: NSWindow {
  override func noResponder(for _: Selector) {
  }
}

@MainActor
struct FieldRowsTests {
  @Test
  func `three headers are typed with only Return between them`() async throws {
    let hosted = try await Hosted([("", "")])
    try hosted.putCaret(1, .name)
    hosted.type(.text("Accept"), .enter, .text("*/*"), .enter)
    hosted.type(.text("X-Tenant"), .enter, .text("a"), .enter)
    hosted.type(.text("Host"), .enter, .text("example.com"))
    #expect(hosted.pairs == ["Accept=*/*", "X-Tenant=a", "Host=example.com"])
    #expect(hosted.caret == "3 value")

    try await hosted.until("the rows have opened") {
      hosted.fields.count == 6 && Set(hosted.fields.map { $0.convert($0.bounds, to: nil).height }).count == 1
    }
    try await hosted.nextTurn()
    #expect(hosted.caret == "3 value")
    #expect(hosted.fields.map(\.stringValue) == ["Accept", "*/*", "X-Tenant", "a", "Host", "example.com"])
    hosted.type(.text(":80"))
    #expect(hosted.pairs.last == "Host=example.com:80")
  }

  @Test
  func `keys pressed before the new row's field is there wait for it`() async throws {
    let hosted = try await Hosted([("1", "2")])
    try hosted.putCaret(1, .value)
    hosted.box.isLate = true
    hosted.press("\r", 36)
    hosted.press("3", 20)
    hosted.press("\r", 36)
    hosted.press("4", 21)
    hosted.press("\r", 36)
    hosted.press("5", 23)
    #expect(hosted.pairs == ["1=2", "="])

    hosted.box.isLate = false
    hosted.box.show()
    try await hosted.until("the keys are typed") { hosted.pairs.last == "5=" }
    #expect(hosted.pairs == ["1=2", "3=4", "5="])
    #expect(hosted.caret == "3 name")
  }

  @Test
  func `keys for a field that never comes are typed in no other row`() async throws {
    let hosted = try await Hosted([("1", "2")])
    try hosted.putCaret(1, .value)
    hosted.box.isLate = true
    hosted.press("\r", 36)
    hosted.press("3", 20)
    try await hosted.until("the wait is over") { hosted.editor == nil }
    hosted.press("4", 21)
    #expect(hosted.pairs == ["1=2", "="])
  }

  @Test
  func `Add puts the caret in the new row's name, also where it wasn't before`() async throws {
    let hosted = try await Hosted([("Accept", "*/*")])
    hosted.rows.add()
    #expect(hosted.caret == "2 name")
    hosted.type(.text("Host"))
    #expect(hosted.pairs == ["Accept=*/*", "Host="])
  }

  @Test
  func `where no row can be added Return changes nothing`() async throws {
    let hosted = try await Hosted([("Accept", "*/*")])
    hosted.box.isEditable = false
    try hosted.putCaret(1, .value)
    hosted.type(.enter, .text("x"))
    #expect(hosted.pairs == ["Accept=*/*x"])
  }

  @Test
  func `Return in an empty last row takes it away and ends the list`() async throws {
    let hosted = try await Hosted([("Accept", "*/*"), ("", "")])
    try hosted.putCaret(2, .name)
    hosted.type(.enter, .text("x"))
    #expect(hosted.pairs == ["Accept=*/*"])
    #expect(hosted.caret == nil)
    #expect(hosted.window.undoManager?.canUndo == false)
  }

  @Test
  func `Return goes through an empty row that isn't the last`() async throws {
    let hosted = try await Hosted([("", ""), ("Accept", "*/*")])
    try hosted.putCaret(1, .name)
    hosted.type(.enter)
    #expect(hosted.caret == "1 value")
    hosted.type(.enter)
    #expect(hosted.caret == "2 name")
    #expect(hosted.pairs.count == 2)
  }

  @Test
  func `coming to a field with text puts the caret at its end`() async throws {
    let hosted = try await Hosted([("Accept", "*/*"), ("Host", "a")])
    try hosted.putCaret(1, .name)
    hosted.type(.enter, .text(";q=1"), .enter, .text("s"), .down, .up, .text("!"))
    #expect(hosted.pairs == ["Accept!=*/*;q=1", "Hosts=a"])
  }

  @Test
  func `Backspace in an empty row goes back to the value above`() async throws {
    let hosted = try await Hosted([("Accept", "*/*"), ("", ""), ("Host", "a")])
    try hosted.putCaret(2, .name)
    hosted.type(.backspace)
    #expect(hosted.pairs == ["Accept=*/*", "Host=a"])
    #expect(hosted.caret == "1 value")
    hosted.type(.text(", a"))
    #expect(hosted.pairs == ["Accept=*/*, a", "Host=a"])
  }

  @Test
  func `Backspace in an empty first row leaves the name under it alone`() async throws {
    let hosted = try await Hosted([("", ""), ("Host", "a")])
    try hosted.putCaret(1, .name)
    hosted.type(.backspace, .backspace, .backspace)
    #expect(hosted.pairs == ["Host=a"])
    #expect(hosted.caret == "1 name")
  }

  @Test
  func `Backspace is the field's own where there is something to delete`() async throws {
    let hosted = try await Hosted([("Accept", "*/*"), ("", "b"), ("Ab", "")])
    try hosted.putCaret(2, .name)
    hosted.type(.backspace)
    #expect(hosted.caret == "2 name")
    try hosted.putCaret(2, .value)
    hosted.type(.backspace, .backspace)
    #expect(hosted.caret == "2 value")
    try hosted.putCaret(3, .name)
    hosted.type(.backspace)
    #expect(hosted.pairs == ["Accept=*/*", "=", "A="])
  }

  @Test
  func `a held key takes one step`() async throws {
    let hosted = try await Hosted([("Accept", "*/*"), ("A", "")])
    try hosted.putCaret(2, .name)
    hosted.type(.backspace)
    hosted.type(.backspace, .backspace, held: true)
    #expect(hosted.pairs == ["Accept=*/*", "="])
    #expect(hosted.caret == "2 name")

    hosted.type(.backspace)
    hosted.type(.backspace, .backspace, held: true)
    #expect(hosted.pairs == ["Accept=*/*"])
    hosted.type(.backspace)
    hosted.type(.backspace, held: true)
    #expect(hosted.pairs == ["Accept=*"])

    hosted.type(.enter)
    hosted.type(.enter, .enter, held: true)
    #expect(hosted.pairs == ["Accept=*", "="])
    #expect(hosted.caret == "2 name")
  }

  @Test
  func `the arrows go to the same field above and below, and stop at the ends`() async throws {
    let hosted = try await Hosted([("a", "1"), ("b", "2"), ("c", "3")])
    try hosted.putCaret(2, .value)
    hosted.type(.up)
    #expect(hosted.caret == "1 value")
    hosted.type(.up)
    #expect(hosted.caret == "1 value")
    hosted.type(.down, .down, held: true)
    #expect(hosted.caret == "3 value")
    hosted.type(.down)
    #expect(hosted.caret == "3 value")
    #expect(hosted.pairs == ["a=1", "b=2", "c=3"])
  }

  @Test
  func `while the list of names is up these keys are the list's`() async throws {
    let hosted = try await Hosted([("Authorization", ""), ("Host", "a")])
    try hosted.putCaret(1, .value)
    hosted.type(.text("Bearer {{"), .down, .up, .text("to"), .enter)
    #expect(hosted.pairs.first == "Authorization=Bearer {{token}}")
    #expect(hosted.caret == "1 value")
    hosted.type(.enter)
    #expect(hosted.caret == "2 name")
  }

  @Test
  func `while a syllable is composed these keys are the input method's`() async throws {
    let hosted = try await Hosted([("a", ""), ("", "")])
    try hosted.putCaret(2, .name)
    let editor = try #require(hosted.editor)
    editor.setMarkedText(
      "한",
      selectedRange: NSRange(location: 1, length: 0),
      replacementRange: NSRange(location: NSNotFound, length: 0),
    )
    for command in [#selector(NSResponder.insertNewline(_:)), #selector(NSResponder.moveUp(_:))] {
      editor.doCommand(by: command)
      #expect(hosted.caret == "2 name")
      #expect(hosted.box.rows.count == 2)
    }
    editor.insertText("한", replacementRange: NSRange(location: NSNotFound, length: 0))
    editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
    #expect(hosted.pairs == ["a=", "한="])
    #expect(hosted.caret == "2 value")
  }

  @Test
  func `a pasted list fills rows from the empty one on, and is one step`() async throws {
    let hosted = try await Hosted([("Accept", "*/*"), ("", ""), ("Host", "a")])
    try hosted.putCaret(2, .name)
    #expect(hosted.paste("GET /v1 HTTP/1.1\r\nX-Tenant: a\r\nX-Trace: {{token}}\r\n\r\nX-Empty:\r\n"))
    let pasted = ["Accept=*/*", "X-Tenant=a", "X-Trace={{token}}", "X-Empty=", "Host=a"]
    #expect(hosted.pairs == pasted)
    #expect(hosted.caret == "4 value")
    hosted.type(.text("no"))
    try await hosted.nextTurn()

    #expect(hosted.choose("undo:")?.contains("Paste") == false)
    #expect(hosted.pairs == pasted)
    #expect(hosted.choose("undo:")?.contains("Paste") == true)
    #expect(hosted.pairs == ["Accept=*/*", "=", "Host=a"])
    #expect(hosted.caret == "2 name")
    #expect(hosted.choose("undo:") == nil)
    try await hosted.nextTurn()
    #expect(hosted.choose("redo:")?.contains("Paste") == true)
    #expect(hosted.pairs == pasted)
    try await hosted.until("the fields show it") {
      hosted.fields.map(\.stringValue).joined(separator: "|") == "Accept|*/*|X-Tenant|a|X-Trace|{{token}}|X-Empty||Host|a"
    }
  }

  @Test
  func `other text goes into the field, and so does a list where there is a name`() async throws {
    let hosted = try await Hosted([("", ""), ("X-", ""), ("", "a")])
    try hosted.putCaret(1, .name)
    #expect(hosted.paste("https://example.com/a?b=1"))
    try hosted.putCaret(2, .name)
    #expect(hosted.paste("Tenant: a"))
    try hosted.putCaret(3, .value)
    #expect(hosted.paste("Accept: */*"))
    #expect(hosted.pairs == ["https://example.com/a?b=1=", "X-Tenant: a=", "=aAccept: */*"])
    #expect(hosted.window.undoManager?.canUndo == false)
  }

  @Test
  func `the caret is in sight after rows were added below the edge`() async throws {
    let hosted = try await Hosted((1 ... 12).map { ("a\($0)", "1") })
    try hosted.putCaret(12, .value)
    hosted.type(.enter)
    #expect(hosted.caret == "13 name")
    try await hosted.until("the added row is in sight") { hosted.isCaretInSight }

    #expect(hosted.paste((1 ... 12).map { "b\($0): 2" }.joined(separator: "\n")))
    #expect(hosted.caret == "24 value")
    try await hosted.until("the end of the pasted list is in sight") { hosted.isCaretInSight }
  }

  @Test
  func `a removed row comes back in its place with its text`() async throws {
    let hosted = try await Hosted([("a", "1"), ("b", "2"), ("c", "3")])
    try hosted.putCaret(2, .value)
    hosted.type(.text("2"))
    hosted.rows.remove(hosted.box.rows[1].id)
    #expect(hosted.caret == nil)
    hosted.type(.text("x"))
    #expect(hosted.pairs == ["a=1", "c=3"])

    try await hosted.nextTurn()
    #expect(hosted.choose("undo:")?.contains("Remove Header") == true)
    #expect(hosted.pairs == ["a=1", "b=22", "c=3"])
    try await hosted.until("the row is back") {
      hosted.fields.map(\.stringValue) == ["a", "1", "b", "22", "c", "3"]
    }
    #expect(hosted.choose("redo:")?.contains("Remove Header") == true)
    #expect(hosted.pairs == ["a=1", "c=3"])
  }

  @Test
  func `what was typed in the field is undone before a row, and redone after it`() async throws {
    let hosted = try await Hosted([("a", "1"), ("b", "2")])
    try hosted.putCaret(1, .value)
    hosted.type(.text("0"))
    try await hosted.nextTurn()
    hosted.rows.remove(hosted.box.rows[1].id)
    try await hosted.nextTurn()
    #expect(hosted.pairs == ["a=10"])

    #expect(hosted.choose("undo:")?.contains("Remove Header") == false)
    #expect(hosted.pairs == ["a=1"])
    #expect(hosted.choose("undo:")?.contains("Remove Header") == true)
    #expect(hosted.pairs == ["a=1", "b=2"])
    #expect(hosted.choose("undo:") == nil)
    try await hosted.nextTurn()

    #expect(hosted.choose("redo:")?.contains("Remove Header") == true)
    #expect(hosted.pairs == ["a=1"])
    #expect(hosted.choose("redo:")?.contains("Remove Header") == false)
    #expect(hosted.pairs == ["a=10"])
  }

  @Test
  func `typing in a field the caret has left isn't undone`() async throws {
    let hosted = try await Hosted([("a", "1"), ("b", "2")])
    try hosted.putCaret(1, .value)
    hosted.type(.text("0"))
    hosted.rows.remove(hosted.box.rows[1].id)
    try hosted.putCaret(1, .name)
    try await hosted.nextTurn()
    #expect(hosted.choose("undo:")?.contains("Remove Header") == true)
    #expect(hosted.pairs == ["a=10", "b=2"])
    #expect(hosted.choose("undo:") == nil)
  }

  @Test
  func `steps are forgotten when the rows are another request's, and with the view`() async throws {
    let hosted = try await Hosted([("a", "1"), ("b", "2")])
    hosted.rows.remove(hosted.box.rows[1].id)
    try await hosted.nextTurn()
    #expect(hosted.window.undoManager?.canUndo == true)
    hosted.box.source += 1
    try await hosted.until("the steps are gone") { hosted.window.undoManager?.canUndo == false }

    hosted.rows.remove(hosted.box.rows[0].id)
    try await hosted.nextTurn()
    #expect(hosted.window.undoManager?.canUndo == true)
    hosted.window.contentView = nil
    #expect(hosted.window.undoManager?.canUndo == false)
  }

  @Test
  func `steps are forgotten while the page takes no input`() async throws {
    let hosted = try await Hosted([("a", "1"), ("b", "2")])
    hosted.rows.remove(hosted.box.rows[1].id)
    try await hosted.nextTurn()
    #expect(hosted.window.undoManager?.canUndo == true)
    hosted.box.isCovered = true
    try await hosted.until("the steps are gone") { hosted.window.undoManager?.canUndo == false }

    hosted.box.isCovered = false
    try await hosted.until("the page takes input again") { hosted.fields.allSatisfy(\.isEnabled) }
    hosted.rows.remove(hosted.box.rows[0].id)
    try await hosted.nextTurn()
    #expect(hosted.choose("undo:")?.contains("Remove Header") == true)
    #expect(hosted.pairs == ["a=1"])
  }

  @Test
  func `a row that is closing keeps its text and changes no other`() async throws {
    let hosted = try await Hosted([("a", "1"), ("b", "2")])
    let closing = try #require(hosted.fields.first)
    let coordinator = try #require(closing.coordinator)
    hosted.rows.remove(hosted.box.rows[0].id)
    hosted.window.contentView?.layoutSubtreeIfNeeded()
    #expect(closing.stringValue == "a")
    closing.stringValue = "typed late"
    coordinator.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: closing))
    #expect(hosted.pairs == ["b=2"])
  }
}
