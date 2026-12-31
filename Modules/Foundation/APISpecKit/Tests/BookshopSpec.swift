import Foundation
@testable import APISpecKit

enum BookshopSpec {
  // swiftformat:disable:next propertyTypes
  static let spaceID = UUID(uuidString: "00000000-0000-0000-0000-0000000000A1")!

  static func spec(_ text: String = yaml) throws(APISpecReadError) -> APISpec {
    try APISpecReader.read(Data(text.utf8), fileName: "bookshop")
  }

  static func yaml(removing marker: String, lines count: Int) -> String {
    var lines = yaml.components(separatedBy: "\n")
    guard let index = lines.firstIndex(where: { $0.contains(marker) }) else { return yaml }
    lines.removeSubrange(index ..< min(index + count, lines.count))
    return lines.joined(separator: "\n")
  }

  static func yaml(inserting added: [String], before marker: String) -> String {
    var lines = yaml.components(separatedBy: "\n")
    guard let index = lines.firstIndex(where: { $0.contains(marker) }) else { return yaml }
    let indent = String(lines[index].prefix { $0 == " " })
    lines.insert(contentsOf: added.map { indent + $0 }, at: index)
    return lines.joined(separator: "\n")
  }

  static let yaml = """
    openapi: 3.1.0
    info:
      title: Bookshop API
      version: v1
    servers:
      - url: https://dev.bookshop.example/api
        description: Development
      - url: https://staging.bookshop.example/api/
        description: Staging
    paths:
      /books:
        post:
          summary: Add a book
          operationId: createBook
          requestBody:
            content:
              application/json:
                examples:
                  novel:
                    summary: A request example, which is no scenario
                    value: { title: Dune }
          responses:
            '201':
              description: Created
              content:
                application/json:
                  example:
                    identifier: 7
                    title: Dune
            '400':
              description: The request is wrong
              content:
                application/json:
                  schema:
                    $ref: '#/components/schemas/Error'
                  examples:
                    missing-title:
                      summary: The title is missing
                      value:
                        msg: title is required
                    duplicate-isbn:
                      summary: The ISBN is taken
                      value:
                        msg: isbn already exists
                        isbn: "9780441013593"
            '471':
              description: Out of stock at the supplier
              content:
                application/json:
                  examples:
                    supplier-empty:
                      $ref: '#/components/examples/SupplierEmpty'
            default:
              description: Anything else
              content:
                application/json:
                  schema:
                    $ref: '#/components/schemas/Error'
      /books/{book_id}:
        parameters:
          - name: book_id
            in: path
            required: true
            schema:
              type: integer
        get:
          summary: Read a book
          responses:
            200:
              description: The book
              content:
                application/json:
                  schema:
                    $ref: '#/components/schemas/Book'
            250:
              description: The book, from the archive
              content:
                application/json:
                  schema:
                    type: object
                    properties:
                      archived:
                        type: boolean
            '404':
              $ref: '#/components/responses/NotFound'
            5XX:
              description: The server failed
        delete:
          responses:
            '204':
              description: Deleted
      /books/{book_id}/cover.png:
        get:
          summary: Read a cover
          responses:
            '200':
              description: The cover
              content:
                image/png:
                  schema:
                    type: string
                    format: binary
                application/json:
                  example: { url: "https://covers.example/7.png" }
    components:
      examples:
        SupplierEmpty:
          summary: The supplier has none
          value:
            msg: supplier has no stock
      responses:
        NotFound:
          description: No such book
          content:
            application/json:
              examples:
                unknown-book:
                  summary: The id names no book
                  value:
                    msg: book not found
      schemas:
        Error:
          type: object
          properties:
            msg:
              type: string
            code:
              type: [integer, "null"]
        Author:
          type: object
          properties:
            name:
              type: string
              example: Frank Herbert
            born:
              type: string
              format: date
        Category:
          type: object
          properties:
            name:
              type: string
            children:
              type: array
              items:
                $ref: '#/components/schemas/Category'
        Book:
          allOf:
            - type: object
              properties:
                identifier:
                  type: string
                  format: uuid
                title:
                  type: string
                price:
                  type: number
                  minimum: 1.5
                pages:
                  type: integer
                state:
                  type: string
                  enum: [IN_STOCK, SOLD_OUT]
                published_at:
                  type: string
                  format: date-time
                password:
                  type: string
                  writeOnly: true
            - type: object
              properties:
                author:
                  $ref: '#/components/schemas/Author'
                translator:
                  oneOf:
                    - type: "null"
                    - $ref: '#/components/schemas/Author'
                tags:
                  type: array
                  items:
                    type: string
                category:
                  $ref: '#/components/schemas/Category'
    """
}
