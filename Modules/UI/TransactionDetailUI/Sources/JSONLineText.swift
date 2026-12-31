import Foundation
import LensFoundation

nonisolated extension JSONLines {
  func value(ofLine number: Int) -> String? {
    guard number == 0 || hasPlace(number), rawLines.indices.contains(number) else { return nil }
    let line = rawLines[number]
    let indentation = line.utf8.prefix { $0 == UInt8(ascii: " ") }.count
    var value = line.dropFirst(indentation)
    if let member = JSONLocation.member(of: value) {
      value = member.value
    }
    if value.last == "," {
      value = value.dropLast()
    }
    if let region = foldRegions[number] {
      let close = region.bracketType == .object ? "}" : "]"
      guard region.childCount > 0 else { return value + close }
      let inside = rawLines[(number + 1) ..< region.endLine].map { $0.dropFirst(indentation) }
      return ([value] + inside + [close[...]]).joined(separator: "\n")
    }
    guard value.first == "\"" else { return String(value) }
    let string = try? JSONSerialization.jsonObject(with: Data(value.utf8), options: .fragmentsAllowed)
    return string as? String ?? String(value.dropFirst().dropLast())
  }

  func siblings(ofFold number: Int) -> [Int] {
    guard foldRegions[number] != nil else { return [] }
    let parent = foldRegions.values
      .filter { $0.startLine < number && $0.endLine > number }
      .max { $0.startLine < $1.startLine }
    guard let parent else { return [number] }
    var siblings = [Int]()
    var line = parent.startLine + 1
    while line < parent.endLine {
      guard let region = foldRegions[line] else {
        line += 1
        continue
      }
      siblings.append(line)
      line = region.endLine + 1
    }
    return siblings
  }
}

nonisolated enum JSONString {
  static func range(around index: Int, inLine line: NSRange, of text: NSString) -> NSRange? {
    guard NSLocationInRange(index, line) else { return nil }
    let end = NSMaxRange(line)
    var opening: Int?
    var next = line.location
    while next < end {
      let quote = text.range(
        of: "\"",
        options: .literal,
        range: NSRange(location: next, length: end - next),
      ).location
      guard quote != NSNotFound else { return nil }
      next = quote + 1
      guard let start = opening else {
        guard quote <= index else { return nil }
        opening = quote
        continue
      }
      guard !isEscaped(quote, in: text, from: start) else { continue }
      if index <= quote {
        return quote > start + 1 ? NSRange(location: start + 1, length: quote - start - 1) : nil
      }
      opening = nil
    }
    return nil
  }

  private static func isEscaped(_ quote: Int, in text: NSString, from start: Int) -> Bool {
    var backslashes = 0
    while quote - backslashes - 1 > start, text.character(at: quote - backslashes - 1) == 0x5C {
      backslashes += 1
    }
    return !backslashes.isMultiple(of: 2)
  }
}
