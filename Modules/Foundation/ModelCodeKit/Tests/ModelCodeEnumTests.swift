import Foundation
import Testing
@testable import ModelCodeKit

struct ModelCodeEnumTests {
  private static let schema: ModelSchema = .init(
    kind: .object,
    name: "Order",
    properties: [
      .init(
        name: "state",
        schema: ModelSchema(kind: .string, name: "OrderState", enumValues: ["placed", "pending_review", "default"]),
        isRequired: true,
      ),
      .init(
        name: "labels",
        schema: ModelSchema(kind: .array, items: ModelSchema(kind: .string, enumValues: ["new", "sale"])),
        isRequired: true,
      ),
      .init(name: "priority", schema: ModelSchema(kind: .integer, enumValues: ["1", "2", "3"]), isRequired: true),
    ],
  )

  private static func squeezed(_ code: ModelCode) -> String {
    code.lines.map { line in
      let indent = line.text.prefix { $0 == " " }
      let rest = line.text.dropFirst(indent.count).split(separator: " ", omittingEmptySubsequences: true)
      return indent + rest.joined(separator: " ")
    }.joined(separator: "\n")
  }

  @Test
  func `Swift takes the listed values as a String enum, named for the spec's type`() throws {
    let body = #"{ "state": "placed", "labels": ["new"], "priority": 2 }"#
    let code = try #require(ModelCodeGenerator.generate(from: body, schema: Self.schema, language: .swift))
    #expect(Self.squeezed(code) == """
      struct Order: Codable {
          let state: OrderState // "placed"
          let labels: [Label]
          let priority: Int // 2 · one of: 1, 2, 3
      }

      enum OrderState: String, Codable {
          case placed
          case pendingReview = "pending_review"
          case `default`
      }

      enum Label: String, Codable {
          case new
          case sale
      }
      """)
    #expect(code.unlistedValues.isEmpty)
  }

  @Test
  func `Kotlin writes an enum class with each value's name`() throws {
    let body = #"{ "state": "placed", "labels": [], "priority": 1 }"#
    let code = try #require(ModelCodeGenerator.generate(from: body, schema: Self.schema, language: .kotlin))
    let text = Self.squeezed(code)
    #expect(text.contains("""
      @Serializable
      enum class OrderState {
          @SerialName("placed")
          PLACED,
          @SerialName("pending_review")
          PENDING_REVIEW,
          @SerialName("default")
          DEFAULT,
      }
      """))
    #expect(text.contains("val state: OrderState,"))
    #expect(text.contains("val labels: List<Label>,"))
  }

  @Test
  func `a value the spec doesn't list is marked, in an array's items too`() throws {
    let body = #"{ "state": "on_hold", "labels": ["new", "clearance", "clearance"], "priority": 9 }"#
    let code = try #require(ModelCodeGenerator.generate(from: body, schema: Self.schema, language: .swift))
    #expect(code.unlistedValues == ["on_hold", "clearance"])
    let state = try #require(code.lines.first { $0.text.contains("let state") })
    #expect(state.unlistedValues == ["on_hold"])
    #expect(state.isMarked)
    #expect(state.text.hasSuffix(#"// "on_hold" not in the spec's values"#))
    let priority = try #require(code.lines.first { $0.text.contains("let priority") })
    #expect(!priority.isMarked)

    let twice = try #require(ModelCodeGenerator.generate(
      from: #"{ "state": "gone", "labels": ["gone"], "priority": 1 }"#,
      schema: Self.schema,
      language: .swift,
    ))
    #expect(twice.unlistedValues == ["gone"])
  }
}
