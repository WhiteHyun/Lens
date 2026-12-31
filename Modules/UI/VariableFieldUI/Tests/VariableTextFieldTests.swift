import AppKit
import LensFoundation
import SwiftUI
import SyntaxHighlightUI
import Testing
@testable import VariableFieldUI

@MainActor
@Observable
private final class Box {
  var name = ""
  var value = ""
  var source = ""
  var plain = ""
  var isNameFocused = false
  var submitCount = 0
  var isEnabled = true
  var variables: TemplateVariables? = Fixture.variables
}

private struct Harness: View {
  @Bindable var box: Box

  var body: some View {
    VStack {
      VariableTextField(
        "Name",
        text: $box.name,
        isFocused: $box.isNameFocused,
        accessibilityIdentifier: "nameField",
        onSubmit: { box.submitCount += 1 },
      )
      VariableTextField("Value", text: $box.value, style: .plain)
      VariableTextField("Source", text: $box.source, prompt: "$.data.token", accessibilityIdentifier: "exampleField")
      TextField("Plain", text: $box.plain)
    }
    .disabled(!box.isEnabled)
    .templateVariables(box.variables)
    .frame(width: 320)
    .padding()
  }
}

@MainActor
private struct Hosted {
  let box: Box = .init()
  let window: NSWindow
  let name: VariableNSTextField
  let value: VariableNSTextField
  let example: VariableNSTextField
  let plain: NSTextField

  init() async throws {
    window = NSWindow(
      contentRect: NSRect(x: 200, y: 500, width: 360, height: 160),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    let host = NSHostingView(rootView: Harness(box: box))
    host.frame = NSRect(x: 0, y: 0, width: 360, height: 160)
    window.contentView = host
    try await Self.settle(host)
    let fields = Self.textFields(in: host)
    let variableFields = fields.compactMap { $0 as? VariableNSTextField }
    let name = try #require(variableFields.first { $0.accessibilityIdentifier() == "nameField" })
    self.name = name
    let example = try #require(variableFields.first { $0.accessibilityIdentifier() == "exampleField" })
    self.example = example
    value = try #require(variableFields.first { $0 !== name && $0 !== example })
    plain = try #require(fields.first { !($0 is VariableNSTextField) })
  }

  private static func settle(_ view: NSView) async throws {
    for _ in 0 ..< 5 {
      view.layoutSubtreeIfNeeded()
      try await Task.sleep(for: .milliseconds(10))
    }
  }

  private static func textFields(in view: NSView) -> [NSTextField] {
    view.subviews.flatMap { subview in
      ((subview as? NSTextField).map { [$0] } ?? []) + textFields(in: subview)
    }
  }

  func settle() async throws {
    try await Self.settle(#require(window.contentView))
  }

  func edit(_ field: NSTextField) throws -> NSTextView {
    #expect(window.makeFirstResponder(field))
    return try #require(field.currentEditor() as? NSTextView)
  }

  func type(_ text: String, in editor: NSTextView) {
    editor.insertText(text, replacementRange: editor.selectedRange())
  }
}

@MainActor
struct VariableTextFieldTests {
  @Test
  func `a field that isn't edited draws its variables colored and keeps its text`() async throws {
    let hosted = try await Hosted()
    hosted.box.name = "Bearer {{token}} {{tokne}}"
    try await hosted.settle()
    let drawn = hosted.name.attributedStringValue
    #expect(hosted.name.stringValue == "Bearer {{token}} {{tokne}}")
    #expect(drawn.attribute(.foregroundColor, at: 8, effectiveRange: nil) as? NSColor == SyntaxRole.keyword.nsColor)
    #expect(drawn.attribute(.foregroundColor, at: 18, effectiveRange: nil) as? NSColor == VariableHighlight.warningColor)
    #expect(drawn.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == .controlTextColor)
    #expect(drawn.attribute(.font, at: 8, effectiveRange: nil) as? NSFont == VariableTextField.font)
  }

  @Test
  func `the colors follow the variables, and a disabled field has none`() async throws {
    let hosted = try await Hosted()
    hosted.box.name = "{{token}}"
    try await hosted.settle()
    hosted.box.variables = TemplateVariables()
    try await hosted.settle()
    let color = hosted.name.attributedStringValue.attribute(.foregroundColor, at: 2, effectiveRange: nil)
    #expect(color as? NSColor == VariableHighlight.warningColor)

    hosted.box.variables = nil
    try await hosted.settle()
    #expect(hosted.name.attributedStringValue.attribute(.foregroundColor, at: 2, effectiveRange: nil) as? NSColor
      != VariableHighlight.warningColor)

    hosted.box.variables = Fixture.variables
    hosted.box.isEnabled = false
    try await hosted.settle()
    #expect(!hosted.name.isEnabled)
    #expect(hosted.name.attributedStringValue.attribute(.foregroundColor, at: 2, effectiveRange: nil) as? NSColor
      != SyntaxRole.keyword.nsColor)
  }

  @Test
  func `while edited the colors are only drawn, and typing reaches the binding`() async throws {
    let hosted = try await Hosted()
    hosted.box.name = "Bearer {{token}}"
    try await hosted.settle()
    let editor = try hosted.edit(hosted.name)
    try await hosted.settle()
    #expect(hosted.box.isNameFocused)
    #expect(Fixture.drawnColors(in: editor) == ["{{token}}": SyntaxRole.keyword.nsColor])
    let storage = try #require(editor.textStorage)
    #expect(storage.attribute(.foregroundColor, at: 8, effectiveRange: nil) as? NSColor != SyntaxRole.keyword.nsColor)

    editor.setSelectedRange(NSRange(location: storage.length, length: 0))
    hosted.type(" {{nope}}", in: editor)
    #expect(hosted.box.name == "Bearer {{token}} {{nope}}")
    #expect(Fixture.drawnColors(in: editor)["{{nope}}"] == VariableHighlight.warningColor)

    #expect(hosted.window.makeFirstResponder(nil))
    try await hosted.settle()
    #expect(!hosted.box.isNameFocused)
    #expect(hosted.name.stringValue == "Bearer {{token}} {{nope}}")
    let drawn = hosted.name.attributedStringValue
    #expect(drawn.attribute(.foregroundColor, at: 8, effectiveRange: nil) as? NSColor == SyntaxRole.keyword.nsColor)
  }

  @Test
  func `each field edits in an editor of its own`() async throws {
    let hosted = try await Hosted()
    let nameEditor = try hosted.edit(hosted.name)
    let valueEditor = try hosted.edit(hosted.value)
    let plainEditor = try hosted.edit(hosted.plain)
    #expect(nameEditor !== valueEditor)
    #expect(plainEditor !== nameEditor && plainEditor !== valueEditor)
    #expect(nameEditor is VariableFieldEditor)
  }

  @Test
  func `Return writes the picked name while the list is up, and submits when it isn't`() async throws {
    let hosted = try await Hosted()
    let editor = try hosted.edit(hosted.name)
    hosted.type("{{to", in: editor)
    editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
    #expect(hosted.box.name == "{{token}}")
    #expect(hosted.box.submitCount == 0)
    #expect(hosted.name.currentEditor() != nil)

    editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
    #expect(hosted.box.submitCount == 1)
    #expect(hosted.box.name == "{{token}}")

    try await hosted.settle()
    #expect(hosted.box.isNameFocused)
    let kept = try #require(hosted.name.currentEditor() as? NSTextView)
    #expect(Fixture.drawnColors(in: kept) == ["{{token}}": SyntaxRole.keyword.nsColor])
  }

  @Test
  func `Esc closes the list and keeps the field edited`() async throws {
    let hosted = try await Hosted()
    let editor = try hosted.edit(hosted.name)
    hosted.type("{{to", in: editor)
    editor.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
    #expect(hosted.name.currentEditor() === editor)
    #expect(hosted.box.name == "{{to")
    editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
    #expect(hosted.box.submitCount == 1)
    #expect(hosted.box.name == "{{to")
  }

  @Test
  func `picking is one step of the undo history`() async throws {
    let hosted = try await Hosted()
    let editor = try hosted.edit(hosted.name)
    hosted.type("Bearer {{to", in: editor)
    try await hosted.settle()
    editor.doCommand(by: #selector(NSResponder.insertTab(_:)))
    #expect(hosted.box.name == "Bearer {{token}}")
    #expect(hosted.name.currentEditor() === editor)
    editor.undoManager?.undo()
    #expect(hosted.box.name == "Bearer {{to")
  }

  @Test
  func `what is typed is undone in the field, and only while the caret is in it`() async throws {
    let hosted = try await Hosted()
    hosted.box.name = "a"
    try await hosted.settle()
    let editor = try hosted.edit(hosted.name)
    editor.setSelectedRange(NSRange(location: 1, length: 0))
    hosted.type("b", in: editor)
    try await hosted.settle()
    #expect(hosted.window.undoManager?.canUndo == false)
    #expect(editor.tryToPerform(#selector(VariableFieldEditor.undo(_:)), with: nil))
    #expect(hosted.box.name == "a")
    #expect(editor.tryToPerform(#selector(VariableFieldEditor.redo(_:)), with: nil))
    #expect(hosted.box.name == "ab")

    hosted.box.name = "cd"
    try await hosted.settle()
    #expect(editor.string == "cd")
    #expect(editor.tryToPerform(#selector(VariableFieldEditor.undo(_:)), with: nil))
    #expect(hosted.box.name == "cd")

    hosted.type("e", in: editor)
    let typed = hosted.box.name
    #expect(hosted.window.makeFirstResponder(hosted.value))
    try await hosted.settle()
    let next = try #require(hosted.value.currentEditor())
    #expect(next.tryToPerform(#selector(VariableFieldEditor.undo(_:)), with: nil))
    #expect(hosted.window.makeFirstResponder(hosted.name))
    try await hosted.settle()
    #expect(editor.tryToPerform(#selector(VariableFieldEditor.undo(_:)), with: nil))
    #expect(hosted.box.name == typed)
  }

  @Test
  func `typing cut short by the field being hidden can still be undone when it is back`() async throws {
    let hosted = try await Hosted()
    let content = try #require(hosted.window.contentView)
    hosted.box.name = "a"
    try await hosted.settle()
    let editor = try hosted.edit(hosted.name)
    editor.setSelectedRange(NSRange(location: 1, length: 0))
    hosted.type("b", in: editor)
    try await hosted.settle()

    content.isHidden = true
    #expect(hosted.name.currentEditor() == nil)
    content.isHidden = false
    #expect(hosted.window.makeFirstResponder(hosted.name))
    #expect(editor.tryToPerform(#selector(VariableFieldEditor.undo(_:)), with: nil))
    #expect(hosted.box.name == "a")
    #expect(editor.tryToPerform(#selector(VariableFieldEditor.redo(_:)), with: nil))
    #expect(hosted.box.name == "ab")

    content.isHidden = true
    hosted.box.name = "xyz"
    try await hosted.settle()
    content.isHidden = false
    #expect(hosted.window.makeFirstResponder(hosted.name))
    #expect(editor.tryToPerform(#selector(VariableFieldEditor.undo(_:)), with: nil))
    #expect(hosted.box.name == "xyz")
  }

  @Test
  func `a field hidden with the keys in it still counts as having them, until it is back without`() async throws {
    let hosted = try await Hosted()
    let content = try #require(hosted.window.contentView)
    _ = try hosted.edit(hosted.name)
    try await hosted.settle()
    #expect(hosted.box.isNameFocused)

    content.isHidden = true
    try await hosted.settle()
    #expect(hosted.name.currentEditor() == nil)
    #expect(hosted.box.isNameFocused)
    content.isHidden = false
    #expect(hosted.window.makeFirstResponder(hosted.name))
    try await hosted.settle()
    #expect(hosted.box.isNameFocused)

    content.isHidden = true
    try await hosted.settle()
    content.isHidden = false
    try await hosted.settle()
    #expect(!hosted.box.isNameFocused)
    #expect(hosted.name.currentEditor() == nil)
  }

  @Test
  func `hiding the field closes its list`() async throws {
    let hosted = try await Hosted()
    let editor = try hosted.edit(hosted.name)
    hosted.type("{{", in: editor)
    #expect(hosted.window.childWindows?.count == 1)
    try #require(hosted.window.contentView).isHidden = true
    #expect(hosted.window.childWindows?.isEmpty != false)
  }

  @Test
  func `Tab moves to the next field when the list isn't up`() async throws {
    let hosted = try await Hosted()
    let editor = try hosted.edit(hosted.name)
    hosted.type("x", in: editor)
    editor.doCommand(by: #selector(NSResponder.insertTab(_:)))
    #expect(hosted.box.name == "x")
    #expect(hosted.value.currentEditor() != nil)
  }

  @Test
  func `leaving the field closes the list`() async throws {
    let hosted = try await Hosted()
    let editor = try hosted.edit(hosted.name)
    hosted.type("{{", in: editor)
    #expect(hosted.window.childWindows?.count == 1)
    #expect(hosted.window.makeFirstResponder(hosted.value))
    #expect(hosted.window.childWindows?.isEmpty != false)
  }

  @Test
  func `composing in the field is not broken by the colors`() async throws {
    let hosted = try await Hosted()
    hosted.box.name = "{{token}} "
    try await hosted.settle()
    let editor = try hosted.edit(hosted.name)
    editor.setSelectedRange(NSRange(location: 10, length: 0))
    editor.setMarkedText("한", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: 10, length: 0))
    #expect(editor.hasMarkedText())
    editor.didChangeText()
    #expect(editor.hasMarkedText())
    #expect(Fixture.drawnColors(in: editor)["{{token}}"] == SyntaxRole.keyword.nsColor)
  }

  @Test
  func `pasted lines reach the binding as a TextField's do`() async throws {
    let pasteboard = NSPasteboard(name: NSPasteboard.Name("lens-variable-field-tests-\(UUID().uuidString)"))
    defer { pasteboard.releaseGlobally() }
    let curl = "curl -X POST \\\n  'https://api.example.com/users' \\\n  -H 'Authorization: Bearer {{token}}'\n"
    pasteboard.clearContents()
    pasteboard.setString(curl, forType: .string)

    let hosted = try await Hosted()
    let plainEditor = try hosted.edit(hosted.plain)
    #expect(plainEditor.readSelection(from: pasteboard, type: .string))
    plainEditor.didChangeText()
    try await hosted.settle()

    let editor = try hosted.edit(hosted.name)
    #expect(editor.readSelection(from: pasteboard, type: .string))
    editor.didChangeText()
    try await hosted.settle()

    #expect(!hosted.box.plain.isEmpty)
    #expect(hosted.box.name == hosted.box.plain)
  }

  @Test
  func `setting isFocused gives the field the keys`() async throws {
    let hosted = try await Hosted()
    #expect(hosted.name.currentEditor() == nil)
    hosted.box.isNameFocused = true
    try await hosted.settle()
    #expect(hosted.name.currentEditor() != nil)
    hosted.box.isNameFocused = false
    try await hosted.settle()
    #expect(hosted.name.currentEditor() == nil)
  }

  @Test
  func `pasted lines don't make the field taller`() async throws {
    let hosted = try await Hosted()
    let height = hosted.name.frame.height
    hosted.box.name = "curl \\\n  https://api.example.com\n  -H 'A: b'"
    try await hosted.settle()
    #expect(hosted.name.frame.height == height)
    #expect(height > 0)
  }

  @Test
  func `the placeholder is the field's name for VoiceOver`() async throws {
    let hosted = try await Hosted()
    #expect(hosted.name.placeholderString == "Name")
    #expect(hosted.name.accessibilityLabel() == "Name")
    #expect(hosted.value.placeholderString == "Value")
    #expect(hosted.example.placeholderString == "$.data.token")
    #expect(hosted.example.accessibilityLabel() == "Source")
  }

  @Test
  func `variables drawn in a field that isn't edited are found under the pointer`() async throws {
    let hosted = try await Hosted()
    hosted.box.name = "Bearer {{token}}"
    try await hosted.settle()
    let rects = hosted.name.idleVariableRects()
    #expect(rects.map(\.name) == ["token"])
    let characterWidth = ("0" as NSString).size(withAttributes: [.font: VariableTextField.font]).width
    #expect(abs(rects[0].rect.width - characterWidth * 9) < 0.5)
    #expect(rects[0].rect.minX > characterWidth * 7)
  }
}
