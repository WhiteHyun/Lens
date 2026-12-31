import Foundation
import Testing
@testable import LensFoundation

struct SharedHeadersTests {
  private let outer = id(1)
  private let inner = id(2)

  private static func id(_ number: UInt8) -> UUID {
    UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, number))
  }

  private func header(_ name: String, _ value: String) -> OrderedRequestHeader {
    OrderedRequestHeader(name: name, value: value)
  }

  @Test
  func `a sensitive header with its value written out shares a credential`() {
    #expect(SharedHeaders.sharesCredential(header("Authorization", "Bearer abc123")))
    #expect(SharedHeaders.sharesCredential(header(" cookie ", "session=1")))
    #expect(!SharedHeaders.sharesCredential(header("Authorization", "Bearer {{token}}")))
    #expect(!SharedHeaders.sharesCredential(header("Authorization", "  ")))
    #expect(!SharedHeaders.sharesCredential(header("X-Tenant", "acme")))
  }

  @Test
  func `a request overrides an inherited header by naming it, in any case`() {
    #expect(SharedHeaders.isOverridden("Authorization", by: ["Accept", " authorization "]))
    #expect(!SharedHeaders.isOverridden("Authorization", by: ["Accept"]))
    #expect(!SharedHeaders.isOverridden("", by: [""]))
  }

  @Test
  func `a header another Mac left alone keeps its row, and one it changed takes the value in place`() {
    let rows = [
      HeaderField(id: Self.id(11), name: " X-Tenant ", value: "a"),
      HeaderField(id: Self.id(12), name: "Accept", value: "*/*"),
      HeaderField(id: Self.id(13), name: "X-Old", value: "1"),
    ]
    let shown = SharedHeaders.rows(
      rows,
      showing: [header("X-New", "2"), header("Accept", "text/html"), header("X-Tenant", "a")],
    ) { Self.id(99) }
    #expect(shown == [
      HeaderField(id: Self.id(99), name: "X-New", value: "2"),
      HeaderField(id: Self.id(12), name: "Accept", value: "text/html"),
      HeaderField(id: Self.id(11), name: " X-Tenant ", value: "a"),
    ])
  }

  @Test
  func `a header renamed elsewhere in its case alone has the new name in its row`() {
    let rows = [
      HeaderField(id: Self.id(11), name: "x-api-key", value: "1"),
      HeaderField(id: Self.id(12), name: "Accept ", value: "*/*"),
    ]
    let shown = SharedHeaders.rows(rows, showing: [header("X-API-Key", "1"), header("Accept", "*/*")]) { Self.id(99) }
    #expect(shown == [HeaderField(id: Self.id(11), name: "X-API-Key", value: "1"), rows[1]])
  }

  @Test
  func `rows that aren't stored yet stay where they are when the list changes`() {
    let rows = [
      HeaderField(id: Self.id(11), name: "Host", value: "example.com"),
      HeaderField(id: Self.id(12), name: "Accept", value: "*/*"),
      HeaderField(id: Self.id(13), name: "", value: "typed before its name"),
      HeaderField(id: Self.id(14)),
    ]
    let shown = SharedHeaders.rows(rows, showing: [header("Accept", "*/*"), header("X-New", "2")]) { Self.id(99) }
    #expect(shown.map(\.id) == [11, 12, 13, 14, 99].map(Self.id))

    let emptied = SharedHeaders.rows(rows, showing: []) { Self.id(99) }
    #expect(emptied == [rows[0], rows[2], rows[3]])
  }

  @Test
  func `two headers of one name keep a row each`() {
    let rows = [
      HeaderField(id: Self.id(11), name: "Cookie", value: "a=1"),
      HeaderField(id: Self.id(12), name: "Cookie", value: "b=2"),
    ]
    let shown = SharedHeaders.rows(rows, showing: [header("Cookie", "b=2"), header("cookie", "a=3")]) { Self.id(99) }
    #expect(shown == [
      HeaderField(id: Self.id(12), name: "Cookie", value: "b=2"),
      HeaderField(id: Self.id(11), name: "cookie", value: "a=3"),
    ])
  }

  @Test
  func `an inner collection's name replaces every outer row of that name`() {
    let rows = SharedHeaders.inherited(from: [
      (outer, [header("Authorization", "Bearer outer"), header("X-Tenant", "a"), header("authorization", "second")]),
      (inner, [header("AUTHORIZATION", "Bearer {{token}}")]),
    ])
    #expect(rows == [
      InheritedHeader(name: "X-Tenant", value: "a", collectionID: outer),
      InheritedHeader(name: "AUTHORIZATION", value: "Bearer {{token}}", collectionID: inner),
    ])
  }

  @Test
  func `one list's rows of the same name all stay`() {
    let rows = SharedHeaders.inherited(from: [(outer, [header("Cookie", "a=1"), header("Cookie", "b=2")])])
    #expect(rows.map(\.value) == ["a=1", "b=2"])
  }

  @Test
  func `a request sends inherited rows first and its own name wins`() {
    let request = RepeatableRequest(
      id: UUID(),
      source: .new,
      name: "Activity",
      method: "GET",
      urlString: "https://example.com",
      headers: [header("authorization", "Bearer mine"), header("Accept", "*/*")],
    )
    let merged = request.inheriting([
      InheritedHeader(name: "Authorization", value: "Bearer {{token}}", collectionID: outer),
      InheritedHeader(name: "X-Tenant", value: "{{tenant}}", collectionID: inner),
    ])
    #expect(merged.headers == [
      header("X-Tenant", "{{tenant}}"),
      header("authorization", "Bearer mine"),
      header("Accept", "*/*"),
    ])
    #expect(merged.variableNames == ["tenant"])
    #expect(merged.resolvingVariables(["tenant": "t1"]).headers.first == header("X-Tenant", "t1"))
  }

  @Test
  func `nothing inherited leaves the request as it is`() {
    let request = RepeatableRequest(id: UUID(), source: .new, name: "", method: "GET", urlString: "https://example.com")
    #expect(request.inheriting([]) == request)
  }

  @Test
  func `framing and connection names are reserved, whatever their case`() {
    #expect(SharedHeaders.isReserved("Content-Length"))
    #expect(SharedHeaders.isReserved(" host "))
    #expect(SharedHeaders.isReserved("TRANSFER-ENCODING"))
    #expect(SharedHeaders.isReserved("Connection"))
    #expect(!SharedHeaders.isReserved("Authorization"))
  }

  @Test
  func `a stored list trims names and drops rows without one`() {
    let cleaned = SharedHeaders.cleaned([header(" X-Tenant ", " a "), header("  ", "orphan")])
    #expect(cleaned == [header("X-Tenant", " a ")])
  }

  @Test
  func `a path runs from the top level down to the collection`() throws {
    let leaf = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000003"))
    let tree = CollectionTree(
      collections: [
        .init(id: outer, sortOrder: 0),
        .init(id: inner, parentID: outer, sortOrder: 0),
        .init(id: leaf, parentID: inner, sortOrder: 0),
      ],
      requests: [],
    )
    #expect(tree.path(to: leaf) == [outer, inner, leaf])
    #expect(tree.path(to: UUID()) == [])
  }

  @Test
  func `a cycle or a missing parent still ends`() throws {
    let lost = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000009"))
    let tree = CollectionTree(
      collections: [
        .init(id: outer, parentID: inner, sortOrder: 0),
        .init(id: inner, parentID: outer, sortOrder: 0),
        .init(id: lost, parentID: UUID(), sortOrder: 1),
      ],
      requests: [],
    )
    #expect(Set(tree.path(to: inner)) == [outer, inner])
    #expect(tree.path(to: inner).last == inner)
    #expect(tree.path(to: lost) == [lost])
  }
}
