import AppKit
import LensFoundation
import SwiftUI
import SyntaxHighlightUI
import Testing
import VariableFieldUI
@testable import CodeEditorUI

@MainActor
@Observable
private final class Box {
  var text: String
  var format: CodeEditorFormat
  var variables: TemplateVariables?
  var peerCarets: [Int] = []
  var onCaret: ((Int?, Bool) -> Void)?

  init(_ text: String, format: CodeEditorFormat, variables: TemplateVariables?) {
    self.text = text
    self.format = format
    self.variables = variables
  }
}

private struct Harness: View {
  @Bindable var box: Box

  var body: some View {
    CodeTextEditor(text: $box.text, format: box.format, peerCarets: box.peerCarets, onCaret: box.onCaret)
      .templateVariables(box.variables)
      .frame(width: 400, height: 200)
  }
}

@MainActor
private struct Hosted {
  static let variables: TemplateVariables = .init(
    environmentName: "Staging",
    layers: ["token": .environment("Staging"), "baseUrl": .shared],
  )

  static let notSetColor: NSColor = VariableHighlight.color(for: "unset", in: TemplateVariables())

  let box: Box
  let window: NSWindow
  let textView: CodeNSTextView

  init(_ text: String, format: CodeEditorFormat = .json, variables: TemplateVariables? = Hosted.variables) async throws {
    box = Box(text, format: format, variables: variables)
    window = NSWindow(
      contentRect: NSRect(x: 200, y: 500, width: 400, height: 200),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    let host = NSHostingView(rootView: Harness(box: box))
    host.frame = NSRect(x: 0, y: 0, width: 400, height: 200)
    window.contentView = host
    host.layoutSubtreeIfNeeded()
    try await Task.sleep(for: .milliseconds(50))
    textView = try #require(Self.textView(in: host))
    #expect(window.makeFirstResponder(textView))
    textView.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
  }

  private static func textView(in view: NSView) -> CodeNSTextView? {
    for subview in view.subviews {
      if let found = subview as? CodeNSTextView ?? textView(in: subview) {
        return found
      }
    }
    return nil
  }

  func settle() async throws {
    try await Task.sleep(for: .milliseconds(150))
  }

  var drawnColors: [String: NSColor] {
    guard let layoutManager = textView.layoutManager, let storage = textView.textStorage else { return [:] }
    var colors = [String: NSColor]()
    var location = 0
    while location < storage.length {
      var range = NSRange()
      let color = layoutManager.temporaryAttribute(.foregroundColor, atCharacterIndex: location, effectiveRange: &range)
      if let color = color as? NSColor {
        colors[storage.mutableString.substring(with: range)] = color
      }
      location = max(NSMaxRange(range), location + 1)
    }
    return colors
  }

  func press(_ characters: String, keyCode: UInt16) throws {
    let event = try #require(NSEvent.keyEvent(
      with: .keyDown,
      location: .zero,
      modifierFlags: [],
      timestamp: 0,
      windowNumber: window.windowNumber,
      context: nil,
      characters: characters,
      charactersIgnoringModifiers: characters,
      isARepeat: false,
      keyCode: keyCode,
    ))
    textView.keyDown(with: event)
  }

  func type(_ text: String) {
    textView.insertText(text, replacementRange: textView.selectedRange())
  }

  var isListUp: Bool {
    window.childWindows?.isEmpty == false
  }
}

private enum Key {
  static let brace: UInt16 = 33
  static let tab: UInt16 = 48
  static let returnKey: UInt16 = 36
  static let escape: UInt16 = 53
  static let down: UInt16 = 125
}

@MainActor
struct CodeEditorVariablesTests {
  @Test
  func `a shared editor draws a valid peer caret and defers marked Korean input`() async throws {
    let hosted = try await Hosted("A🚀Z", format: .text)
    let view = hosted.textView
    var caret: Int?
    var composing = false
    hosted.box.onCaret = { caret = $0; composing = $1 }
    try await hosted.settle()
    view.setSelectedRange(NSRange(location: 3, length: 0))
    try await hosted.settle()
    #expect(caret == 3)
    func image() throws -> Data {
      let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
      view.cacheDisplay(in: view.bounds, to: bitmap)
      return try #require(bitmap.tiffRepresentation)
    }
    let plain = try image()
    hosted.box.peerCarets = [1]
    try await hosted.settle()
    #expect(view.peerCarets == [1])
    let marked = try image()
    #expect(marked != plain)
    hosted.box.text = "👋A🚀Z"
    try await hosted.settle()
    #expect(view.selectedRange() == NSRange(location: 5, length: 0))
    view.setMarkedText("ㄱ", selectedRange: NSRange(location: 1, length: 0), replacementRange: view.selectedRange())
    view.didChangeText()
    try await hosted.settle()
    #expect(composing && caret == nil)
    #expect(view.hasMarkedText())
    view.insertText("가", replacementRange: view.markedRange())
    try await hosted.settle()
    #expect(!composing && caret == 6)
    #expect(hosted.box.text == "👋A🚀가Z")
    #expect(hosted.window.makeFirstResponder(nil))
    #expect(caret == nil)
  }

  @Test
  func `a variable in a JSON string takes the variable's color over the string's`() async throws {
    let hosted = try await Hosted(#"{"auth": "Bearer {{token}}", "id": "{{nope}}"}"#)
    #expect(hosted.drawnColors == [
      "{{token}}": SyntaxRole.keyword.nsColor,
      "{{nope}}": Hosted.notSetColor,
    ])
    let storage = try #require(hosted.textView.textStorage)
    #expect(storage.attribute(.foregroundColor, at: 20, effectiveRange: nil) as? NSColor == SyntaxRole.string.nsColor)
    #expect(hosted.box.text == #"{"auth": "Bearer {{token}}", "id": "{{nope}}"}"#)
  }

  @Test
  func `Form and Text bodies are colored too`() async throws {
    let form = try await Hosted("token={{token}}", format: .form)
    #expect(form.drawnColors == ["{{token}}": SyntaxRole.keyword.nsColor])
    let text = try await Hosted("hello {{baseUrl}}", format: .text)
    #expect(text.drawnColors == ["{{baseUrl}}": SyntaxRole.keyword.nsColor])
  }

  @Test
  func `an editor with no variables above it colors none`() async throws {
    let hosted = try await Hosted(#"{"a": "{{token}}"}"#, variables: nil)
    #expect(hosted.drawnColors.isEmpty)
    hosted.type("{{")
    #expect(!hosted.isListUp)
  }

  @Test
  func `colors follow what is typed and the variables`() async throws {
    let hosted = try await Hosted("{{token}}", format: .text)
    hosted.type(" {{baseUrl}}")
    try await hosted.settle()
    #expect(hosted.drawnColors.keys.sorted() == ["{{baseUrl}}", "{{token}}"])

    hosted.box.variables = TemplateVariables()
    try await hosted.settle()
    #expect(hosted.drawnColors["{{token}}"] == Hosted.notSetColor)
  }

  @Test
  func `two braces pair up and bring the list up; Return writes the pick`() async throws {
    let hosted = try await Hosted("", format: .text)
    try hosted.press("{", keyCode: Key.brace)
    #expect(!hosted.isListUp)
    try hosted.press("{", keyCode: Key.brace)
    #expect(hosted.textView.string == "{{}}")
    #expect(hosted.isListUp)

    hosted.type("to")
    #expect(hosted.isListUp)
    try hosted.press("\r", keyCode: Key.returnKey)
    #expect(hosted.textView.string == "{{token}}")
    #expect(hosted.textView.selectedRange() == NSRange(location: 9, length: 0))
    #expect(!hosted.isListUp)
    #expect(hosted.box.text == "{{token}}")
  }

  @Test
  func `Tab writes the pick, arrows move it, Esc closes the list only`() async throws {
    let hosted = try await Hosted("", format: .text)
    hosted.type("{{")
    #expect(hosted.isListUp)
    try hosted.press("\u{F701}", keyCode: Key.down)
    try hosted.press("\t", keyCode: Key.tab)
    #expect(hosted.textView.string == "{{token}}")

    hosted.type(" {{")
    #expect(hosted.isListUp)
    try hosted.press("\u{1B}", keyCode: Key.escape)
    #expect(!hosted.isListUp)
    #expect(hosted.textView.string == "{{token}} {{")
  }

  @Test
  func `with the list closed the keys are the editor's`() async throws {
    let hosted = try await Hosted("ab", format: .text)
    try hosted.press("\r", keyCode: Key.returnKey)
    #expect(hosted.textView.string == "ab\n")
    try hosted.press("\t", keyCode: Key.tab)
    #expect(hosted.textView.string.hasPrefix("ab\n"))
    #expect(hosted.textView.string != "ab\n")
  }

  @Test
  func `leaving the editor closes the list`() async throws {
    let hosted = try await Hosted("", format: .text)
    hosted.type("{{")
    #expect(hosted.isListUp)
    #expect(hosted.window.makeFirstResponder(nil))
    #expect(!hosted.isListUp)
  }

  @Test
  func `keys go to text being composed, not to the editor's own handling`() async throws {
    let hosted = try await Hosted("ab", format: .text)
    hosted.textView.setMarkedText(
      "か",
      selectedRange: NSRange(location: 1, length: 0),
      replacementRange: NSRange(location: 2, length: 0),
    )
    try hosted.press("\t", keyCode: Key.tab)
    #expect(!hosted.textView.string.contains("  "))
  }

  @Test
  func `text being composed is not recolored`() async throws {
    let hosted = try await Hosted(#"{"a": "{{token}}"}"#)
    let end = (hosted.textView.string as NSString).length
    hosted.textView.setMarkedText(
      "한",
      selectedRange: NSRange(location: 1, length: 0),
      replacementRange: NSRange(location: end, length: 0),
    )
    hosted.textView.didChangeText()
    try await hosted.settle()
    #expect(hosted.textView.hasMarkedText())
  }
}
