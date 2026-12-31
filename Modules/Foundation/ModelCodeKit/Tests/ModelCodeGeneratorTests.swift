import Foundation
import Testing
@testable import ModelCodeKit

struct ModelCodeGeneratorTests {
  private static let event = """
    {
      "identifier": "a1b2c3d4",
      "store_identifier": "3f0361dd",
      "status": "WAITING",
      "scheduled_start_date": "2026-08-10",
      "reward_point": 500,
      "ratio": 0.5,
      "is_open": true,
      "write_condition": { "require_tag": true, "min_contents_length": 10 },
      "started_at": null,
      "tags": []
    }
    """

  private static func squeezed(_ code: ModelCode) -> String {
    code.lines.map { line in
      let indent = line.text.prefix { $0 == " " }
      let rest = line.text.dropFirst(indent.count).split(separator: " ", omittingEmptySubsequences: true)
      return indent + rest.joined(separator: " ")
    }.joined(separator: "\n")
  }

  @Test
  func `Swift gets Codable structs with the keys in the order they are written`() throws {
    let code = try #require(ModelCodeGenerator.generate(from: Self.event, language: .swift))
    #expect(Self.squeezed(code) == """
      struct Response: Codable {
          let identifier: String // "a1b2c3d4"
          let storeIdentifier: String // "3f0361dd"
          let status: String // "WAITING"
          let scheduledStartDate: String // "2026-08-10" · ISO 8601 date
          let rewardPoint: Int // 500
          let ratio: Double // 0.5
          let isOpen: Bool // true
          let writeCondition: WriteCondition
          let startedAt: <#Type#>? // null in the sample
          let tags: [<#Type#>] // empty in the sample

          enum CodingKeys: String, CodingKey {
              case identifier
              case storeIdentifier = "store_identifier"
              case status
              case scheduledStartDate = "scheduled_start_date"
              case rewardPoint = "reward_point"
              case ratio
              case isOpen = "is_open"
              case writeCondition = "write_condition"
              case startedAt = "started_at"
              case tags
          }
      }

      struct WriteCondition: Codable {
          let requireTag: Bool // true
          let minContentsLength: Int // 10

          enum CodingKeys: String, CodingKey {
              case requireTag = "require_tag"
              case minContentsLength = "min_contents_length"
          }
      }
      """)
  }

  @Test
  func `Kotlin gets serializable data classes, with defaults where a key can be missing`() throws {
    let code = try #require(ModelCodeGenerator.generate(from: Self.event, language: .kotlin))
    #expect(Self.squeezed(code) == """
      import kotlinx.serialization.SerialName
      import kotlinx.serialization.Serializable
      import kotlinx.serialization.json.JsonElement

      @Serializable
      data class Response(
          val identifier: String, // "a1b2c3d4"
          @SerialName("store_identifier")
          val storeIdentifier: String, // "3f0361dd"
          val status: String, // "WAITING"
          @SerialName("scheduled_start_date")
          val scheduledStartDate: String, // "2026-08-10" · ISO 8601 date
          @SerialName("reward_point")
          val rewardPoint: Int, // 500
          val ratio: Double, // 0.5
          @SerialName("is_open")
          val isOpen: Boolean, // true
          @SerialName("write_condition")
          val writeCondition: WriteCondition,
          @SerialName("started_at")
          val startedAt: JsonElement? = null, // TODO: type unknown: null in the sample
          val tags: List<JsonElement>, // TODO: type unknown: empty in the sample
      )

      @Serializable
      data class WriteCondition(
          @SerialName("require_tag")
          val requireTag: Boolean, // true
          @SerialName("min_contents_length")
          val minContentsLength: Int, // 10
      )
      """)
  }

  @Test
  func `the comments of one type start in one column`() throws {
    let code = try #require(ModelCodeGenerator.generate(from: Self.event, language: .swift))
    let responseEnd = try #require(code.lines.firstIndex { $0.text.contains("enum CodingKeys") })
    let columns = code.lines[..<responseEnd].compactMap { line in
      line.text.range(of: "//").map { line.text.distance(from: line.text.startIndex, to: $0.lowerBound) }
    }
    #expect(columns.count == 9)
    #expect(Set(columns).count == 1)
    #expect(columns.first == 40)
  }

  @Test
  func `a type the sample doesn't say is left open and counted, never guessed`() throws {
    let code = try #require(ModelCodeGenerator.generate(from: Self.event, language: .swift))
    #expect(code.unknownTypeCount == 2)
    #expect(Self.squeezed(ModelCode(lines: code.lines.filter(\.hasUnknownType))) == """
          let startedAt: <#Type#>? // null in the sample
          let tags: [<#Type#>] // empty in the sample
      """)

    let kotlin = try #require(ModelCodeGenerator.generate(from: Self.event, language: .kotlin))
    #expect(kotlin.unknownTypeCount == 2)

    let known = try #require(ModelCodeGenerator.generate(from: #"{"name": "a", "count": 1}"#, language: .swift))
    #expect(known.unknownTypeCount == 0)
    #expect(!known.text.contains("CodingKeys"))
    #expect(!known.text.contains("<#"))
  }

  @Test
  func `the items of an array are read together`() throws {
    let json = """
      {"items": [
        {"id": 1, "price": 10, "note": "a"},
        {"id": 2, "price": 10.5, "note": null},
        {"id": 3000000000, "price": 3}
      ]}
      """
    let swift = try #require(ModelCodeGenerator.generate(from: json, language: .swift))
    let text = Self.squeezed(swift)
    #expect(text.contains("let items: [Item]"))
    #expect(text.contains("let id: Int // 1"))
    #expect(text.contains("let price: Double // 10"))
    #expect(text.contains(#"let note: String? // "a" · null in 1 of 3 · in 2 of 3"#))
    #expect(swift.unknownTypeCount == 0)

    let kotlin = try #require(ModelCodeGenerator.generate(from: json, language: .kotlin))
    #expect(kotlin.text.contains("val id: Long,"))
    #expect(kotlin.text.contains("val note: String? = null,"))
  }

  @Test
  func `values of different types under one key leave the type open`() throws {
    let code = try #require(ModelCodeGenerator.generate(from: #"{"values": [1, "two", true]}"#, language: .swift))
    #expect(code.text.contains("let values: [<#Type#>]"))
    #expect(code.text.contains("values of different types in the sample"))
    #expect(code.unknownTypeCount == 1)
  }

  @Test
  func `an array at the top names its items`() throws {
    let code = try #require(ModelCodeGenerator.generate(from: #"[{"id": 1}, {"id": 2}]"#, language: .swift))
    #expect(Self.squeezed(code) == """
      typealias Response = [ResponseItem]

      struct ResponseItem: Codable {
          let id: Int // 1
      }
      """)
    let kotlin = try #require(ModelCodeGenerator.generate(from: #"[{"id": 1}]"#, language: .kotlin))
    #expect(kotlin.text.contains("typealias Response = List<ResponseItem>"))
  }

  @Test
  func `names keep to what the language allows`() throws {
    let json = #"{"class": 1, "1st": 2, "URLPath": "a", "user-name": "b", "user_name": "c", "": 3, "data": {"x": 1}}"#
    let swift = try #require(ModelCodeGenerator.generate(from: json, language: .swift))
    #expect(swift.text.contains("let `class`: Int"))
    #expect(swift.text.contains("let _1st: Int"))
    #expect(swift.text.contains("let urlPath: String"))
    #expect(swift.text.contains("let userName: String"))
    #expect(swift.text.contains("let userName2: String"))
    #expect(swift.text.contains("let field: Int"))
    #expect(swift.text.contains("let data: ResponseData"))
    #expect(swift.text.contains("case _1st = \"1st\""))
    #expect(swift.text.contains("case userName2 = \"user_name\""))

    let kotlin = try #require(ModelCodeGenerator.generate(from: #"{"when": 1, "class": 2, "self": 3}"#, language: .kotlin))
    #expect(kotlin.text.contains("val `when`: Int,"))
    #expect(kotlin.text.contains("val `class`: Int,"))
    #expect(kotlin.text.contains("val self: Int,"))
  }

  @Test
  func `objects of one shape under one name share a type, and others get their own`() throws {
    let json = """
      {"home": {"address": {"city": "a"}}, "work": {"address": {"city": "b"}}, "store": {"address": {"zip": 1}}}
      """
    let code = try #require(ModelCodeGenerator.generate(from: json, language: .swift))
    #expect(code.text.components(separatedBy: "struct Address: Codable").count == 2)
    #expect(code.text.contains("struct StoreAddress: Codable"))
  }

  @Test
  func `a long value is cut short in its comment, and an empty object says so`() throws {
    let long = String(repeating: "x", count: 80)
    let code = try #require(ModelCodeGenerator.generate(from: #"{"token": "\#(long)", "meta": {}}"#, language: .swift))
    #expect(code.text.contains("// \"" + String(repeating: "x", count: 22) + "…"))
    #expect(!code.text.contains(String(repeating: "x", count: 23)))
    #expect(code.text.contains("struct Meta: Codable {}  // no keys in the sample"))
  }

  @Test
  func `a body that doesn't parse is told from one with no shape`() {
    #expect(ModelCodeGenerator.read(#"{"a": "#, language: .swift) == .invalidJSON)
    #expect(ModelCodeGenerator.read("", language: .swift) == .invalidJSON)
    #expect(ModelCodeGenerator.read("42", language: .swift) == .noShape)
    #expect(ModelCodeGenerator.read(#""text""#, language: .kotlin) == .noShape)
    guard case .model = ModelCodeGenerator.read(#"{"a": 1}"#, language: .swift) else {
      Issue.record("an object has a model")
      return
    }
  }

  @Test(arguments: ["", "not json", "{\"a\": }", "42", "\"text\"", "null", "{\"a\": 1} trailing"])
  func `text that isn't a JSON object or array has no model`(text: String) {
    #expect(ModelCodeGenerator.generate(from: text, language: .swift) == nil)
  }

  @Test
  func `escapes in keys and values are read`() throws {
    let code = try #require(ModelCodeGenerator.generate(from: #"{"name": "café \"x\""}"#, language: .swift))
    #expect(Self.squeezed(code).contains(#"let name: String // "café \"x\"""#))
  }

  @Test
  func `a dollar sign in a key is escaped for Kotlin only`() throws {
    let json = #"{"$id": 1, "price": "$5"}"#
    let swift = try #require(ModelCodeGenerator.generate(from: json, language: .swift))
    #expect(swift.text.contains(#"case id = "$id""#))
    #expect(swift.text.contains(#"// "$5""#))

    let kotlin = try #require(ModelCodeGenerator.generate(from: json, language: .kotlin))
    #expect(kotlin.text.contains(#"@SerialName("\$id")"#))
    #expect(kotlin.text.contains(#"// "$5""#))
  }

  @Test
  func `a line break in a key or a value never breaks the line it is written on`() throws {
    let json = #"{"note": "one\r\ntwo", "a\r\nb": 1}"#
    for language in ModelCodeLanguage.allCases {
      let code = try #require(ModelCodeGenerator.generate(from: json, language: language))
      #expect(code.lines.allSatisfy { !$0.text.contains { $0.isNewline } })
      #expect(code.text.contains(#"// "one\r\ntwo""#))
      #expect(code.text.contains(#""a\r\nb""#))
    }
  }

  @Test
  func `a type is never named after what the generated code refers to`() throws {
    let json = #"{"coding_keys": {"a": 1}, "codable": {"b": 1}, "json_element": {"c": 1}, "serializable": {"d": 1}}"#
    let swift = try #require(ModelCodeGenerator.generate(from: json, language: .swift))
    #expect(swift.text.contains("let codingKeys: ResponseCodingKeys"))
    #expect(swift.text.contains("let codable: ResponseCodable"))

    let kotlin = try #require(ModelCodeGenerator.generate(from: json, language: .kotlin))
    #expect(kotlin.text.contains("val jsonElement: ResponseJsonElement,"))
    #expect(kotlin.text.contains("val serializable: ResponseSerializable,"))
  }

  @Test
  func `Kotlin imports only what the code uses`() throws {
    let plain = try #require(ModelCodeGenerator.generate(from: #"{"id": 1}"#, language: .kotlin))
    #expect(plain.text.hasPrefix("import kotlinx.serialization.Serializable\n\n@Serializable"))

    let numbers = try #require(ModelCodeGenerator.generate(from: "[1, 2]", language: .kotlin))
    #expect(numbers.text == "typealias Response = List<Int>")
  }

  @Test
  func `acronyms and common plurals keep their words`() throws {
    let json = """
      {"SHA256": "a", "MD5": "b", "IDs": [1], "URLs": ["c"], "OAuthToken": "d",
       "movies": [{"t": 1}], "statuses": [{"s": 1}], "series": [{"e": 1}], "children": [{"c": 1}]}
      """
    let code = try #require(ModelCodeGenerator.generate(from: json, language: .swift))
    for declaration in [
      "let sha256: String",
      "let md5: String",
      "let ids: [Int]",
      "let urls: [String]",
      "let oAuthToken: String",
      "let movies: [Movie]",
      "let statuses: [Status]",
      "let series: [Series]",
      "let children: [Child]",
    ] {
      #expect(code.text.contains(declaration))
    }
  }
}
