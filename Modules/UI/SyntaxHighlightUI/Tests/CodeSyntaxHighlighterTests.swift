import Foundation
import SwiftUI
import Testing
@testable import SyntaxHighlightUI

struct CodeSyntaxHighlighterTests {
  private func roles(_ line: String, _ language: CodeSyntaxLanguage) -> [String] {
    CodeSyntaxHighlighter.tokens(in: line, language: language).map { "\(line[$0.range]):\($0.role)" }
  }

  @Test
  func `a Swift property has its keyword, type and comment`() {
    #expect(roles(#"    let storeIdentifier: String  // "3f03" · ISO 8601 date"#, .swift) == [
      "let:keyword",
      "String:systemType",
      #"// "3f03" · ISO 8601 date:comment"#,
    ])
    #expect(roles("struct Response: Codable {", .swift) == ["struct:keyword", "Response:type", "Codable:systemType"])
    #expect(roles(#"        case storeIdentifier = "store_identifier""#, .swift) == [
      "case:keyword",
      #""store_identifier":string"#,
    ])
    #expect(roles("typealias Response = [ResponseItem]", .swift) == [
      "typealias:keyword",
      "Response:type",
      "ResponseItem:type",
    ])
  }

  @Test
  func `a Kotlin property has its annotation, keyword, type and number`() {
    #expect(roles(#"    @SerialName("reward_point")"#, .kotlin) == ["@SerialName:annotation", #""reward_point":string"#])
    #expect(roles("    val rewardPoint: Int,  // 500", .kotlin) == ["val:keyword", "Int:systemType", "// 500:comment"])
    #expect(roles("data class Response(", .kotlin) == ["data:keyword", "class:keyword", "Response:type"])
    #expect(roles("    val startedAt: JsonElement? = null,", .kotlin) == [
      "val:keyword",
      "JsonElement:systemType",
      "null:keyword",
    ])
    #expect(roles("import kotlinx.serialization.SerialName", .kotlin) == ["import:keyword", "SerialName:systemType"])
  }

  @Test
  func `what looks like something else inside a string, a comment or backticks stays what it is`() {
    #expect(roles(#"    case url = "https://example.com/let""#, .swift) == [
      "case:keyword",
      #""https://example.com/let":string"#,
    ])
    #expect(roles("    let name: String  // let String 42", .swift) == [
      "let:keyword",
      "String:systemType",
      "// let String 42:comment",
    ])
    #expect(roles("    let `class`: Int", .swift) == ["let:keyword", "Int:systemType"])
    #expect(roles("    let val: Int", .swift) == ["let:keyword", "Int:systemType"])
  }

  @Test
  func `documentation comments are told apart from comments in both languages`() {
    #expect(roles("    /// The event's id.", .swift) == ["/// The event's id.:docComment"])
    #expect(roles("    /** The event's id. */", .kotlin) == ["/** The event's id. */:docComment"])
    #expect(roles("    /**", .kotlin) == ["/**:docComment"])
    #expect(roles("     * Where the Event is.", .kotlin) == ["     * Where the Event is.:docComment"])
    #expect(roles("     */", .kotlin) == ["     */:docComment"])
    #expect(roles("    // 500", .kotlin) == ["// 500:comment"])
    #expect(roles("    /* 500 */", .kotlin) == ["/* 500 */:comment"])
    #expect(roles("    val area: Int = a * b", .kotlin) == ["val:keyword", "Int:systemType"])
  }

  @Test
  func `a type the language gives is told apart from one the model declares`() {
    #expect(roles("    let items: [Item]", .swift) == ["let:keyword", "Item:type"])
    #expect(roles("    let ids: Set<UUID>", .swift) == ["let:keyword", "Set:systemType", "UUID:systemType"])
    #expect(roles("    val items: List<Item>,", .kotlin) == ["val:keyword", "List:systemType", "Item:type"])
    #expect(roles("    let isOn: Boolean", .swift) == ["let:keyword", "Boolean:type"])
  }

  @Test
  func `Xcode's placeholder reads as a type`() {
    #expect(roles("    let startedAt: <#Type#>?", .swift) == ["let:keyword", "<#Type#>:type"])
  }

  @Test
  @MainActor
  func `the line's text is unchanged, and what no role claims is plain`() {
    let line = #"    @SerialName("id") val id: Int,  // 1"#
    let text = CodeSyntaxHighlighter.attributed(line, language: .kotlin)
    #expect(String(text.characters) == line)
    #expect(text.runs.first?.foregroundColor == SyntaxRole.plain.color)
  }
}
