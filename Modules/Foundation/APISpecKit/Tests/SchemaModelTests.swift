import Foundation
import ModelCodeKit
import Testing
@testable import APISpecKit

struct SchemaModelTests {
  private static let spec = """
    openapi: 3.1.0
    info: { title: Events, version: "1" }
    paths:
      /events:
        get:
          responses:
            "200":
              description: The events.
              content:
                application/json:
                  schema: { $ref: "#/components/schemas/Event" }
                  examples:
                    open: { value: { identifier: "a", status: WAITING } }
                    done: { value: { identifier: "b", status: DONE } }
            "400":
              description: Bad request.
              content:
                application/json:
                  schema: { type: string }
            "404":
              description: None.
    components:
      schemas:
        Base:
          type: object
          required: [identifier]
          properties:
            identifier: { type: string, format: uuid, description: "The event's id." }
            secret: { type: string, writeOnly: true }
        Event:
          description: An event a store runs.
          allOf:
            - $ref: "#/components/schemas/Base"
            - type: object
              required: [status]
              properties:
                status: { type: string, enum: [WAITING, ACTIVE, DONE] }
                reward_point: { type: integer, format: int64 }
                started_at: { type: [string, "null"], format: date-time }
                owner:
                  oneOf:
                    - type: "null"
                    - $ref: "#/components/schemas/Owner"
                tags: { type: array, items: { type: string } }
                parent: { $ref: "#/components/schemas/Event" }
        Owner:
          type: object
          nullable: true
          properties:
            name: { type: string }
    """

  private static func scenarios() throws -> [APISpec.Scenario] {
    let spec = try APISpecReader.read(Data(Self.spec.utf8), fileName: "events")
    return try #require(spec.operations.first).scenarios
  }

  @Test
  func `a response's schema goes with each of its scenarios`() throws {
    let scenarios = try Self.scenarios()
    let open = try #require(scenarios.first { $0.exampleKey == "open" })
    let done = try #require(scenarios.first { $0.exampleKey == "done" })
    #expect(open.schema != nil)
    #expect(open.schema == done.schema)
    #expect(scenarios.first { $0.status == "400" }?.schema == nil)
    #expect(scenarios.first { $0.status == "404" }?.schema == nil)
  }

  @Test
  func `references, allOf and the null of a oneOf are read through`() throws {
    let schema = try #require(Self.scenarios().first?.schema)
    #expect(schema.kind == .object)
    #expect(schema.name == "Event")
    #expect(schema.description == "An event a store runs.")
    #expect(schema.properties.map(\.name) == [
      "identifier",
      "status",
      "reward_point",
      "started_at",
      "owner",
      "tags",
      "parent",
    ])

    let identifier = try #require(schema.properties.first { $0.name == "identifier" })
    #expect(identifier.isRequired)
    #expect(identifier.schema == ModelSchema(kind: .string, description: "The event's id.", format: "uuid"))

    let status = try #require(schema.properties.first { $0.name == "status" })
    #expect(status.isRequired)
    #expect(status.schema.enumValues == ["WAITING", "ACTIVE", "DONE"])

    let reward = try #require(schema.properties.first { $0.name == "reward_point" })
    #expect(reward.isRequired == false)
    #expect(reward.schema == ModelSchema(kind: .integer, format: "int64"))

    let started = try #require(schema.properties.first { $0.name == "started_at" })
    #expect(started.schema == ModelSchema(kind: .string, isNullable: true, format: "date-time"))

    let owner = try #require(schema.properties.first { $0.name == "owner" })
    #expect(owner.schema.kind == .object)
    #expect(owner.schema.name == "Owner")
    #expect(owner.schema.isNullable)
    #expect(owner.schema.properties.map(\.name) == ["name"])

    let tags = try #require(schema.properties.first { $0.name == "tags" })
    #expect(tags.schema == ModelSchema(kind: .array, items: ModelSchema(kind: .string)))
  }

  @Test
  func `a schema that holds itself stops at its name`() throws {
    let schema = try #require(Self.scenarios().first?.schema)
    let parent = try #require(schema.properties.first { $0.name == "parent" })
    #expect(parent.schema == ModelSchema(kind: .any, name: "Event"))
  }

  @Test
  func `the model of a scenario takes its types from the schema`() throws {
    let scenario = try #require(Self.scenarios().first)
    let code = try #require(ModelCodeGenerator.generate(
      from: scenario.body ?? "",
      schema: scenario.schema,
      language: .swift,
    ))
    #expect(code.text.contains("/// An event a store runs."))
    #expect(code.text.contains("struct Event: Codable {"))
    #expect(code.text.contains("let rewardPoint: Int?"))
    #expect(code.text.contains("let owner: Owner?"))
    #expect(code.missingRequiredCount == 0)
  }

  private static func schema(_ components: String, response: String) throws -> ModelSchema? {
    let yaml = """
      openapi: 3.0.3
      info: { title: Shop, version: "1" }
      paths:
        /orders:
          get:
            responses:
              "200":
                description: ok
                content:
                  \(response)
      components:
        schemas:
      \(components)
      """
    let spec = try APISpecReader.read(Data(yaml.utf8), fileName: "shop")
    return try #require(spec.operations.first?.scenarios.first).schema
  }

  @Test
  func `a description beside a reference is the key's own, and the type keeps its name through allOf`() throws {
    let schema = try #require(try Self.schema(
      """
          Money:
            type: object
            description: An amount and its currency.
            properties:
              amount: { type: integer }
          Order:
            type: object
            properties:
              total:
                $ref: "#/components/schemas/Money"
                description: What the buyer pays.
              refund:
                nullable: true
                allOf:
                  - $ref: "#/components/schemas/Money"
      """,
      response: ##"application/json: { schema: { $ref: "#/components/schemas/Order" } }"##,
    ))
    let total = try #require(schema.properties.first { $0.name == "total" })
    #expect(total.description == "What the buyer pays.")
    #expect(total.schema.description == "An amount and its currency.")
    #expect(total.schema.name == "Money")

    let refund = try #require(schema.properties.first { $0.name == "refund" })
    #expect(refund.description == nil)
    #expect(refund.schema.name == "Money")
    #expect(refund.schema.isNullable)

    let code = try #require(ModelCodeGenerator.generate(
      from: #"{"total": {"amount": 1}, "refund": null}"#,
      schema: schema,
      language: .swift,
    ))
    #expect(code.text.contains("/// What the buyer pays."))
    #expect(code.text.contains("/// An amount and its currency.\nstruct Money: Codable {"))
    #expect(code.text.components(separatedBy: "struct ").count == 3)
  }

  @Test
  func `a value that may be one of several objects has every option's keys, required where all require them`() throws {
    let schema = try #require(try Self.schema(
      """
          Card:
            type: object
            required: [kind, number]
            properties:
              kind: { type: string, enum: [card] }
              number: { type: string }
          Bank:
            type: object
            required: [kind, iban]
            properties:
              kind: { type: string, enum: [bank] }
              iban: { type: string }
      """,
      response: """
        application/json:
                          schema:
                            oneOf:
                              - $ref: "#/components/schemas/Card"
                              - $ref: "#/components/schemas/Bank"
                              - type: "null"
        """,
    ))
    #expect(schema.name == nil)
    #expect(schema.isNullable)
    #expect(schema.properties.map(\.name) == ["kind", "number", "iban"])
    #expect(schema.properties.map(\.isRequired) == [true, false, false])
    #expect(schema.properties[0].schema.enumValues == ["card", "bank"])

    let code = try #require(ModelCodeGenerator.generate(
      from: #"{"kind": "bank", "iban": "KR00"}"#,
      schema: schema,
      language: .swift,
    ))
    #expect(code.missingRequiredCount == 0)
    #expect(!code.text.contains("not in the spec"))
  }

  @Test
  func `options of different kinds leave the place open, and strings keep what they list`() {
    let text = ModelSchema(kind: .string, format: "uuid", enumValues: ["a"])
    #expect(SchemaModel.either([text, ModelSchema(kind: .object)]) == ModelSchema(kind: .any))
    #expect(
      SchemaModel.either([text, ModelSchema(kind: .string, enumValues: ["b"])])
        == ModelSchema(kind: .string, enumValues: ["a", "b"])
    )
    #expect(SchemaModel.either([text, ModelSchema(kind: .string)]) == ModelSchema(kind: .string))
  }

  @Test
  func `options' lists of listed values take either one's values`() {
    let card = ModelSchema(kind: .object, properties: [
      .init(name: "tags", schema: ModelSchema(kind: .array, items: ModelSchema(kind: .string, enumValues: ["card"])))
    ])
    let bank = ModelSchema(kind: .object, properties: [
      .init(name: "tags", schema: ModelSchema(kind: .array, items: ModelSchema(kind: .string, enumValues: ["bank"])))
    ])
    let tags = SchemaModel.either([card, bank]).properties.first?.schema
    #expect(tags?.items?.enumValues == ["card", "bank"])
  }

  @Test
  func `a schema of schemas that hold more schemas stays small`() throws {
    var components = ""
    for level in 0 ..< 7 {
      components += "    L\(level):\n      type: object\n      properties:\n        name: { type: string }\n"
      if level < 6 {
        for key in ["a", "b", "c"] {
          components += "        \(key): { $ref: \"#/components/schemas/L\(level + 1)\" }\n"
        }
      }
    }
    let schema = try #require(try Self.schema(
      components,
      response: ##"application/json: { schema: { $ref: "#/components/schemas/L0" } }"##,
    ))
    func count(_ schema: ModelSchema) -> Int {
      1 + schema.properties.reduce(0) { $0 + count($1.schema) } + (schema.items.map(count) ?? 0)
    }
    #expect(count(schema) <= SchemaModel.maximumValues + 7 * 4)
    #expect(schema.properties.map(\.name) == ["name", "a", "b", "c"])
    #expect(schema.properties.last?.schema.kind == .any)
  }

  @Test
  func `a response that isn't JSON keeps no schema`() throws {
    let components = """
          Order:
            type: object
            properties:
              id: { type: integer }
      """
    #expect(try Self.schema(
      components,
      response: ##"application/xml: { schema: { $ref: "#/components/schemas/Order" } }"##,
    ) == nil)
    #expect(try Self.schema(
      components,
      response: ##""*/*": { schema: { $ref: "#/components/schemas/Order" } }"##,
    ) != nil)
  }
}
