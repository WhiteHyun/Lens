import Foundation
import SwiftUI

public enum CodeSyntaxLanguage: Sendable {
  case swift
  case kotlin

  var keywords: Set<String> {
    switch self {
    case .swift:
      ["case", "class", "enum", "extension", "func", "import", "let", "nil", "static", "struct", "typealias", "var"]

    case .kotlin:
      ["class", "data", "enum", "fun", "import", "null", "object", "typealias", "val", "var"]
    }
  }

  var systemTypes: Set<String> {
    switch self {
    case .swift:
      [
        "Any",
        "Array",
        "Bool",
        "Character",
        "Codable",
        "CodingKey",
        "Data",
        "Date",
        "Decimal",
        "Decodable",
        "Dictionary",
        "Double",
        "Encodable",
        "Equatable",
        "Float",
        "Hashable",
        "Int",
        "Int64",
        "Optional",
        "Sendable",
        "Set",
        "String",
        "URL",
        "UUID",
      ]

    case .kotlin:
      [
        "Any",
        "Boolean",
        "Double",
        "Float",
        "Int",
        "JsonElement",
        "List",
        "Long",
        "Map",
        "SerialName",
        "Serializable",
        "Set",
        "String",
        "Unit",
      ]
    }
  }
}

public enum CodeSyntaxHighlighter {
  public struct Token: Equatable, Sendable {
    public let range: Range<String.Index>
    public let role: SyntaxRole
  }

  private static let pattern =
    #"(//.*$|/\*.*?(?:\*/|$)|^\s*\*(?:/|\s.*)?$)|("(?:[^"\\]|\\.)*")|(<#[^#]*#>)|(@[A-Za-z_]\w*)|(\b\d+(?:\.\d+)?\b)|(`[^`]*`)|([A-Za-z_]\w*)"#
  private static let regex = try? NSRegularExpression(pattern: pattern)

  private enum Group: Int {
    case comment = 1
    case string
    case placeholder
    case annotation
    case number
    case quotedName
    case word
  }

  public static func tokens(in line: String, language: CodeSyntaxLanguage) -> [Token] {
    guard let regex else { return [] }
    var tokens = [Token]()
    for match in regex.matches(in: line, range: NSRange(line.startIndex..., in: line)) {
      guard let range = Range(match.range, in: line) else { continue }
      let role: SyntaxRole? =
        if match.range(at: Group.comment.rawValue).location != NSNotFound {
          commentRole(line[range])
        } else if match.range(at: Group.string.rawValue).location != NSNotFound {
          .string
        } else if match.range(at: Group.placeholder.rawValue).location != NSNotFound {
          .type
        } else if match.range(at: Group.annotation.rawValue).location != NSNotFound {
          .annotation
        } else if match.range(at: Group.number.rawValue).location != NSNotFound {
          .number
        } else if match.range(at: Group.word.rawValue).location != NSNotFound {
          wordRole(line[range], language: language)
        } else {
          nil
        }
      if let role {
        tokens.append(Token(range: range, role: role))
      }
    }
    return tokens
  }

  private static func wordRole(_ word: Substring, language: CodeSyntaxLanguage) -> SyntaxRole? {
    let word = String(word)
    if language.keywords.contains(word) {
      return .keyword
    }
    guard word.first?.isUppercase == true else { return nil }
    return language.systemTypes.contains(word) ? .systemType : .type
  }

  private static func commentRole(_ comment: Substring) -> SyntaxRole {
    let start = comment.drop { $0 == " " || $0 == "\t" }
    return start.hasPrefix("//") && !start.hasPrefix("///") || start.hasPrefix("/*") && !start.hasPrefix("/**")
      ? .comment
      : .docComment
  }

  public static func attributed(_ line: String, language: CodeSyntaxLanguage) -> AttributedString {
    var text = AttributedString(line)
    text.foregroundColor = SyntaxRole.plain.color
    for token in tokens(in: line, language: language) {
      guard let range = Range(token.range, in: text) else { continue }
      text[range].foregroundColor = token.role.color
    }
    return text
  }
}
