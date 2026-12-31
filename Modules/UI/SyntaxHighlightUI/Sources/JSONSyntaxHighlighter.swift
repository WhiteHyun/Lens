import Foundation
import SwiftUI

public nonisolated enum JSONSyntaxHighlighter {
  public static let maxHighlightSize = 1024 * 1024

  static let maxSeparatorsInLine = 16000

  public static func highlight(_ json: String) -> NSAttributedString {
    if json.utf8.count > maxHighlightSize || hasCrowdedLine(json) {
      return plainAttributed(json)
    }
    return colorize(json)
  }

  private static func hasCrowdedLine(_ json: String) -> Bool {
    var separators = 0
    for byte in json.utf8 {
      switch byte {
      case UInt8(ascii: ","), UInt8(ascii: ":"):
        separators += 1
        if separators > maxSeparatorsInLine {
          return hasCrowdedLineOfTokens(json)
        }

      case UInt8(ascii: "\n"):
        separators = 0

      default:
        continue
      }
    }
    return false
  }

  private static func hasCrowdedLineOfTokens(_ json: String) -> Bool {
    let text = json as NSString
    var line = NSRange(location: 0, length: 0)
    var tokens = 0
    var isCrowded = false
    combinedRegex?.enumerateMatches(in: json, range: NSRange(location: 0, length: text.length)) { match, _, stop in
      guard let match else { return }
      if match.range.location >= NSMaxRange(line) {
        line = text.lineRange(for: match.range)
        tokens = 0
      }
      tokens += 1
      isCrowded = tokens > 2 * maxSeparatorsInLine
      stop.pointee = ObjCBool(isCrowded)
    }
    return isCrowded
  }

  private static let stringPattern = #""(?:[^"\\]|\\.)*""#
  private static let numberPattern = #"(?<!["\w])-?(?:0|[1-9]\d*)(?:\.\d+)?(?:[eE][+-]?\d+)?(?!["\w])"#
  private static let boolNullPattern = #"\b(true|false|null)\b"#
  private static let punctuationPattern = #"[{}\[\]:,]"#

  private static let combinedPattern =
    #"(\#(stringPattern))(?:\s*(:))?|(\#(numberPattern))|(\#(boolNullPattern))|(\#(punctuationPattern))"#

  private static let combinedRegex: NSRegularExpression? = try? NSRegularExpression(pattern: combinedPattern, options: [])

  private static func colorize(_ json: String) -> NSAttributedString {
    let baseFont = NSFont.monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
    let boldFont = NSFont.monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .bold)

    let result = NSMutableAttributedString(
      string: json,
      attributes: [
        .font: baseFont,
        .foregroundColor: SyntaxRole.plain.nsColor,
      ],
    )

    let text = json as NSString
    let fullRange = NSRange(location: 0, length: text.length)
    let keyAttributes: [NSAttributedString.Key: Any] = [.foregroundColor: SyntaxRole.key.nsColor, .font: boldFont]
    let string = SyntaxRole.string.nsColor
    let number = SyntaxRole.number.nsColor
    let keyword = SyntaxRole.keyword.nsColor
    let null = SyntaxRole.null.nsColor
    let punctuation = SyntaxRole.punctuation.nsColor

    combinedRegex?.enumerateMatches(in: json, options: [], range: fullRange) { match, _, _ in
      guard let match else { return }

      if match.range(at: 1).location != NSNotFound {
        let colon = match.range(at: 2)
        if colon.location != NSNotFound {
          result.addAttributes(keyAttributes, range: match.range(at: 1))
          result.addAttribute(.foregroundColor, value: punctuation, range: colon)
        } else {
          result.addAttribute(.foregroundColor, value: string, range: match.range(at: 1))
        }
      } else if match.range(at: 3).location != NSNotFound {
        result.addAttribute(.foregroundColor, value: number, range: match.range)
      } else if match.range(at: 4).location != NSNotFound {
        let color = text.substring(with: match.range) == "null" ? null : keyword
        result.addAttribute(.foregroundColor, value: color, range: match.range)
      } else {
        result.addAttribute(.foregroundColor, value: punctuation, range: match.range)
      }
    }

    return result
  }

  private static func plainAttributed(_ json: String) -> NSAttributedString {
    let font = NSFont.monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
    return NSAttributedString(
      string: json,
      attributes: [
        .font: font,
        .foregroundColor: SyntaxRole.plain.nsColor,
      ],
    )
  }
}
