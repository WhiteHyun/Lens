import AppKit
import DesignTokens
import LensFoundation
import SwiftUI
import SyntaxHighlightUI
import Testing
@testable import VariableFieldUI

@MainActor
enum Fixture {
  static let variables: TemplateVariables = .init(
    environmentName: "Staging",
    layers: [
      "token": .environment("Staging"),
      "tokenExpiry": .shared,
      "baseUrl": .shared,
    ],
    pending: ["session"],
  )

  private static var storages: [NSTextStorage] = []

  static func editor(_ text: String = "") -> (NSTextView, NSWindow) {
    let window = NSWindow(
      contentRect: NSRect(x: 200, y: 500, width: 400, height: 200),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    let storage = NSTextStorage()
    let layoutManager = NSLayoutManager()
    storage.addLayoutManager(layoutManager)
    let container = NSTextContainer(size: NSSize(width: 400, height: CGFloat.greatestFiniteMagnitude))
    layoutManager.addTextContainer(container)
    let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 200), textContainer: container)
    storages.append(storage)
    textView.allowsUndo = true
    textView.isRichText = false
    textView.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
    window.contentView?.addSubview(textView)
    window.makeFirstResponder(textView)
    textView.string = text
    textView.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
    return (textView, window)
  }

  static func drawnColors(in textView: NSTextView) -> [String: NSColor] {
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
}

@MainActor
struct VariableHighlightTests {
  @Test
  func `a name with a value takes the keyword color and one without the warning color`() {
    let (textView, _) = Fixture.editor("{{baseUrl}}/users/{{tokne}} {{a b}} {{open")
    VariableHighlight.apply(Fixture.variables, to: textView)
    let colors = Fixture.drawnColors(in: textView)
    #expect(colors == ["{{baseUrl}}": SyntaxRole.keyword.nsColor, "{{tokne}}": VariableHighlight.warningColor])
  }

  @Test
  func `a name only waiting for a value is not set`() {
    #expect(VariableHighlight.color(for: "session", in: Fixture.variables) == VariableHighlight.warningColor)
  }

  @Test
  func `the color is only drawn: the text keeps its own attributes`() throws {
    let (textView, _) = Fixture.editor("Bearer {{token}}")
    let storage = try #require(textView.textStorage)
    let before = NSAttributedString(attributedString: storage)
    VariableHighlight.apply(Fixture.variables, to: textView)
    #expect(storage.isEqual(to: before))
    #expect(textView.string == "Bearer {{token}}")
    #expect(textView.undoManager?.canUndo != true)
  }

  @Test
  func `colors follow the text and go when there are no variables`() {
    let (textView, _) = Fixture.editor("{{token}}")
    VariableHighlight.apply(Fixture.variables, to: textView)
    textView.string = "token"
    VariableHighlight.apply(Fixture.variables, to: textView)
    #expect(Fixture.drawnColors(in: textView).isEmpty)

    textView.string = "{{token}}"
    VariableHighlight.apply(Fixture.variables, to: textView)
    #expect(Fixture.drawnColors(in: textView).count == 1)
    VariableHighlight.apply(nil, to: textView)
    #expect(Fixture.drawnColors(in: textView).isEmpty)
  }

  @Test
  func `text being composed is not colored`() {
    let (textView, _) = Fixture.editor("{{token}} ")
    textView.setMarkedText(
      "{{한}}",
      selectedRange: NSRange(location: 5, length: 0),
      replacementRange: NSRange(location: 10, length: 0),
    )
    #expect(textView.hasMarkedText())
    VariableHighlight.apply(Fixture.variables, to: textView)
    #expect(textView.hasMarkedText())
    #expect(Fixture.drawnColors(in: textView)["{{token}}"] == SyntaxRole.keyword.nsColor)
    #expect(Fixture.drawnColors(in: textView)["{{한}}"] != VariableHighlight.warningColor)

    VariableHighlight.apply(nil, to: textView)
    #expect(textView.hasMarkedText())
  }

  @Test
  func `read-only text takes the same colors`() {
    let text = VariableHighlight.text("Bearer {{token}} {{tokne}}", variables: Fixture.variables)
    let colored = text.runs.compactMap { run in run.foregroundColor.map { (String(text[run.range].characters), $0) } }
    #expect(colored.map(\.0) == ["{{token}}", "{{tokne}}"])
    #expect(colored.map(\.1) == [SyntaxRole.keyword.color, Color.lensTextWarning])
    #expect(VariableHighlight.text("{{token}}", variables: nil).runs.allSatisfy { $0.foregroundColor == nil })
  }

  @Test
  func `the tooltip says the name and its layer, never a value`() {
    #expect(VariableHighlight.tooltip(for: "token", in: Fixture.variables) == "token · Staging")
    #expect(VariableHighlight.tooltip(for: "baseUrl", in: Fixture.variables) == "baseUrl · All Environments")
    #expect(VariableHighlight.tooltip(for: "tokne", in: Fixture.variables) == "Not set in Staging")
    #expect(VariableHighlight.tooltip(for: "tokne", in: TemplateVariables()) == "Not set")
  }

  @Test
  func `the variable under a character is found from the text around it`() {
    let long = String(repeating: "x", count: 5000) + "{{token}}" + String(repeating: "y", count: 5000)
    let text = long as NSString
    #expect(VariableHighlight.token(at: 5003, in: text) == VariableToken(
      name: "token",
      range: NSRange(location: 5000, length: 9),
    ))
    #expect(VariableHighlight.token(at: 4999, in: text) == nil)
    #expect(VariableHighlight.token(at: 5009, in: text) == nil)
    #expect(VariableHighlight.token(at: 20000, in: text) == nil)
  }
}
