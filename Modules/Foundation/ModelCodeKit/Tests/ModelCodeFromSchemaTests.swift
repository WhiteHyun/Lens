import Foundation
import Testing
@testable import ModelCodeKit

struct ModelCodeFromSchemaTests {
  private static let schema: ModelSchema = .init(
    kind: .object,
    name: "StoryEvent",
    description: "An event a store runs for its stories.\n\nLonger notes that a model doesn't carry.",
    properties: [
      .init(
        name: "identifier",
        schema: ModelSchema(kind: .string, description: "The event's id.", format: "uuid"),
        isRequired: true,
      ),
      .init(
        name: "status",
        schema: ModelSchema(kind: .string, enumValues: ["WAITING", "ACTIVE", "DONE"]),
        isRequired: true,
      ),
      .init(name: "reward_point", schema: ModelSchema(kind: .integer, format: "int64"), isRequired: true),
      .init(
        name: "started_at",
        schema: ModelSchema(kind: .string, description: "When it opened.", isNullable: true, format: "date-time"),
        isRequired: true,
      ),
      .init(
        name: "write_condition",
        schema: ModelSchema(
          kind: .object,
          name: "WriteCondition",
          properties: [.init(name: "require_tag", schema: ModelSchema(kind: .boolean), isRequired: true)],
        ),
        isRequired: true,
      ),
      .init(name: "tags", schema: ModelSchema(kind: .array, items: ModelSchema(kind: .string)), isRequired: true),
      .init(name: "note", schema: ModelSchema(kind: .string)),
      .init(name: "store_identifier", schema: ModelSchema(kind: .string), isRequired: true),
    ],
  )

  private static let body = """
    {
      "identifier": "a1b2c3d4",
      "status": "WAITING",
      "reward_point": 500,
      "started_at": null,
      "write_condition": { "require_tag": true },
      "tags": [],
      "debug": 1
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
  func `the description decides the types, and the body shows where it parts ways`() throws {
    let code = try #require(ModelCodeGenerator.generate(from: Self.body, schema: Self.schema, language: .swift))
    #expect(Self.squeezed(code) == """
      /// An event a store runs for its stories.
      struct StoryEvent: Codable {
          /// The event's id.
          let identifier: String // "a1b2c3d4" · uuid
          let status: Status // "WAITING"
          let rewardPoint: Int // 500
          /// When it opened.
          let startedAt: String? // ISO 8601 date
          let writeCondition: WriteCondition
          let tags: [String]
          let note: String? // not in this body
          let storeIdentifier: String // required by the spec, not in this body
          let debug: Int // 1 · not in the spec

          enum CodingKeys: String, CodingKey {
              case identifier
              case status
              case rewardPoint = "reward_point"
              case startedAt = "started_at"
              case writeCondition = "write_condition"
              case tags
              case note
              case storeIdentifier = "store_identifier"
              case debug
          }
      }

      enum Status: String, Codable {
          case waiting = "WAITING"
          case active = "ACTIVE"
          case done = "DONE"
      }

      struct WriteCondition: Codable {
          let requireTag: Bool // true

          enum CodingKeys: String, CodingKey {
              case requireTag = "require_tag"
          }
      }
      """)
    #expect(code.unknownTypeCount == 0)
    #expect(code.missingRequiredCount == 1)
    #expect(code.lines.first(where: \.isMissingRequired)?.text.contains("storeIdentifier") == true)
  }

  @Test
  func `Kotlin takes the description's widths and writes KDoc`() throws {
    let code = try #require(ModelCodeGenerator.generate(from: Self.body, schema: Self.schema, language: .kotlin))
    let text = Self.squeezed(code)
    #expect(text.contains("/** An event a store runs for its stories. */\n@Serializable\ndata class StoryEvent("))
    #expect(text.contains("    /** The event's id. */\n    val identifier: String, // \"a1b2c3d4\" · uuid"))
    #expect(text.contains("val rewardPoint: Long, // 500"))
    #expect(text.contains("val startedAt: String? = null, // ISO 8601 date"))
    #expect(text.contains("val note: String? = null, // not in this body"))
    #expect(!text.contains("JsonElement"))
  }

  @Test
  func `a long description keeps its first paragraph, a line each`() throws {
    let schema = ModelSchema(
      kind: .object,
      properties: [
        .init(
          name: "a",
          schema: ModelSchema(kind: .string, description: "One.\nTwo. */ end\nThree.\nFour.\nFive.\n\nNot this."),
          isRequired: true,
        )
      ],
    )
    let swift = try #require(ModelCodeGenerator.generate(from: #"{"a": "x"}"#, schema: schema, language: .swift))
    #expect(Self.squeezed(swift).contains("    /// One.\n    /// Two. * / end\n    /// Three.\n    /// …\n    let a: String"))
    let kotlin = try #require(ModelCodeGenerator.generate(from: #"{"a": "x"}"#, schema: schema, language: .kotlin))
    #expect(Self.squeezed(kotlin)
      .contains("    /**\n     * One.\n     * Two. * / end\n     * Three.\n     * …\n     */\n    val a: String,"))
  }

  @Test
  func `the items of an array follow their schema, with values from every item`() throws {
    let schema = ModelSchema(
      kind: .array,
      items: ModelSchema(
        kind: .object,
        name: "Order",
        properties: [
          .init(name: "id", schema: ModelSchema(kind: .integer), isRequired: true),
          .init(name: "memo", schema: ModelSchema(kind: .string, isNullable: true), isRequired: true),
        ],
      ),
    )
    let code = try #require(ModelCodeGenerator.generate(
      from: #"[{"id": 1, "memo": null}, {"id": 2, "memo": "hi"}]"#,
      schema: schema,
      language: .swift,
    ))
    #expect(Self.squeezed(code) == """
      typealias Response = [Order]

      struct Order: Codable {
          let id: Int // 1
          let memo: String? // "hi"
      }
      """)
    #expect(code.missingRequiredCount == 0)
  }

  @Test
  func `where the description says nothing, the body is read, and with no body the type is open`() throws {
    let schema = ModelSchema(
      kind: .object,
      properties: [
        .init(name: "meta", schema: ModelSchema(kind: .object), isRequired: true),
        .init(name: "extra", schema: ModelSchema(kind: .any), isRequired: true),
        .init(name: "list", schema: ModelSchema(kind: .array), isRequired: true),
      ],
    )
    let withBody = try #require(ModelCodeGenerator.generate(
      from: #"{"meta": {"page": 1}, "extra": "x", "list": [1.5]}"#,
      schema: schema,
      language: .swift,
    ))
    let text = Self.squeezed(withBody)
    #expect(text.contains("let meta: Meta"))
    #expect(text.contains("let page: Int // 1"))
    #expect(text.contains(#"let extra: String // "x""#))
    #expect(text.contains("let list: [Double]"))
    #expect(withBody.unknownTypeCount == 0)

    let without = try #require(ModelCodeGenerator.generate(from: "{}", schema: schema, language: .swift))
    #expect(without.unknownTypeCount == 3)
    #expect(without.missingRequiredCount == 3)
    #expect(Self.squeezed(without)
      .contains("let extra: <#Type#> // required by the spec, not in this body · any value in the spec"))
  }

  @Test
  func `keys under a key the body lacks aren't each called missing`() throws {
    let schema = ModelSchema(
      kind: .object,
      properties: [
        .init(
          name: "owner",
          schema: ModelSchema(
            kind: .object,
            name: "Owner",
            properties: [.init(name: "name", schema: ModelSchema(kind: .string), isRequired: true)],
          ),
          isRequired: true,
        )
      ],
    )
    let code = try #require(ModelCodeGenerator.generate(from: "{}", schema: schema, language: .swift))
    #expect(code.missingRequiredCount == 1)
    #expect(Self.squeezed(code).contains("    let name: String\n"))
  }

  @Test
  func `a schema that isn't an object or array leaves the body to itself`() throws {
    let code = try #require(ModelCodeGenerator.generate(
      from: #"{"a": 1}"#,
      schema: ModelSchema(kind: .string),
      language: .swift,
    ))
    #expect(Self.squeezed(code).contains("struct Response: Codable {\n    let a: Int // 1"))
  }

  @Test
  func `a schema is kept small and reads back the same`() throws {
    let data = try JSONEncoder().encode(Self.schema)
    #expect(try JSONDecoder().decode(ModelSchema.self, from: data) == Self.schema)
    let plain = try JSONEncoder().encode(ModelSchema(kind: .string))
    #expect(String(decoding: plain, as: UTF8.self) == #"{"k":"string"}"#)
  }

  private static let order: ModelSchema = .init(
    kind: .object,
    properties: [
      .init(
        name: "items",
        schema: ModelSchema(kind: .array, items: ModelSchema(
          kind: .object,
          properties: [.init(name: "sku", schema: ModelSchema(kind: .string), isRequired: true)],
        )),
        isRequired: true,
      ),
      .init(
        name: "buyer",
        schema: ModelSchema(
          kind: .object,
          isNullable: true,
          properties: [.init(name: "name", schema: ModelSchema(kind: .string), isRequired: true)],
        ),
        isRequired: true,
      ),
    ],
  )

  @Test
  func `an empty array and a null object have no keys to miss`() throws {
    let code = try #require(ModelCodeGenerator.generate(
      from: #"{"items": [], "buyer": null}"#,
      schema: Self.order,
      language: .swift,
    ))
    #expect(code.missingRequiredCount == 0)
    #expect(!code.text.contains("not in this body"))
  }

  @Test
  func `a required key some items of an array lack is marked`() throws {
    let code = try #require(ModelCodeGenerator.generate(
      from: #"{"items": [{"sku": "a"}, {}], "buyer": {"name": "Kim"}}"#,
      schema: Self.order,
      language: .swift,
    ))
    #expect(code.missingRequiredCount == 1)
    let line = try #require(code.lines.first { $0.isMissingRequired })
    #expect(Self.squeezed(ModelCode(lines: [line])).contains("let sku: String // required by the spec, in 1 of 2"))
  }

  @Test
  func `a value the description's type doesn't allow says what the body has`() throws {
    let schema = ModelSchema(kind: .object, properties: [
      .init(name: "count", schema: ModelSchema(kind: .integer), isRequired: true),
      .init(name: "name", schema: ModelSchema(kind: .string), isRequired: true),
      .init(name: "big", schema: ModelSchema(kind: .integer), isRequired: true),
      .init(name: "ratio", schema: ModelSchema(kind: .number), isRequired: true),
    ])
    let body = #"{"count": "3", "name": null, "big": 3000000000, "ratio": 2}"#
    let swift = try #require(ModelCodeGenerator.generate(from: body, schema: schema, language: .swift))
    let text = Self.squeezed(swift)
    #expect(text.contains(#"let count: Int // "3" · a string in this body"#))
    #expect(text.contains("let name: String // null in this body"))
    #expect(text.contains("let ratio: Double // 2"))
    let kotlin = try #require(ModelCodeGenerator.generate(from: body, schema: schema, language: .kotlin))
    #expect(Self.squeezed(kotlin).contains("val big: Long,"))
  }
}
