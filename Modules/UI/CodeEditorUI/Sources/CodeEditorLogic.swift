import Foundation

struct CodeEditorAction {
  let replaceRange: NSRange
  let replacement: String
  let cursorPosition: Int
  var selectionLength = 0

  var selectedRange: NSRange {
    NSRange(location: cursorPosition, length: selectionLength)
  }
}

enum CodeEditorLogic {
  static let indentUnit = "  "

  static let pairMap: [String: String] = [
    "{": "}",
    "[": "]",
    "(": ")",
    "<": ">",
    "\"": "\"",
    "'": "'",
  ]

  static let openingBrackets: Set<String> = ["{", "[", "(", "<"]
  static let closingBrackets: Set<String> = ["}", "]", ")", ">"]

  static func tabAction(in string: String, selectedRange: NSRange) -> CodeEditorAction {
    guard selectedRange.length > 0 else {
      return CodeEditorAction(
        replaceRange: selectedRange,
        replacement: indentUnit,
        cursorPosition: selectedRange.location + indentUnit.count,
      )
    }
    let text = string as NSString
    let lines = lines(in: text, touchedBy: selectedRange)
    let isAllEmpty = lines.allSatisfy { $0.length == 0 }
    return shift(lines, in: text, selectedRange: selectedRange) { line in
      (0, line.length > 0 || isAllEmpty ? indentUnit : "")
    }
  }

  static func backtabAction(in string: String, selectedRange: NSRange) -> CodeEditorAction? {
    let text = string as NSString
    let lines = lines(in: text, touchedBy: selectedRange)
    let indentation = lines.map { indentationStep(of: $0, in: text) }
    guard indentation.contains(where: { $0 > 0 }) else { return nil }
    let steps = Dictionary(uniqueKeysWithValues: zip(lines.map(\.location), indentation))
    return shift(lines, in: text, selectedRange: selectedRange) { line in
      (steps[line.location] ?? 0, "")
    }
  }

  private static func indentationStep(of line: NSRange, in text: NSString) -> Int {
    let start = text.substring(with: NSRange(location: line.location, length: min(line.length, indentUnit.count)))
    return start.hasPrefix("\t") ? 1 : start.prefix { $0 == " " }.count
  }

  private static func lines(in text: NSString, touchedBy selection: NSRange) -> [NSRange] {
    var lines = [NSRange]()
    var location = selection.location
    repeat {
      var start = 0
      var end = 0
      var contentsEnd = 0
      text.getLineStart(&start, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: location, length: 0))
      lines.append(NSRange(location: start, length: contentsEnd - start))
      location = end
    } while location < NSMaxRange(selection)
    return lines
  }

  private static func shift(
    _ lines: [NSRange],
    in text: NSString,
    selectedRange: NSRange,
    by change: (_ line: NSRange) -> (removed: Int, added: String),
  ) -> CodeEditorAction {
    let changes = lines.map { (line: $0, change: change($0)) }
    let start = lines.first?.location ?? selectedRange.location
    let end = lines.last.map(NSMaxRange) ?? start
    var replacement = ""
    for (index, item) in changes.enumerated() {
      let from = item.line.location + item.change.removed
      let to = index + 1 < lines.count ? lines[index + 1].location : end
      replacement += item.change.added + text.substring(with: NSRange(location: from, length: to - from))
    }

    func moved(_ offset: Int) -> Int {
      changes.reduce(offset) { result, item in
        guard item.line.location < offset else { return result }
        return result + item.change.added.utf16.count - min(item.change.removed, offset - item.line.location)
      }
    }
    let lower = moved(selectedRange.location)
    return CodeEditorAction(
      replaceRange: NSRange(location: start, length: end - start),
      replacement: replacement,
      cursorPosition: lower,
      selectionLength: moved(NSMaxRange(selectedRange)) - lower,
    )
  }

  static func newlineAction(in string: String, selectedRange: NSRange) -> CodeEditorAction {
    let nsString = string as NSString

    let lineRange = nsString.lineRange(for: NSRange(location: selectedRange.location, length: 0))
    let currentLine = nsString.substring(with: lineRange)
    let indent = String(currentLine.prefix(while: { $0 == " " || $0 == "\t" }))

    let charBefore: String? = selectedRange.location > 0
      ? nsString.substring(with: NSRange(location: selectedRange.location - 1, length: 1))
      : nil
    let charAfter: String? = selectedRange.location < nsString.length
      ? nsString.substring(with: NSRange(location: selectedRange.location, length: 1))
      : nil

    let afterOpenBracket = charBefore.map { openingBrackets.contains($0) } ?? false
    let beforeCloseBracket = charAfter.map { closingBrackets.contains($0) } ?? false
    let isBetweenMatchingBrackets: Bool = {
      guard let before = charBefore, let after = charAfter else { return false }
      return pairMap[before] == after && openingBrackets.contains(before)
    }()

    if isBetweenMatchingBrackets {
      let inner = indent + indentUnit
      let text = "\n\(inner)\n\(indent)"
      return CodeEditorAction(
        replaceRange: selectedRange,
        replacement: text,
        cursorPosition: selectedRange.location + 1 + inner.count,
      )
    } else if afterOpenBracket {
      let inner = indent + indentUnit
      let text = "\n\(inner)"
      return CodeEditorAction(
        replaceRange: selectedRange,
        replacement: text,
        cursorPosition: selectedRange.location + text.count,
      )
    } else if beforeCloseBracket {
      let outer = String(indent.dropFirst(min(indent.count, indentUnit.count)))
      let text = "\n\(outer)"
      return CodeEditorAction(
        replaceRange: selectedRange,
        replacement: text,
        cursorPosition: selectedRange.location + text.count,
      )
    } else {
      let text = "\n\(indent)"
      return CodeEditorAction(
        replaceRange: selectedRange,
        replacement: text,
        cursorPosition: selectedRange.location + text.count,
      )
    }
  }

  static func pairInsertAction(char: String, in string: String, selectedRange: NSRange) -> CodeEditorAction? {
    guard let closing = pairMap[char] else { return nil }

    if char == "\"" || char == "'" {
      let nextIndex = selectedRange.location + selectedRange.length
      if nextIndex < string.count {
        let nextChar = (string as NSString).substring(with: NSRange(location: nextIndex, length: 1))
        if nextChar.rangeOfCharacter(from: .alphanumerics) != nil {
          return nil
        }
      }
    }

    if selectedRange.length > 0 {
      let inner = (string as NSString).substring(with: selectedRange)
      let wrapped = char + inner + closing
      return CodeEditorAction(
        replaceRange: selectedRange,
        replacement: wrapped,
        cursorPosition: selectedRange.location + char.count + selectedRange.length,
      )
    }

    return CodeEditorAction(
      replaceRange: selectedRange,
      replacement: char + closing,
      cursorPosition: selectedRange.location + char.count,
    )
  }

  static func skipPosition(char: String, in string: String, selectedRange: NSRange) -> Int? {
    guard selectedRange.length == 0, selectedRange.location < string.count else { return nil }
    let next = (string as NSString).substring(with: NSRange(location: selectedRange.location, length: 1))
    return next == char ? selectedRange.location + 1 : nil
  }

  static func backspacePairAction(in string: String, selectedRange: NSRange) -> CodeEditorAction? {
    guard
      selectedRange.length == 0,
      selectedRange.location > 0,
      selectedRange.location < string.count
    else { return nil }

    let nsString = string as NSString
    let before = nsString.substring(with: NSRange(location: selectedRange.location - 1, length: 1))
    let after = nsString.substring(with: NSRange(location: selectedRange.location, length: 1))

    guard pairMap[before] == after else { return nil }

    let deleteRange = NSRange(location: selectedRange.location - 1, length: 2)
    return CodeEditorAction(
      replaceRange: deleteRange,
      replacement: "",
      cursorPosition: selectedRange.location - 1,
    )
  }
}
