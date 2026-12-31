import AppKit
import DesignTokens
import LensFoundation
import SwiftUI
import SyntaxHighlightUI
import TooltipUI

public enum VariableHighlight {
  static let warningColor: NSColor = .init(Color.lensTextWarning)

  public static func color(for name: String, in variables: TemplateVariables) -> NSColor {
    variables.layer(of: name) == nil ? warningColor : SyntaxRole.keyword.nsColor
  }

  public static func apply(_ variables: TemplateVariables?, to textView: NSTextView) {
    guard let layoutManager = textView.layoutManager, let storage = textView.textStorage else { return }
    let composed = textView.hasMarkedText() ? textView.markedRange() : nil
    let end = storage.length
    let cleared = composed.map {
      [NSRange(location: 0, length: $0.location), NSRange(location: NSMaxRange($0), length: end - NSMaxRange($0))]
    } ?? [NSRange(location: 0, length: end)]
    for range in cleared where range.length > 0 {
      layoutManager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: range)
    }
    guard let variables else { return }
    for token in RequestVariables.variableTokens(in: storage.string) {
      if let composed, NSIntersectionRange(composed, token.range).length > 0 {
        continue
      }
      layoutManager.addTemporaryAttribute(
        .foregroundColor,
        value: color(for: token.name, in: variables),
        forCharacterRange: token.range,
      )
    }
  }

  static func attributedString(
    _ text: String,
    variables: TemplateVariables?,
    attributes: [NSAttributedString.Key: Any],
  ) -> NSAttributedString {
    let result = NSMutableAttributedString(string: text, attributes: attributes)
    guard let variables else { return result }
    for token in RequestVariables.variableTokens(in: text) {
      result.addAttribute(.foregroundColor, value: color(for: token.name, in: variables), range: token.range)
    }
    return result
  }

  public static func text(_ text: String, variables: TemplateVariables?) -> AttributedString {
    var result = AttributedString(text)
    guard let variables else { return result }
    for token in RequestVariables.variableTokens(in: text) {
      guard let range = Range(token.range, in: result) else { continue }
      result[range].foregroundColor = variables.layer(of: token.name) == nil
        ? Color.lensTextWarning
        : SyntaxRole.keyword.color
    }
    return result
  }

  public static func tooltip(for name: String, in variables: TemplateVariables) -> String {
    switch variables.layer(of: name) {
    case let .environment(environment):
      "\(name) · \(environment)"
    case .shared:
      "\(name) · \(String(localized: "All Environments"))"
    case nil:
      if let environment = variables.environmentName {
        String(localized: "Not set in \(environment)")
      } else {
        String(localized: "Not set")
      }
    }
  }

  static func token(at index: Int, in text: NSString) -> VariableToken? {
    guard index >= 0, index < text.length else { return nil }
    let reach = 200
    let start = max(0, index - reach)
    let window = NSRange(location: start, length: min(text.length, index + reach) - start)
    return RequestVariables.variableTokens(in: text.substring(with: window))
      .map { VariableToken(name: $0.name, range: NSRange(location: $0.range.location + start, length: $0.range.length)) }
      .first { NSLocationInRange(index, $0.range) }
  }
}

public final class VariableHover {
  public var variables: TemplateVariables?
  private let region: LensTooltipRegion = .init()

  public init() {
  }

  public func pointerMoved(to point: NSPoint, in textView: NSTextView) {
    guard
      let variables,
      let layoutManager = textView.layoutManager,
      let container = textView.textContainer,
      let storage = textView.textStorage, storage.length > 0
    else {
      region.pointerExited()
      return
    }
    let origin = textView.textContainerOrigin
    let inContainer = NSPoint(x: point.x - origin.x, y: point.y - origin.y)
    var fraction: CGFloat = 0
    let glyph = layoutManager.glyphIndex(for: inContainer, in: container, fractionOfDistanceThroughGlyph: &fraction)
    let glyphRect = layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container)
    guard
      glyphRect.contains(inContainer),
      let token = VariableHighlight.token(
        at: layoutManager.characterIndexForGlyph(at: glyph),
        in: storage.mutableString,
      )
    else {
      region.pointerExited()
      return
    }
    let glyphs = layoutManager.glyphRange(forCharacterRange: token.range, actualCharacterRange: nil)
    var row = glyphRect
    layoutManager.enumerateEnclosingRects(
      forGlyphRange: glyphs,
      withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
      in: container,
    ) { rect, _ in
      if rect.contains(inContainer) {
        row = rect
      }
    }
    region.pointerEntered(
      TooltipContent(text: VariableHighlight.tooltip(for: token.name, in: variables)),
      over: row.offsetBy(dx: origin.x, dy: origin.y),
      of: textView,
    )
  }

  func pointerEntered(_ name: String, over rect: CGRect, of view: NSView) {
    guard let variables else {
      region.pointerExited()
      return
    }
    region.pointerEntered(
      TooltipContent(text: VariableHighlight.tooltip(for: name, in: variables)),
      over: rect,
      of: view,
    )
  }

  public func pointerExited() {
    region.pointerExited()
  }
}
