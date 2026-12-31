import CustomDump
import Foundation
import LensFoundation
import ProxyEngine
import Testing
import WorkspaceStoreClient
@testable import Lens

struct CollectionImportTests {
  @Test
  func `postman tree and environment`() throws {
    let json = #"""
      {"info":{"name":"Demo"},"item":[{"name":"Users","item":[
        {"name":"Add","request":{"method":"POST","url":{"raw":"{{base}}/users?x=1&x=2"},
          "header":[{"key":"X","value":"test"},{"key":"skip","value":"ignored","disabled":true}],
          "body":{"mode":"raw","raw":"{}"}}},
        {"name":"Skipped","request":{"url":"https://example.com","body":{"mode":"file"}}}
      ]}]}
      """#
    let file = try CollectionImport(Data(json.utf8))
    #expect(file.count == 1)
    #expect(file.skipped == 1)
    #expect(file.plan.folders[1].parent == file.plan.folders[0].id)
    let request = try #require(file.plan.folders.last?.requests.first)
    #expect(request.urlString == "{{base}}/users?x=1&x=2")
    #expect(request.headers.map(\.name) == ["X"])
    expectNoDifference(request.unchecked, UncheckedRows(
      headers: [UncheckedRows.Header(position: 1, name: "skip", value: "ignored")]
    ))
    #expect(request.body == Data("{}".utf8))
    let env =
      try CollectionImport(Data(#"{"name":"Test","values":[{"key":"a","value":"b"},{"key":"c","value":"d","enabled":false}]}"#
          .utf8))
    #expect(env.plan.values == ["a": "b"])
    #expect(throws: CollectionImport.Failure.self) { try CollectionImport(Data("{}".utf8)) }
  }

  @Test
  func `open API uses server and path parameters`() throws {
    let json = #"""
      {"openapi":"3.0.0","info":{"title":"Demo","version":"1"},"servers":[{"url":"https://example.com/v1/"}],
      "paths":{"/items/{id}":{"get":{"responses":{"200":{"description":"ok"}}}}}}
      """#
    let file = try CollectionImport(Data(json.utf8))
    #expect(file.plan.folders.first?.requests.first?.urlString == "https://example.com/v1/items/{{id}}")
    #expect(file.specOnly)
  }

  @Test
  func `an unavailable capture does not turn response fields into deletions`() throws {
    let row = try HttpTransaction(
      sequenceNumber: 1,
      method: "POST",
      url: #require(URL(string: "https://example.com/orders")),
      host: "example.com",
      requestHeaders: [],
      requestBody: Data(#"{"amount":10000}"#.utf8),
      requestSize: 16,
      isHTTPS: true,
    )
    row.hasResponseBody = true
    row.responseBody = Data(#"{"total":10000}"#.utf8)
    let before = ResponseDifference.Snapshot(row)
    row.requestBody = Data(#"{"amount":30000}"#.utf8)
    row.responseBody = nil
    let missing = ResponseDifference.Snapshot(row)
    for diff in [ResponseDifference.compare(before, missing), ResponseDifference.compare(missing, before)] {
      #expect(diff.map(\.path) == ["Request.body.amount", String(localized: "Some captured bodies are unavailable.")])
    }
    row.hasResponseBody = false
    let empty = ResponseDifference.Snapshot(row)
    #expect(ResponseDifference.compare(before, empty).map(\.path) == ["Request.body.amount", "Response.body.total"])
  }

  @Test
  func `json diff preserves types and masks credentials`() {
    let before = Data(#"{"items":[{"price":2}],"token":"first","active":1,"a.b":true}"#.utf8)
    let after = Data(#"{"items":[{"price":3}],"token":"second","active":true,"a.b":true}"#.utf8)
    let diff = ResponseDifference.body("body", before, after)
    #expect(diff.map(\.path) == ["body.active", "body.items[0].price", "body.token"])
    #expect(diff.last?.new == "••••")
    #expect(ResponseDifference.body("body", Data(#"{"a":1,"b":2}"#.utf8), Data(#"{"b":2,"a":1}"#.utf8)).isEmpty)
  }

  @Test
  func `ignore only matching fields in the correct direction`() {
    let changes = [
      "Request.body.timestamp",
      "Params[0].timestamp",
      "Response.body.timestamp",
      "Response.headers.date",
      "Response.status",
    ].map {
      ResponseDifference(path: $0, old: "1", new: "2")
    }
    let groups = ResponseDifference.Groups(
      changes,
      ignoring: ["Response.body.timestamp", "Response.headers.date", "Response.status"],
    )
    #expect(groups.requests.map(\.path) == ["Request.body.timestamp", "Params[0].timestamp"])
    #expect(groups.responses.map(\.path) == ["Response.status"])
    let notice = ResponseDifference(path: "Missing", old: nil, new: nil)
    let hidden = ResponseDifference.Groups([changes[0]], ignoring: ["Request.body.timestamp"])
    #expect(hidden.allHidden)
    let missing = ResponseDifference.Groups([changes[0], notice], ignoring: ["Request.body.timestamp", "Missing"])
    #expect(missing.unavailable)
    #expect(!missing.allHidden)
  }
}
