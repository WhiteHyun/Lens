import Foundation

public nonisolated enum JSONBodyText {
  public struct Issue: Equatable, Sendable {
    public var line: Int?
    public var column: Int?
  }

  public static func issue(in text: String) -> Issue? {
    do {
      _ = try JSONSerialization.jsonObject(with: Data(text.utf8), options: .fragmentsAllowed)
      return nil
    } catch {
      let description = (error as NSError).userInfo[NSDebugDescriptionErrorKey] as? String ?? ""
      return Issue(line: number(after: "line ", in: description), column: number(after: "column ", in: description))
    }
  }

  public static func isValid(_ text: String) -> Bool {
    !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && issue(in: text) == nil
  }

  public static func looksLikeJSON(_ text: String) -> Bool {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let first = trimmed.first, first == "{" || first == "[" else { return false }
    return issue(in: trimmed) == nil
  }

  public static func pasteReplacement(existing: String, pasted: String) -> String? {
    guard
      existing.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
      !pasted.contains(where: \.isNewline), looksLikeJSON(pasted)
    else { return nil }
    return formatted(pasted)
  }

  public static func formatted(_ text: String) -> String? {
    guard isValid(text) else { return nil }
    var output = ""
    var depth = 0
    var inString = false
    var isEscaped = false
    let characters = Array(text)
    var index = 0

    func newline() {
      output.append("\n")
      output.append(String(repeating: "  ", count: depth))
    }

    while index < characters.count {
      let character = characters[index]
      if inString {
        output.append(character)
        if isEscaped {
          isEscaped = false
        } else if character == "\\" {
          isEscaped = true
        } else if character == "\"" {
          inString = false
        }
        index += 1
        continue
      }
      switch character {
      case "\"":
        inString = true
        output.append(character)

      case "{", "[":
        output.append(character)
        let closing: Character = character == "{" ? "}" : "]"
        if let next = nextToken(in: characters, after: index), characters[next] == closing {
          output.append(closing)
          index = next
        } else {
          depth += 1
          newline()
        }

      case "}", "]":
        depth -= 1
        newline()
        output.append(character)

      case ",":
        output.append(character)
        newline()

      case ":":
        output.append(": ")

      case _ where character.isWhitespace:
        break

      default:
        output.append(character)
      }
      index += 1
    }
    return output
  }

  public static func minified(_ text: String) -> String? {
    guard isValid(text) else { return nil }
    var output = ""
    var inString = false
    var isEscaped = false
    for character in text {
      if inString {
        if isEscaped {
          isEscaped = false
        } else if character == "\\" {
          isEscaped = true
        } else if character == "\"" {
          inString = false
        }
        output.append(character)
      } else if character == "\"" {
        inString = true
        output.append(character)
      } else if !character.isWhitespace {
        output.append(character)
      }
    }
    return output
  }

  static func offset(_ offset: Int, of text: String, in rewritten: String) -> Int {
    let quote = UInt16(UInt8(ascii: "\""))
    let backslash = UInt16(UInt8(ascii: "\\"))
    let space: UInt16 = 32
    let tab: UInt16 = 9
    let lineFeed: UInt16 = 10
    let carriageReturn: UInt16 = 13

    func isGap(_ unit: UInt16, _ string: inout (isOpen: Bool, isEscaped: Bool)) -> Bool {
      if string.isOpen {
        if string.isEscaped {
          string.isEscaped = false
        } else if unit == backslash {
          string.isEscaped = true
        } else if unit == quote {
          string.isOpen = false
        }
        return false
      }
      if unit == quote {
        string.isOpen = true
        return false
      }
      return unit == space || unit == tab || unit == lineFeed || unit == carriageReturn
    }

    let opening = "{[,:".utf16
    var string = (isOpen: false, isEscaped: false)
    var kept = 0
    var isAfterLineBreak = false
    var isAfterValue = false
    var isBeforeToken = false
    for (index, unit) in text.utf16.enumerated() {
      let isGap = isGap(unit, &string)
      if index >= offset {
        isBeforeToken = isGap ? isAfterLineBreak : !isAfterValue
        break
      }
      isAfterValue = !isGap && !opening.contains(unit)
      if isGap {
        isAfterLineBreak = isAfterLineBreak || unit == lineFeed || unit == carriageReturn
      } else {
        kept += 1
        isAfterLineBreak = false
      }
    }

    string = (isOpen: false, isEscaped: false)
    var end = 0
    for (index, unit) in rewritten.utf16.enumerated() where !isGap(unit, &string) {
      if kept == 0 {
        return isBeforeToken ? index : end
      }
      kept -= 1
      end = index + 1
      if kept == 0, !isBeforeToken {
        return end
      }
    }
    return end
  }

  private static func nextToken(in characters: [Character], after index: Int) -> Int? {
    var next = index + 1
    while next < characters.count, characters[next].isWhitespace {
      next += 1
    }
    return next < characters.count ? next : nil
  }

  private static func number(after label: String, in text: String) -> Int? {
    guard let range = text.range(of: label) else { return nil }
    return Int(text[range.upperBound...].prefix { $0.isNumber })
  }
}
