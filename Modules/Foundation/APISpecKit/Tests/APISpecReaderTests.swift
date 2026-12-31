import Foundation
import Testing
@testable import APISpecKit

struct SpecDocumentTests {
  @Test
  func `an object keeps its members in the order the file wrote them`() throws {
    let value = try SpecDocument.read("zebra: 1\napple: 2\nmango: 3\n")

    #expect(value.members.map(\.key) == ["zebra", "apple", "mango"])
    #expect(value.jsonText == "{\n  \"zebra\": 1,\n  \"apple\": 2,\n  \"mango\": 3\n}")
  }

  @Test
  func `plain scalars follow YAML 1.2, so yes and dates stay text`() throws {
    let value = try SpecDocument.read("""
      a: 200
      b: "200"
      c: yes
      d: 2024-01-01
      e: 1.50
      f: true
      g: ~
      h: -3
      i: 1e3
      j: 010
      k: v1
      """)

    #expect(value["a"] == .int(200))
    #expect(value["b"] == .string("200"))
    #expect(value["c"] == .string("yes"))
    #expect(value["d"] == .string("2024-01-01"))
    #expect(value["e"] == .double(1.5))
    #expect(value["f"] == .bool(true))
    #expect(value["g"] == .null)
    #expect(value["h"] == .int(-3))
    #expect(value["i"] == .double(1000))
    #expect(value["j"] == .int(10))
    #expect(value["k"] == .string("v1"))
  }

  @Test
  func `a scalar tagged as a string stays text`() throws {
    let value = try SpecDocument.read("zip: !!str 01234\ncount: 01234\nword: hello\n")

    #expect(value["zip"] == .string("01234"))
    #expect(value["count"] == .int(1234))
    #expect(value["word"] == .string("hello"))
  }

  @Test
  func `JSON reads through the same parser, order kept`() throws {
    let value = try SpecDocument.read(#"{"b": [1, 2.5, null], "a": {"path": "a\/b", "text": "한글 é"}}"#)

    #expect(value.members.map(\.key) == ["b", "a"])
    #expect(value["b"] == .array([.int(1), .double(2.5), .null]))
    #expect(value["a"]?["path"] == .string("a/b"))
    #expect(value["a"]?["text"] == .string("한글 é"))
  }

  @Test
  func `an alias and a merge key copy what they point at`() throws {
    let value = try SpecDocument.read("""
      base: &base
        msg: hello
        code: 1
      copy: *base
      merged:
        <<: *base
        code: 2
      """)

    #expect(value["copy"] == value["base"])
    #expect(value["merged"]?["code"] == .int(2))
    #expect(value["merged"]?["msg"] == .string("hello"))
  }

  @Test
  func `text that isn't YAML says where it breaks`() {
    #expect {
      try SpecDocument.read("a: [1, 2\nb: 3")
    } throws: { error in
      guard case let .syntax(message) = error as? APISpecReadError else { return false }
      return message.contains("line")
    }
  }

  @Test
  func `JSON text escapes what a string can't hold raw`() {
    #expect(SpecValue.string("a\"b\\c\n\u{01}").jsonText == #""a\"b\\c\n\u0001""#)
    #expect(SpecValue.array([]).jsonText == "[]")
    #expect(SpecValue.object([]).jsonText == "{}")
    #expect(SpecValue.double(.nan).jsonText == "null")
    #expect(SpecValue.double(12).jsonText == "12")
  }

  @Test
  func `a JSON pointer walks objects and arrays and unescapes its tokens`() throws {
    let value = try SpecDocument.read(#"{"a/b": {"c~d": [10, 20]}}"#)

    #expect(value.value(atPointer: "/a~1b/c~0d/1") == .int(20))
    #expect(value.value(atPointer: "/a~1b/missing") == nil)
    #expect(value.value(atPointer: "") == value)
  }
}

struct APISpecReaderTests {
  private func operation(_ title: String, in spec: APISpec) throws -> APISpec.Operation {
    try #require(spec.operations.first { $0.title == title })
  }

  private func scenario(_ label: String, of title: String, in spec: APISpec) throws -> APISpec.Scenario {
    try #require(operation(title, in: spec).scenarios.first { $0.label == label })
  }

  @Test
  func `the title, servers and operations come out in the file's order`() throws {
    let spec = try BookshopSpec.spec()

    #expect(spec.title == "Bookshop API")
    #expect(spec.version == "v1")
    #expect(spec.servers.map(\.host) == ["dev.bookshop.example", "staging.bookshop.example"])
    #expect(spec.servers.map(\.basePath) == ["/api", "/api"])
    #expect(spec.servers.map(\.note) == ["Development", "Staging"])
    #expect(spec.operations.map(\.title) == [
      "POST /books",
      "GET /books/{book_id}",
      "DELETE /books/{book_id}",
      "GET /books/{book_id}/cover.png",
    ])
    #expect(spec.operations.map(\.summary) == ["Add a book", "Read a book", nil, "Read a cover"])
    #expect(spec.unresolvedReferences.isEmpty)
  }

  @Test
  func `each named example is a scenario with its summary and body`() throws {
    let spec = try BookshopSpec.spec()
    let labels = try operation("POST /books", in: spec).scenarios.map(\.label)

    #expect(labels == ["201", "400 missing-title", "400 duplicate-isbn", "471 supplier-empty", "default"])

    let duplicate = try scenario("400 duplicate-isbn", of: "POST /books", in: spec)
    #expect(duplicate.statusCode == 400)
    #expect(duplicate.exampleKey == "duplicate-isbn")
    #expect(duplicate.summary == "The ISBN is taken")
    #expect(duplicate.source == .namedExample)
    #expect(duplicate.contentType == "application/json")
    #expect(duplicate.body == "{\n  \"msg\": \"isbn already exists\",\n  \"isbn\": \"9780441013593\"\n}")
  }

  @Test
  func `a request body's examples are not scenarios`() throws {
    let spec = try BookshopSpec.spec()

    #expect(spec.operations.flatMap(\.scenarios).allSatisfy { $0.exampleKey != "novel" })
    #expect(spec.scenarioCount == 11)
  }

  @Test
  func `a single example is one scenario for its status`() throws {
    let created = try scenario("201", of: "POST /books", in: BookshopSpec.spec())

    #expect(created.exampleKey == nil)
    #expect(created.source == .example)
    #expect(created.summary == "Created")
    #expect(created.body == "{\n  \"identifier\": 7,\n  \"title\": \"Dune\"\n}")
  }

  @Test
  func `a custom status code is kept as written`() throws {
    let spec = try BookshopSpec.spec()

    let supplier = try scenario("471 supplier-empty", of: "POST /books", in: spec)
    #expect(supplier.statusCode == 471)
    #expect(!supplier.isStatusAssumed)

    let archived = try scenario("250", of: "GET /books/{book_id}", in: spec)
    #expect(archived.statusCode == 250)
    #expect(archived.body == "{\n  \"archived\": true\n}")
  }

  @Test
  func `default answers 500 and a range its first code, both marked as assumed`() throws {
    let spec = try BookshopSpec.spec()

    let fallback = try scenario("default", of: "POST /books", in: spec)
    #expect(fallback.statusCode == 500)
    #expect(fallback.isStatusAssumed)
    #expect(fallback.source == .schema)
    #expect(fallback.body == "{\n  \"msg\": \"string\",\n  \"code\": 0\n}")

    let range = try scenario("5XX", of: "GET /books/{book_id}", in: spec)
    #expect(range.statusCode == 500)
    #expect(range.isStatusAssumed)
    #expect(range.body == nil)
    #expect(range.source == .none)
  }

  @Test
  func `an example and a response behind a $ref are followed`() throws {
    let spec = try BookshopSpec.spec()

    let supplier = try scenario("471 supplier-empty", of: "POST /books", in: spec)
    #expect(supplier.summary == "The supplier has none")
    #expect(supplier.body == "{\n  \"msg\": \"supplier has no stock\"\n}")

    let missing = try scenario("404 unknown-book", of: "GET /books/{book_id}", in: spec)
    #expect(missing.summary == "The id names no book")
    #expect(missing.body == "{\n  \"msg\": \"book not found\"\n}")
  }

  @Test
  func `a schema-only response gets a body made from the schema`() throws {
    let book = try scenario("200", of: "GET /books/{book_id}", in: BookshopSpec.spec())

    #expect(book.source == .schema)
    #expect(book.body == """
      {
        "identifier": "00000000-0000-0000-0000-000000000000",
        "title": "string",
        "price": 1.5,
        "pages": 0,
        "state": "IN_STOCK",
        "published_at": "2024-01-01T00:00:00Z",
        "author": {
          "name": "Frank Herbert",
          "born": "2024-01-01"
        },
        "translator": {
          "name": "Frank Herbert",
          "born": "2024-01-01"
        },
        "tags": [
          "string"
        ],
        "category": {
          "name": "string",
          "children": []
        }
      }
      """)
  }

  @Test
  func `a response without content is an empty scenario`() throws {
    let deleted = try scenario("204", of: "DELETE /books/{book_id}", in: BookshopSpec.spec())

    #expect(deleted.statusCode == 204)
    #expect(deleted.body == nil)
    #expect(deleted.contentType == nil)
    #expect(deleted.summary == "Deleted")
  }

  @Test
  func `of several media types the JSON one is served`() throws {
    let cover = try scenario("200", of: "GET /books/{book_id}/cover.png", in: BookshopSpec.spec())

    #expect(cover.contentType == "application/json")
    #expect(cover.body == "{\n  \"url\": \"https://covers.example/7.png\"\n}")
  }

  @Test
  func `a text example is served as written, and JSON written as text is kept`() {
    #expect(APISpecReader.body(.string("plain words"), contentType: "text/plain") == "plain words")
    #expect(APISpecReader.body(.string("{\"a\":1}"), contentType: "application/json") == "{\"a\":1}")
    #expect(APISpecReader.body(.string("not json"), contentType: "application/problem+json") == "\"not json\"")
    #expect(APISpecReader.body(.int(3), contentType: "text/plain") == "3")
  }

  @Test
  func `a reference outside the file is listed and its scenario stays empty`() throws {
    let spec = try BookshopSpec.spec("""
      openapi: 3.0.3
      info: { title: Refs }
      paths:
        /a:
          get:
            responses:
              '200':
                description: ok
                content:
                  application/json:
                    schema:
                      $ref: 'other.yaml#/components/schemas/A'
              '404':
                $ref: '#/components/responses/Missing'
      """)

    #expect(spec.unresolvedReferences == ["other.yaml#/components/schemas/A", "#/components/responses/Missing"])
    #expect(spec.operations[0].scenarios.map(\.label) == ["200"])
    #expect(spec.operations[0].scenarios[0].body == "null")
  }

  @Test
  func `server variables take their defaults, and a server without a host matches any`() throws {
    let spec = try BookshopSpec.spec("""
      openapi: 3.0.0
      info: { title: Servers }
      servers:
        - url: https://{env}.example.com:{port}/v2
          variables:
            env: { default: api }
            port: { default: '8443' }
        - url: https://api.example.com:443
        - url: http://localhost:80/
        - url: /relative
        - url: https://{tenant}.example.com
      paths:
        /a:
          get:
            responses:
              '200': { description: ok }
      """)

    #expect(spec.servers.map(\.url) == [
      "https://api.example.com:8443/v2",
      "https://api.example.com:443",
      "http://localhost:80/",
      "/relative",
    ])
    #expect(spec.servers.map(\.host) == ["api.example.com:8443", "api.example.com", "localhost", nil])
    #expect(spec.servers.map(\.hostName) == ["api.example.com", "api.example.com", "localhost", nil])
    #expect(spec.servers.map(\.basePath) == ["/v2", "", "", "/relative"])
  }

  @Test
  func `a server written without a scheme still names its host`() {
    let bare = APISpec.Server(url: "api.example.com/v1")
    #expect(bare.host == "api.example.com")
    #expect(bare.basePath == "/v1")

    let local = APISpec.Server(url: "localhost:8080/api")
    #expect(local.host == "localhost:8080")
    #expect(local.hostName == "localhost")
    #expect(local.basePath == "/api")

    let relative = APISpec.Server(url: "v1")
    #expect(relative.host == nil)
    #expect(relative.basePath == "/v1")
  }

  @Test
  func `a wildcard media type names no content type to serve`() throws {
    let spec = try BookshopSpec.spec("""
      openapi: 3.0.1
      info: { title: Wild }
      paths:
        /a:
          get:
            responses:
              '200':
                description: ok
                content:
                  '*/*':
                    schema:
                      type: object
                      properties:
                        ok: { type: boolean }
      """)

    let scenario = spec.operations[0].scenarios[0]
    #expect(scenario.contentType == nil)
    #expect(scenario.body == "{\n  \"ok\": true\n}")
  }

  @Test
  func `properties beside oneOf belong to every option`() throws {
    let spec = try BookshopSpec.spec("""
      openapi: 3.1.0
      info: { title: Pay }
      paths:
        /a:
          get:
            responses:
              '200':
                description: ok
                content:
                  application/json:
                    schema:
                      type: object
                      properties:
                        id: { type: integer }
                      oneOf:
                        - type: "null"
                        - properties:
                            card: { type: string }
                        - properties:
                            bank: { type: string }
      """)

    #expect(spec.operations[0].scenarios[0].body == "{\n  \"id\": 0,\n  \"card\": \"string\"\n}")
  }

  @Test
  func `a bound no Int holds stays a number, and a huge schema stops growing`() throws {
    let spec = try BookshopSpec.spec("""
      openapi: 3.1.0
      info: { title: Big }
      paths:
        /bound:
          get:
            responses:
              '200':
                description: ok
                content:
                  application/json:
                    schema:
                      type: object
                      properties:
                        huge: { type: integer, minimum: 1.0e+30 }
                        fraction: { type: number, minimum: 0.5 }
                        next: { type: integer, exclusiveMinimum: 9 }
        /wide:
          get:
            responses:
              '200':
                description: ok
                content:
                  application/json:
                    schema:
                      $ref: '#/components/schemas/L0'
      components:
        schemas:
          L0: { type: object, properties: { a: { $ref: '#/components/schemas/L1' }, b: { $ref: '#/components/schemas/L1' }, c: { $ref: '#/components/schemas/L1' }, d: { $ref: '#/components/schemas/L1' } } }
          L1: { type: object, properties: { a: { $ref: '#/components/schemas/L2' }, b: { $ref: '#/components/schemas/L2' }, c: { $ref: '#/components/schemas/L2' }, d: { $ref: '#/components/schemas/L2' } } }
          L2: { type: object, properties: { a: { $ref: '#/components/schemas/L3' }, b: { $ref: '#/components/schemas/L3' }, c: { $ref: '#/components/schemas/L3' }, d: { $ref: '#/components/schemas/L3' } } }
          L3: { type: object, properties: { a: { $ref: '#/components/schemas/L4' }, b: { $ref: '#/components/schemas/L4' }, c: { $ref: '#/components/schemas/L4' }, d: { $ref: '#/components/schemas/L4' } } }
          L4: { type: object, properties: { a: { $ref: '#/components/schemas/L5' }, b: { $ref: '#/components/schemas/L5' }, c: { $ref: '#/components/schemas/L5' }, d: { $ref: '#/components/schemas/L5' } } }
          L5: { type: object, properties: { a: { $ref: '#/components/schemas/L6' }, b: { $ref: '#/components/schemas/L6' }, c: { $ref: '#/components/schemas/L6' }, d: { $ref: '#/components/schemas/L6' } } }
          L6: { type: object, properties: { a: { $ref: '#/components/schemas/L7' }, b: { $ref: '#/components/schemas/L7' }, c: { $ref: '#/components/schemas/L7' }, d: { $ref: '#/components/schemas/L7' } } }
          L7: { type: object, properties: { a: { type: string }, b: { type: string }, c: { type: string }, d: { type: string } } }
      """)

    #expect(spec.operations[0].scenarios[0].body == "{\n  \"huge\": 1e+30,\n  \"fraction\": 0.5,\n  \"next\": 10\n}")

    let wide = try #require(spec.operations[1].scenarios[0].body)
    let leaves = wide.components(separatedBy: "\"string\"").count - 1
    #expect(leaves > 0)
    #expect(leaves < SchemaExample.maximumValues)
    #expect((try? JSONSerialization.jsonObject(with: Data(wide.utf8))) != nil)
  }

  @Test
  func `what isn't an OpenAPI 3 spec is refused with the reason`() {
    func error(_ text: String) -> APISpecReadError? {
      do {
        _ = try BookshopSpec.spec(text)
        return nil
      } catch {
        return error
      }
    }

    #expect(error("swagger: '2.0'\npaths: {}") == .swagger2)
    #expect(error("openapi: 4.0.0\npaths: {}") == .unsupportedVersion("4.0.0"))
    #expect(error("name: lens\nversion: 1") == .notASpec)
    #expect(error("- 1\n- 2") == .notASpec)
    #expect(error("") == .notASpec)
    #expect(error("openapi: 3.1.0\ninfo: { title: Empty }\npaths: {}") == .noOperations)
  }

  @Test
  func `a spec without a title is named after its file`() throws {
    let spec = try BookshopSpec.spec("""
      openapi: 3.0.0
      paths:
        /a:
          get:
            responses:
              '200': { description: ok }
      """)

    #expect(spec.title == "bookshop")
    #expect(spec.servers.isEmpty)
  }

  @Test
  func `a JSON spec reads the same as YAML`() throws {
    let spec = try BookshopSpec.spec(#"""
      {"openapi": "3.0.3", "info": {"title": "J"}, "paths": {"/a/{id}": {"put": {"responses": {
        "200": {"description": "ok", "content": {"application/json": {"examples": {
          "second": {"summary": "S", "value": {"z": 1, "a": [true]}},
          "first": {"value": "text"}
        }}}}
      }}}}}
      """#)

    let scenarios = spec.operations[0].scenarios
    #expect(scenarios.map(\.label) == ["200 second", "200 first"])
    #expect(scenarios[0].body == "{\n  \"z\": 1,\n  \"a\": [\n    true\n  ]\n}")
    #expect(scenarios[1].body == "\"text\"")
    #expect(scenarios[1].summary == "ok")
  }
}
