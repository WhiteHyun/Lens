import AppKit
import SwiftUI
import Testing
@testable import CodeEditorUI

@MainActor
struct CodeEditorIndentationTests {
  @Test(arguments: [
    ("{\n\"a\": «true»\n}", "{\n  \"a\": «true»\n}"),
    ("one\nt«wo\nth»ree\nfour", "one\n  t«wo\n  th»ree\nfour"),
    ("«one\ntwo\n»three", "«  one\n  two\n»three"),
    ("one\n«two»", "one\n«  two»"),
    ("«one\n\ntwo»", "«  one\n\n  two»"),
    ("one\n«\n»two", "one\n«  \n»two"),
    ("«👩‍💻 one\r\nt»wo", "«  👩‍💻 one\r\n  t»wo"),
  ])
  func `Tab indents every selected line and keeps the selection`(before: String, after: String) {
    let start = Marked(before)
    let action = CodeEditorLogic.tabAction(in: start.text, selectedRange: start.selection)
    #expect(Marked(start.text, after: action).description == after)
  }

  @Test(arguments: [
    ("one\n    tw|o", "one\n  tw|o"),
    ("one\n |   two", "one\n|  two"),
    ("|  one", "|one"),
    ("  a «b» c", "a «b» c"),
    ("«  one\n two\nthree»", "«one\ntwo\nthree»"),
    ("  o«ne\n    t»wo", "o«ne\n  t»wo"),
    ("one\n « two»", "one\n«two»"),
    ("\t\tone|", "\tone|"),
    ("«  one\n  two\n»  three", "«one\ntwo\n»  three"),
  ])
  func `⇧Tab takes one step off them, or off the cursor's line`(before: String, after: String) throws {
    let start = Marked(before)
    let action = try #require(CodeEditorLogic.backtabAction(in: start.text, selectedRange: start.selection))
    #expect(Marked(start.text, after: action).description == after)
  }

  @Test(arguments: ["one|", "«one\ntwo»", "|", "«\n»"])
  func `⇧Tab does nothing where no line is indented`(text: String) {
    let start = Marked(text)
    #expect(CodeEditorLogic.backtabAction(in: start.text, selectedRange: start.selection) == nil)
  }

  @Test
  func `⇧Tab takes back what Tab did`() throws {
    let start = Marked("{\n  «\"a\": 1,\n\"b»\": 2\n}")
    let indented = Marked(start.text, after: CodeEditorLogic.tabAction(in: start.text, selectedRange: start.selection))
    let action = try #require(CodeEditorLogic.backtabAction(in: indented.text, selectedRange: indented.selection))
    #expect(Marked(indented.text, after: action).description == start.description)
  }
}

@MainActor
@Suite(.serialized)
struct CodeEditorKeyTests {
  @Test
  func `Tab on a selection is one step of undo and keeps it selected`() async throws {
    let editor = try await HostedEditor("one\ntwo\nthree")
    editor.select(1, 5)
    try editor.press(tab: [])
    #expect(editor.text == "  one\n  two\nthree")
    #expect(editor.box.text == editor.text)
    #expect(editor.textView.selectedRange() == NSRange(location: 3, length: 7))

    try await editor.nextEvent()
    try editor.press(tab: .shift)
    #expect(editor.text == "one\ntwo\nthree")
    #expect(editor.textView.selectedRange() == NSRange(location: 1, length: 5))

    try await editor.nextEvent()
    editor.undo()
    #expect(editor.text == "  one\n  two\nthree")
    editor.undo()
    #expect(editor.text == "one\ntwo\nthree")
    #expect(editor.box.text == editor.text)
    editor.redo()
    #expect(editor.text == "  one\n  two\nthree")
  }

  @Test
  func `undoing an indentation leaves what was typed before it`() async throws {
    let editor = try await HostedEditor("one\ntwo")
    editor.select(3, 0)
    editor.type("!")
    try await editor.nextEvent()
    editor.select(0, 8)
    try editor.press(tab: [])
    #expect(editor.text == "  one!\n  two")
    try await editor.nextEvent()
    editor.undo()
    #expect(editor.text == "one!\ntwo")
    #expect(editor.textView.selectedRange() == NSRange(location: 0, length: 8))
    editor.undo()
    #expect(editor.text == "one\ntwo")
  }

  @Test
  func `Tab at a cursor still inserts two spaces there`() async throws {
    let editor = try await HostedEditor("ab")
    editor.select(1, 0)
    try editor.press(tab: [])
    #expect(editor.text == "a  b")
    #expect(editor.textView.selectedRange() == NSRange(location: 3, length: 0))
  }

  @Test
  func `control and option leave Tab to the text view`() async throws {
    let editor = try await HostedEditor("one\ntwo")
    editor.select(0, 7)
    try editor.press(tab: .control)
    #expect(editor.text == "one\ntwo")
    try editor.press(tab: [.control, .shift])
    #expect(editor.text == "one\ntwo")
  }

  @Test
  func `Tab leaves an editor that can't be edited`() throws {
    let window = NSWindow(
      contentRect: NSRect(x: 200, y: 500, width: 400, height: 200),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    defer { window.close() }
    let textView = CodeNSTextView(frame: NSRect(x: 0, y: 20, width: 400, height: 180))
    let next = NSTextField(frame: NSRect(x: 0, y: 0, width: 80, height: 20))
    window.contentView?.addSubview(textView)
    window.contentView?.addSubview(next)
    textView.nextKeyView = next
    textView.string = "one\ntwo"
    textView.selectAll(nil)

    window.makeFirstResponder(textView)
    try textView.keyDown(with: .tab([], in: window))
    #expect(textView.string == "  one\n  two")
    #expect(window.firstResponder === textView)

    textView.isEditable = false
    try textView.keyDown(with: .tab([], in: window))
    #expect(textView.string == "  one\n  two")
    #expect(next.currentEditor() != nil)
  }
}

@MainActor
@Suite(.serialized)
struct CodeEditorRewriteTests {
  private let minified = #"{"a":1,"b":[true,"x y"]}"#

  @Test
  func `Format is one step of undo and keeps the cursor at its token`() async throws {
    let formatted = try #require(JSONBodyText.formatted(minified))
    let editor = try await HostedEditor(minified)
    editor.select(12, 0)
    #expect(editor.controller.rewrite(as: formatted, actionName: "Format"))
    #expect(editor.text == formatted)
    #expect(editor.box.text == formatted)
    let cursor = (formatted as NSString).range(of: "true").location
    #expect(editor.textView.selectedRange() == NSRange(location: cursor, length: 0))
    #expect(editor.textView.undoManager?.undoActionName == "Format")

    try await editor.nextEvent()
    editor.undo()
    #expect(editor.text == minified)
    #expect(editor.box.text == minified)
    #expect(editor.textView.selectedRange() == NSRange(location: 12, length: 0))

    editor.redo()
    #expect(editor.text == formatted)
    #expect(editor.box.text == formatted)
    #expect(editor.textView.selectedRange() == NSRange(location: cursor, length: 0))
  }

  @Test
  func `typing before and after Format is undone apart from it`() async throws {
    let editor = try await HostedEditor(#"{"a":1}"#)
    editor.select(6, 0)
    editor.type("2")
    try await editor.nextEvent()
    let formatted = try #require(JSONBodyText.formatted(editor.text))
    _ = editor.controller.rewrite(as: formatted, actionName: "Format")
    try await editor.nextEvent()
    editor.type("3")
    try await editor.nextEvent()
    #expect(editor.text == "{\n  \"a\": 123\n}")

    editor.undo()
    #expect(editor.text == formatted)
    editor.undo()
    #expect(editor.text == #"{"a":12}"#)
    editor.undo()
    #expect(editor.text == #"{"a":1}"#)
  }

  @Test
  func `a selection stays on what it covered`() async throws {
    let formatted = try #require(JSONBodyText.formatted(minified))
    let editor = try await HostedEditor(formatted)
    editor.select((formatted as NSString).range(of: "\"b\": [\n    true").location, "\"b\": [\n    true".utf16.count)
    _ = editor.controller.rewrite(as: minified, actionName: "Minify")
    #expect((editor.text as NSString).substring(with: editor.textView.selectedRange()) == #""b":[true"#)
  }

  @Test
  func `a text already in that form is no step`() async throws {
    let editor = try await HostedEditor(minified)
    _ = editor.controller.rewrite(as: minified, actionName: "Minify")
    #expect(editor.textView.undoManager?.canUndo != true)
  }

  @Test
  func `another body in the same editor can't be undone into the one before`() async throws {
    let editor = try await HostedEditor(#"{"a":1}"#)
    let formatted = try #require(JSONBodyText.formatted(editor.text))
    _ = editor.controller.rewrite(as: formatted, actionName: "Format")
    try await editor.nextEvent()
    editor.box.text = "[]"
    try await editor.nextEvent()
    #expect(editor.text == "[]")
    #expect(editor.textView.undoManager?.canUndo == false)
    editor.undo()
    #expect(editor.text == "[]")
    #expect(editor.box.text == "[]")
    editor.select(1, 0)
    editor.type("7")
    try await editor.nextEvent()
    editor.undo()
    #expect(editor.text == "[]")
  }

  @Test
  func `an editor that is gone leaves nothing to undo in its window`() async throws {
    let editor = try await HostedEditor(#"{"a":1}"#)
    let undoManager = try #require(editor.window.undoManager)
    editor.select(6, 0)
    editor.type("2")
    try await editor.nextEvent()
    let formatted = try #require(JSONBodyText.formatted(editor.text))
    _ = editor.controller.rewrite(as: formatted, actionName: "Format")
    try await editor.nextEvent()
    #expect(undoManager.canUndo)

    editor.box.isShown = false
    try await editor.nextEvent()
    #expect(editor.textView.window == nil)
    #expect(!undoManager.canUndo)
    #expect(!undoManager.canRedo)
  }

  @Test
  func `without an editor the buttons are told so`() {
    #expect(!CodeTextEditorController().rewrite(as: "[]", actionName: "Format"))
  }
}

struct JSONBodyTextOffsetTests {
  @Test(arguments: [
    ("{\"a\":1,|\"b\":2}", "{\n  \"a\": 1,\n  |\"b\": 2\n}"),
    ("{\"a\":1|,\"b\":2}", "{\n  \"a\": 1|,\n  \"b\": 2\n}"),
    ("{\"a|\":1,\"b\":2}", "{\n  \"a|\": 1,\n  \"b\": 2\n}"),
    ("|{\"a\":1}", "|{\n  \"a\": 1\n}"),
    ("{\"a\":1}|", "{\n  \"a\": 1\n}|"),
    ("{\"a\":12|}", "{\n  \"a\": 12|\n}"),
    ("{\"a\":[1|]}", "{\n  \"a\": [\n    1|\n  ]\n}"),
    ("{\"a\":[\"x\"|]}", "{\n  \"a\": [\n    \"x\"|\n  ]\n}"),
    ("[{\"a\":1}|]", "[\n  {\n    \"a\": 1\n  }|\n]"),
    ("{|\"a\":1}", "{\n  |\"a\": 1\n}"),
    ("{\"a\":|1}", "{\n  \"a\": |1\n}"),
    ("[|1]", "[\n  |1\n]"),
    ("{\"a\":\"1,|2\"}", "{\n  \"a\": \"1,|2\"\n}"),
    ("{\n  \"a\": 1,|\n  \"b\": 2\n}", "{\"a\":1,|\"b\":2}"),
    ("{\n  \"a\": 1,\n |  \"b\": 2\n}", "{\"a\":1,|\"b\":2}"),
    ("{\"a\": \"x  | \\\" y\"}", "{\"a\":\"x  | \\\" y\"}"),
    ("  |  [1]", "|[1]"),
    ("\n |  [1]", "|[1]"),
    ("[1]  \n|", "[1]|"),
  ])
  func `the cursor stays at its token`(before: String, after: String) {
    let start = Marked(before)
    let end = Marked(after)
    let offset = JSONBodyText.offset(start.selection.location, of: start.text, in: end.text)
    #expect(Marked(end.text, NSRange(location: offset, length: 0)).description == after)
  }

  @Test
  func `every place in one form is the same place in the other`() throws {
    let source = #"{"값":"한글 👩‍💻 x","a":[1, 2.0,[]], "emoji":{"🌿":null},"e":{}}"#
    let minified = try #require(JSONBodyText.minified(source))
    let formatted = try #require(JSONBodyText.formatted(source))
    for offset in 0 ... minified.utf16.count {
      let there = JSONBodyText.offset(offset, of: minified, in: formatted)
      #expect(JSONBodyText.offset(there, of: formatted, in: minified) == offset)
    }
  }
}

private struct Marked: CustomStringConvertible {
  let text: String
  let selection: NSRange

  init(_ marked: String) {
    var text = ""
    var start: Int?
    var end: Int?
    for character in marked {
      switch character {
      case "«":
        start = text.utf16.count

      case "»":
        end = text.utf16.count

      case "|":
        start = text.utf16.count
        end = start

      default:
        text.append(character)
      }
    }
    self.text = text
    let location = start ?? 0
    selection = NSRange(location: location, length: (end ?? location) - location)
  }

  init(_ text: String, _ selection: NSRange) {
    self.text = text
    self.selection = selection
  }

  init(_ text: String, after action: CodeEditorAction) {
    self.init(
      (text as NSString).replacingCharacters(in: action.replaceRange, with: action.replacement),
      action.selectedRange,
    )
  }

  var description: String {
    let marked = NSMutableString(string: text)
    if selection.length == 0 {
      marked.insert("|", at: selection.location)
    } else {
      marked.insert("»", at: NSMaxRange(selection))
      marked.insert("«", at: selection.location)
    }
    return marked as String
  }
}

@MainActor
private struct HostedEditor {
  @MainActor
  @Observable
  final class Box {
    var text: String
    var isShown = true

    init(_ text: String) {
      self.text = text
    }
  }

  private struct Harness: View {
    @Bindable var box: Box
    let controller: CodeTextEditorController

    var body: some View {
      if box.isShown {
        CodeTextEditor(text: $box.text, format: .json)
          .controlled(by: controller)
          .frame(width: 400, height: 200)
      }
    }
  }

  let box: Box
  let controller: CodeTextEditorController = .init()
  let window: NSWindow
  let textView: CodeNSTextView

  init(_ text: String) async throws {
    box = Box(text)
    window = NSWindow(
      contentRect: NSRect(x: 200, y: 500, width: 400, height: 200),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    let host = NSHostingView(rootView: Harness(box: box, controller: controller))
    window.contentView = host
    host.layoutSubtreeIfNeeded()
    try await Task.sleep(for: .milliseconds(50))
    textView = try #require(controller.textView)
    #expect(window.makeFirstResponder(textView))
  }

  var text: String {
    textView.string
  }

  func select(_ location: Int, _ length: Int) {
    textView.setSelectedRange(NSRange(location: location, length: length))
  }

  func type(_ text: String) {
    textView.insertText(text, replacementRange: textView.selectedRange())
  }

  func nextEvent() async throws {
    try await Task.sleep(for: .milliseconds(120))
  }

  func undo() {
    textView.undoManager?.undo()
  }

  func redo() {
    textView.undoManager?.redo()
  }

  func press(tab modifiers: NSEvent.ModifierFlags) throws {
    try textView.keyDown(with: .tab(modifiers, in: window))
  }
}

extension NSEvent {
  fileprivate static func tab(_ modifiers: ModifierFlags, in window: NSWindow) throws -> NSEvent {
    let characters = modifiers.contains(.shift) ? "\u{19}" : "\t"
    return try #require(keyEvent(
      with: .keyDown,
      location: .zero,
      modifierFlags: modifiers,
      timestamp: 0,
      windowNumber: window.windowNumber,
      context: nil,
      characters: characters,
      charactersIgnoringModifiers: characters,
      isARepeat: false,
      keyCode: 48,
    ))
  }
}
