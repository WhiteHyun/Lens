import SwiftUI
import Testing
@testable import SyntaxHighlightUI

@MainActor
struct JSONSyntaxHighlighterTests {
  private func foregroundColor(in attrStr: NSAttributedString, at offset: Int) -> NSColor? {
    guard offset < attrStr.length else { return nil }
    return attrStr.attribute(.foregroundColor, at: offset, effectiveRange: nil) as? NSColor
  }

  private func isBold(in attrStr: NSAttributedString, at offset: Int) -> Bool {
    guard offset < attrStr.length else { return false }
    guard let font = attrStr.attribute(.font, at: offset, effectiveRange: nil) as? NSFont else {
      return false
    }
    return font.fontDescriptor.symbolicTraits.contains(.bold)
  }

  @Test
  func `simple object highlighting`() {
    let json = """
      {
        "name": "John",
        "age": 30
      }
      """
    let result = JSONSyntaxHighlighter.highlight(json)

    #expect(result.length > 0)
    #expect(result.string == json)
  }

  @Test
  func `key is bold`() {
    let json = """
      {
        "name": "John"
      }
      """
    let result = JSONSyntaxHighlighter.highlight(json)
    let nsString = result.string as NSString
    let keyRange = nsString.range(of: "\"name\"")
    #expect(keyRange.location != NSNotFound)
    #expect(isBold(in: result, at: keyRange.location))
  }

  @Test
  func `string value color`() {
    let json = """
      {
        "key": "value"
      }
      """
    let result = JSONSyntaxHighlighter.highlight(json)
    let nsString = result.string as NSString
    let valueRange = nsString.range(of: "\"value\"")
    #expect(valueRange.location != NSNotFound)

    let color = foregroundColor(in: result, at: valueRange.location)
    #expect(color != nil)
    #expect(!isBold(in: result, at: valueRange.location))
  }

  @Test
  func `number color`() {
    let json = """
      {
        "count": 42
      }
      """
    let result = JSONSyntaxHighlighter.highlight(json)
    let nsString = result.string as NSString
    let numRange = nsString.range(of: "42")
    #expect(numRange.location != NSNotFound)

    let color = foregroundColor(in: result, at: numRange.location)
    #expect(color != nil)
    #expect(!isBold(in: result, at: numRange.location))
  }

  @Test
  func `escaped quotes and colons only style actual keys`() {
    let source = #"{"a\"🌿"  : "not \"key\": true", "nested":{"b":null}}"#
    let result = JSONSyntaxHighlighter.highlight(source)
    let text = source as NSString
    let key = text.range(of: "a").location
    let colon = text.range(of: ":").location
    let value = text.range(of: "key").location
    let nested = text.range(of: "b").location
    #expect(isBold(in: result, at: key))
    #expect(isBold(in: result, at: nested))
    #expect(!isBold(in: result, at: value))
    #expect(!isBold(in: result, at: colon))
    #expect(foregroundColor(in: result, at: colon) == SyntaxRole.punctuation.nsColor)
    #expect(foregroundColor(in: result, at: colon - 1) == SyntaxRole.plain.nsColor)
    #expect(foregroundColor(in: result, at: value) == SyntaxRole.string.nsColor)
  }

  @Test
  func `boolean and null colors`() {
    let json = """
      {
        "active": true,
        "deleted": false,
        "data": null
      }
      """
    let result = JSONSyntaxHighlighter.highlight(json)
    let nsString = result.string as NSString

    let trueRange = nsString.range(of: "true")
    let falseRange = nsString.range(of: "false")
    let nullRange = nsString.range(of: "null")

    #expect(trueRange.location != NSNotFound)
    #expect(falseRange.location != NSNotFound)
    #expect(nullRange.location != NSNotFound)

    #expect(foregroundColor(in: result, at: trueRange.location) != nil)
    #expect(foregroundColor(in: result, at: falseRange.location) != nil)
    #expect(foregroundColor(in: result, at: nullRange.location) != nil)
  }

  @Test
  func `escaped quotes in string`() {
    let json = """
      {
        "message": "he said \\"hello\\""
      }
      """
    let result = JSONSyntaxHighlighter.highlight(json)

    #expect(result.length > 0)
    #expect(result.string == json)

    let nsString = result.string as NSString
    let keyRange = nsString.range(of: "\"message\"")
    #expect(keyRange.location != NSNotFound)
    #expect(isBold(in: result, at: keyRange.location))
  }

  @Test
  func `empty object`() {
    let result = JSONSyntaxHighlighter.highlight("{}")
    #expect(result.length == 2)
    #expect(result.string == "{}")
  }

  @Test
  func `empty array`() {
    let result = JSONSyntaxHighlighter.highlight("[]")
    #expect(result.length == 2)
    #expect(result.string == "[]")
  }

  @Test
  func `nested objects and arrays`() {
    let json = """
      {
        "user": {
          "name": "Alice",
          "scores": [100, 200, 300]
        }
      }
      """
    let result = JSONSyntaxHighlighter.highlight(json)
    #expect(result.length > 0)
    #expect(result.string == json)

    let nsString = result.string as NSString
    let nameKeyRange = nsString.range(of: "\"name\"")
    #expect(nameKeyRange.location != NSNotFound)
    #expect(isBold(in: result, at: nameKeyRange.location))
  }

  @Test
  func `large payload fallback`() {
    let largeJSON = String(repeating: " ", count: JSONSyntaxHighlighter.maxHighlightSize + 1)
    let result = JSONSyntaxHighlighter.highlight(largeJSON)

    #expect(result.length == largeJSON.utf8.count)
    if let font = result.attribute(.font, at: 0, effectiveRange: nil) as? NSFont {
      #expect(font.isFixedPitch)
    }
  }

  @Test
  func `a line of very many tokens stays plain`() {
    let items = Array(repeating: #"{"id":1}"#, count: JSONSyntaxHighlighter.maxSeparatorsInLine)
    let minified = "[" + items.joined(separator: ",") + "]"
    let formatted = "[" + items.joined(separator: ",\n") + "]"
    let image = #"{"id":""# + String(repeating: "A", count: minified.count) + #""}"#

    #expect(!isBold(in: JSONSyntaxHighlighter.highlight(minified), at: 3))
    #expect(isBold(in: JSONSyntaxHighlighter.highlight(formatted), at: 3))
    #expect(isBold(in: JSONSyntaxHighlighter.highlight(image), at: 3))
  }

  @Test
  func `the commas and colons in a string don't count`() {
    let commas = String(repeating: #"\"a\":1,"#, count: JSONSyntaxHighlighter.maxSeparatorsInLine)
    #expect(isBold(in: JSONSyntaxHighlighter.highlight(#"{"id":"\#(commas)"}"#), at: 3))
    let numbers = String(repeating: "1,", count: JSONSyntaxHighlighter.maxSeparatorsInLine)
    #expect(!isBold(in: JSONSyntaxHighlighter.highlight(#"{"id":1,"a:[\#(numbers)"#), at: 3))
  }

  @Test
  func `unicode content`() {
    let json = """
      {
        "이름": "홍길동",
        "emoji": "🚀"
      }
      """
    let result = JSONSyntaxHighlighter.highlight(json)
    #expect(result.length > 0)
    #expect(result.string == json)
  }

  @Test
  func `scientific notation`() {
    let json = """
      {
        "value": 1.23e+10
      }
      """
    let result = JSONSyntaxHighlighter.highlight(json)
    #expect(result.length > 0)

    let nsString = result.string as NSString
    let numRange = nsString.range(of: "1.23e+10")
    #expect(numRange.location != NSNotFound)
  }
}
