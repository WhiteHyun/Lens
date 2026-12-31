import Foundation

public nonisolated struct PastedField: Equatable, Sendable {
  public var name: String
  public var value: String
  public var component: String?

  public init(name: String, value: String, component: String? = nil) {
    self.name = name
    self.value = value
    self.component = component
  }
}

public nonisolated enum PastedFields {
  static let limit = 500
  private static let sizeLimit = 1_000_000

  public static func headers(in text: String) -> [PastedField]? {
    lines(in: text) { character in
      character.isASCII && (character.isLetter || character.isNumber || "!#$%&'*+-.^_`|~{}".contains(character))
    }
  }

  public static func parameters(in text: String) -> [PastedField]? {
    query(in: text) ?? lines(in: text) { character in
      character.isLetter || character.isNumber || "!$%*+-.^_|~{}[]()@".contains(character)
    }
  }

  public static func captures(in text: String) -> [PastedField]? {
    lines(in: text, isNameCharacter: RequestVariables.isNameCharacter)
  }

  private static func lines(in text: String, isNameCharacter: (Character) -> Bool) -> [PastedField]? {
    guard text.utf8.count <= sizeLimit else { return nil }
    let lines = text.split(whereSeparator: \.isNewline).filter { $0 != "*" && !$0.hasPrefix("* ") }
    let list = sent(in: lines) ?? lines.map { $0 == "<" || $0.hasPrefix("< ") ? $0.dropFirst() : $0 }
    let pairs = list.map { trimmed($0) }.filter { !$0.isEmpty && !isStartLine($0) && !isPseudoHeader($0) }
    guard !pairs.isEmpty, pairs.count <= limit else { return nil }

    var fields = [PastedField]()
    for line in pairs {
      guard let pair = pair(in: line, isNameCharacter: isNameCharacter) else { return nil }
      guard pairs.count > 1 || pair.isSpaced && !pair.field.value.isEmpty else { return nil }
      fields.append(pair.field)
    }
    return fields
  }

  private static func sent(in lines: [Substring]) -> [Substring]? {
    var requests = [(isToProxy: Bool, headers: [Substring])]()
    var unmarked = [Substring]()
    for line in lines {
      guard line.hasPrefix("> ") else {
        unmarked.append(line)
        continue
      }
      let line = trimmed(line.dropFirst())
      if isStartLine(line) {
        requests.append((line.hasPrefix("CONNECT "), []))
      } else {
        if requests.isEmpty {
          requests.append((false, []))
        }
        requests[requests.count - 1].headers += unmarked + [line]
      }
      unmarked = []
    }
    return (requests.last { !$0.isToProxy } ?? requests.last)?.headers
  }

  private static func pair(
    in line: Substring,
    isNameCharacter: (Character) -> Bool,
  ) -> (field: PastedField, isSpaced: Bool)? {
    guard let mark = line.firstIndex(where: { $0 == ":" || $0 == "\t" }) else { return nil }
    let name = trimmed(line[..<mark])
    let rest = line[line.index(after: mark)...]
    guard !name.isEmpty, name.allSatisfy(isNameCharacter), !rest.hasPrefix("//") else { return nil }
    let isSpaced = line[mark] == "\t" || rest.first?.isWhitespace == true
    return (PastedField(name: String(name), value: String(trimmed(rest))), isSpaced)
  }

  private static func isStartLine(_ line: Substring) -> Bool {
    let words = line.split(separator: " ")
    guard let first = words.first, let last = words.last else { return false }
    let isRequest = words.count == 3 && last.hasPrefix("HTTP/") && first.allSatisfy { $0.isASCII && $0.isUppercase }
    return isRequest || words.count > 1 && first.hasPrefix("HTTP/")
  }

  private static func isPseudoHeader(_ line: Substring) -> Bool {
    line.hasPrefix(":") && line.dropFirst().first?.isLowercase == true && line.dropFirst().contains(":")
  }

  private static func trimmed(_ text: Substring) -> Substring {
    var text = text.drop(while: \.isWhitespace)
    while text.last?.isWhitespace == true {
      text.removeLast()
    }
    return text
  }

  private static func query(in text: String) -> [PastedField]? {
    guard text.utf8.count <= sizeLimit else { return nil }
    var query = trimmed(text[...])
    if query.hasPrefix("?") {
      query.removeFirst()
    }
    let parts = query.split { $0 == "&" || $0.isNewline }
    guard parts.contains(where: { $0.contains("=") }), parts.count <= limit else { return nil }

    var fields = [PastedField]()
    for part in parts {
      let name = part.prefix { $0 != "=" }
      let value = part[name.endIndex...].dropFirst()
      guard !name.isEmpty, !name.contains(where: { $0.isWhitespace || ":/?#".contains($0) }) else { return nil }
      guard parts.count > 1 || value.contains(where: { $0 != "=" }) else { return nil }
      fields.append(PastedField(
        name: String(name).removingPercentEncoding ?? String(name),
        value: String(value).removingPercentEncoding ?? String(value),
        component: String(part),
      ))
    }
    return fields
  }
}
