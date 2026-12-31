import AppKit
import CustomDump
import Foundation
import ProxyEngine
import SwiftUI
import Testing
@testable import Lens

@MainActor
struct TrafficDifferencesTests {
  private static let openOrder = "H4sIAAAAAAAA/6tWykxRsjI0MDHSUSouSSxJVbJSyi9IzVOqBQDfwStQGgAAAA=="
  private static let paidOrder = "H4sIAAAAAAAA/6tWykxRsjI0MDHSUSouSSxJVbJSKkgEitUCAM31argaAAAA"

  private func row(
    method: String = "GET",
    path: String = "/orders/1042",
    headers: [(String, String)] = [],
    requestBody: Data? = nil,
    status: Int = 200,
    responseHeaders: [(String, String)] = [],
    body: Data? = nil,
  ) throws -> HttpTransaction {
    let row = try HttpTransaction(
      sequenceNumber: 1,
      method: method,
      url: #require(URL(string: "https://api.example.test" + path)),
      host: "api.example.test",
      requestHeaders: headers,
      requestBody: requestBody,
      requestSize: 0,
      isHTTPS: true,
      connectionState: .completed,
    )
    row.statusCode = status
    row.responseHeaders = responseHeaders
    row.responseBody = body
    row.hasResponseBody = body != nil
    return row
  }

  private func compare(_ one: HttpTransaction, _ other: HttpTransaction) -> [ResponseDifference] {
    ResponseDifference.compare(ResponseDifference.Snapshot(one), ResponseDifference.Snapshot(other))
  }

  @Test
  func `compressed bodies are compared by what they say`() throws {
    let headers = [("Content-Type", "application/json"), ("Content-Encoding", "gzip")]
    let open = try row(responseHeaders: headers, body: Data(base64Encoded: Self.openOrder))
    let paid = try row(responseHeaders: headers, body: Data(base64Encoded: Self.paidOrder))
    expectNoDifference(compare(open, paid), [
      ResponseDifference(path: "Response.body.state", old: #""open""#, new: #""paid""#)
    ])

    let plain = try row(
      responseHeaders: [("Content-Type", "application/json")],
      body: Data(#"{"id":1042,"state":"open"}"#.utf8),
    )
    expectNoDifference(compare(open, plain), [
      ResponseDifference(path: "Response.headers.content-encoding", old: "gzip", new: nil)
    ])
  }

  @Test
  func `a number is shown as it was sent`() throws {
    let headers = [("Content-Type", "application/json")]
    let one = try row(responseHeaders: headers, body: Data(#"{"price":19.99,"rate":1.0,"id":7}"#.utf8))
    let other = try row(responseHeaders: headers, body: Data(#"{"price":20.10,"rate":1.0,"id":7}"#.utf8))
    expectNoDifference(compare(one, other), [
      ResponseDifference(path: "Response.body.price", old: "19.99", new: "20.10")
    ])
  }

  @Test
  func `a value the detail hides is hidden here too, and is still told apart`() throws {
    let one = try row(headers: [("X-Signature", "a1"), ("X-Api-Key", "k1"), ("Accept", "*/*")])
    let other = try row(headers: [("X-Signature", "b2"), ("Accept", "text/html")])
    expectNoDifference(compare(one, other), [
      ResponseDifference(path: "Request.headers.accept", old: "*/*", new: "text/html"),
      ResponseDifference(path: "Request.headers.x-api-key", old: "••••", new: nil, isMasked: true),
      ResponseDifference(path: "Request.headers.x-signature", old: "••••", new: "••••", isMasked: true),
    ])
  }

  @Test
  func `a field has a name, and not the path it is hidden by`() {
    let names = [
      "Request.method": "Method",
      "Request.scheme": "Scheme",
      "Request.host": "Host",
      "Request.port": "Port",
      "Request.path": "Path",
      "Params[0].page": "Query · page",
      "Params[12].filter[id]": "Query · filter[id]",
      "Params[1].": "Query",
      "Request.headers.accept": "Headers · accept",
      "Request.body.note": "Body · note",
      "Response.status": "Status",
      "Response.headers.etag": "Headers · etag",
      "Response.body": "Body",
      "Response.body.data.items[10].price": "Body · data.items[10].price",
      "Response.body[2].status": "Body · [2].status",
    ]
    let changes = names.keys.map { ResponseDifference(path: $0, old: "1", new: "2") }
    expectNoDifference(Dictionary(uniqueKeysWithValues: changes.map { ($0.path, $0.name) }), names)
  }

  @Test
  func `what was asked and answered comes first, then the body, then the headers`() throws {
    let one = try row(
      method: "GET",
      path: "/orders/1?page=1",
      headers: [("Accept", "*/*")],
      requestBody: Data(#"{"note":"a"}"#.utf8),
      responseHeaders: [("Age", "1"), ("Date", "Mon")],
      body: Data(#"{"items":[0,1,2,3,4,5,6,7,8,9,10]}"#.utf8),
    )
    let other = try row(
      method: "POST",
      path: "/orders/2?page=2",
      headers: [("Accept", "text/html")],
      requestBody: Data(#"{"note":"b"}"#.utf8),
      status: 404,
      responseHeaders: [("Age", "2"), ("Date", "Tue")],
      body: Data(#"{"items":[0,1,20,3,4,5,6,7,8,9,100]}"#.utf8),
    )
    let changes: [ResponseDifference] = compare(one, other)
    expectNoDifference(changes.map(\.name), [
      "Method",
      "Path",
      "Query · page",
      "Body · note",
      "Headers · accept",
      "Status",
      "Body · items[2]",
      "Body · items[10]",
      "Headers · age",
      "Headers · date",
    ])
    expectNoDifference(ResponseDifference.inOrder(Set(changes.map(\.path))), changes.map(\.path))
  }

  @Test
  func `a body that isn't JSON says that it changed`() throws {
    let headers = [("Content-Type", "text/plain")]
    let one = try row(responseHeaders: headers, body: Data("one".utf8))
    let other = try row(responseHeaders: headers, body: Data("three".utf8))
    let changes: [ResponseDifference] = compare(one, other)
    expectNoDifference(changes.map(\.name), ["Body changed"])
    expectNoDifference(changes.map(\.old), ["3 bytes"])
    expectNoDifference(changes.map(\.new), ["5 bytes"])
  }

  @Test
  func `a long value is cut to where the two differ`() throws {
    let start = String(repeating: "a", count: 600)
    let end = String(repeating: "b", count: 700)
    let one = try row(headers: [("X-Note", start + "1" + end)])
    let other = try row(headers: [("X-Note", start + "22" + end)])
    let changes: [ResponseDifference] = compare(one, other)
    expectNoDifference(changes.map(\.path), ["Request.headers.x-note"])
    let old = try #require(changes[0].old)
    let new = try #require(changes[0].new)
    let shownStart = "…" + String(repeating: "a", count: 40)
    let shownEnd = String(repeating: "b", count: 470) + "…"
    expectNoDifference(old, shownStart + "1" + shownEnd)
    expectNoDifference(new, shownStart + "22" + shownEnd)
    let oldPart = try #require(ResponseDifference.changedPart(of: old, against: new))
    let newPart = try #require(ResponseDifference.changedPart(of: new, against: old))
    expectNoDifference(String(old[oldPart]), "1")
    expectNoDifference(String(new[newPart]), "22")
  }

  @Test
  func `a long value that has nothing after the difference in common fills its row`() throws {
    let start = String(repeating: "a", count: 600)
    let one = try row(headers: [("X-Note", start)])
    let other = try row(headers: [("X-Note", start + String(repeating: "c", count: 600))])
    expectNoDifference(compare(one, other), [
      ResponseDifference(
        path: "Request.headers.x-note",
        old: "…" + String(repeating: "a", count: 40),
        new: "…" + String(repeating: "a", count: 40) + String(repeating: "c", count: 472) + "…",
      )
    ])
    let without = try row()
    expectNoDifference(compare(without, one), [
      ResponseDifference(path: "Request.headers.x-note", old: nil, new: String(repeating: "a", count: 512) + "…")
    ])
  }

  @Test
  func `short values and hidden ones have no part that stands out`() throws {
    #expect(ResponseDifference.changedPart(of: "open", against: "paid") == nil)
    let start = String(repeating: "a", count: 600)
    let one = try row(headers: [("Cookie", start + "1")])
    let other = try row(headers: [("Cookie", start + "2")])
    expectNoDifference(compare(one, other), [
      ResponseDifference(path: "Request.headers.cookie", old: "••••", new: "••••", isMasked: true)
    ])
    #expect(ResponseDifference.changedPart(of: "••••", against: "••••") == nil)
  }

  @Test
  func `two equal exchanges have no differences`() async throws {
    let page = try await compare(row(), row())
    try await page.wait(for: "No differences found")
  }

  @Test
  func `hidden values say that they differ`() async throws {
    let page = try await compare(
      row(headers: [("Authorization", "Bearer first")]),
      row(headers: [("Authorization", "Bearer second")], status: 404),
    )
    try await page.wait(for: "The hidden values differ")
    #expect(page.texts.contains("Status"))
    #expect(page.texts.contains("404"))
    #expect(!page.texts.contains { $0.contains("Bearer") })
  }

  @Test
  func `nothing offers to hide a field until the pointer is on it`() async throws {
    let change = ResponseDifference(path: "Response.body.requestId", old: "1", new: "3")
    let groups = ResponseDifference.Groups([change], ignoring: [])
    let page = try await BackgroundPage(
      VStack { DifferenceSections(groups: groups, ignore: { _ in }) },
      size: CGSize(width: 480, height: 200),
    )
    try await page.wait(for: "Body · requestId")
    #expect(!page.texts.contains("Ignore Field"))
  }

  @Test
  func `a column of two sends says which send it is and what came of it`() throws {
    let send = try row()
    expectNoDifference(ResponseComparison.caption(3, send), "#3 · 200")
    send.completionTime = send.startTime.addingTimeInterval(0.12)
    send.responseSize = 1229
    expectNoDifference(ResponseComparison.caption(3, send), "#3 · 200 · 120 ms · 1.2 KB")
    expectNoDifference(ResponseComparison.caption(nil, send), "200 · 120 ms · 1.2 KB")
  }

  private func compare(_ older: HttpTransaction, _ newer: HttpTransaction) async throws -> BackgroundPage {
    try await BackgroundPage(
      TrafficDifferences(baseline: older, latest: newer).environment(AppState()),
      size: CGSize(width: 700, height: 300),
    )
  }
}

extension BackgroundPage {
  fileprivate func wait(for text: String) async throws {
    for _ in 0 ..< 50 where !texts.contains(text) {
      try await settle()
    }
    try #require(texts.contains(text), "\(texts)")
  }
}
