import AppKit
import CustomDump
import Foundation
import LensFoundation
import Testing
import ToastUI
@testable import ProxyEngine
@testable import TransactionDetailUI

@MainActor
struct CopySeveralTests {
  @Test
  func `the commands of several requests have an empty line between them`() throws {
    let requests = try [
      request("POST", "/login", body: "{\n  \"user\": \"kim\"\n}"),
      request("GET", "/me"),
    ]

    let text = try copied { TransactionCopyService.copyCURLs(requests) }

    expectNoDifference(text, requests.map(TransactionCopyService.curlCommand).joined(separator: "\n\n"))
    #expect(toastSays("Copied 2 cURL commands"))
  }

  @Test
  func `several calls are named one per line, in the order they are listed`() throws {
    let requests = try [
      request("GET", "/users/42"),
      request("DELETE", "/users/7"),
      request("GET", "/users"),
    ]

    let sent = try copied { TransactionCopyService.copyMethodsAndPaths(requests) }
    let endpoints = try copied { TransactionCopyService.copyMethodsAndPaths(requests, idPlaceholder: ":id") }

    expectNoDifference(sent, "GET /users/42\nDELETE /users/7\nGET /users")
    expectNoDifference(endpoints, "GET /users/:id\nDELETE /users/:id\nGET /users")
    #expect(toastSays("Copied 3 methods and paths"))
  }

  @Test
  func `a table has a row for each request under one header`() throws {
    let requests = try [request("GET", "/a"), request("POST", "/b")]

    let table = try copied { TransactionCopyService.copyAsMarkdownTable(requests) }
    #expect(toastSays("Copied 2 requests as Markdown table"))
    let csv = try copied { TransactionCopyService.copyAsCSV(requests) }
    #expect(toastSays("Copied 2 requests as CSV"))

    expectNoDifference(
      table,
      """
      | Method | URL | Status | Size | Duration |
      |--------|-----|--------|------|----------|
      | GET | https://api.example.com/a | -- | -- | -- |
      | POST | https://api.example.com/b | -- | -- | -- |
      """,
    )
    expectNoDifference(
      csv,
      """
      Method,URL,Status,Size (bytes),Duration (ms)
      "GET","https://api.example.com/a",,,
      "POST","https://api.example.com/b",,,
      """,
    )
  }

  @Test
  func `one request is copied as it is on its own`() throws {
    let one = try request("GET", "/users/42")

    #expect(try copied { TransactionCopyService.copyCURLs([one]) } == TransactionCopyService.curlCommand(for: one))
    #expect(try copied { TransactionCopyService.copyMethodsAndPaths([one]) } == "GET /users/42")
    #expect(try copied { TransactionCopyService.copyMethodsAndPaths([one], idPlaceholder: ":id") } == "GET /users/:id")
  }

  @Test
  func `a request that wasn't captured is copied as Send writes it`() throws {
    let request = RepeatableRequest(
      id: UUID(),
      source: .new,
      name: "Create",
      method: "POST",
      urlString: "https://api.example.com/orders?q=a b",
      headers: [
        OrderedRequestHeader(name: "Host", value: "other.example.com"),
        OrderedRequestHeader(name: "content-length", value: "3"),
        OrderedRequestHeader(name: "Accept-Encoding", value: "gzip, br"),
        OrderedRequestHeader(name: "Accept", value: "application/json"),
      ],
      body: Data(#"{"name":"O'Brien"}"#.utf8),
    )

    let text = try copied { TransactionCopyService.copyCURL(request) }

    expectNoDifference(
      text,
      #"""
      curl -X 'POST' 'https://api.example.com/orders?q=a%20b' \
        -H 'Accept: application/json' \
        --compressed \
        --data '{"name":"O'\''Brien"}'
      """#,
    )
    #expect(toastSays("Copied cURL command"))

    _ = try copied { TransactionCopyService.copyCURL(request, notSet: ["user", "password"]) }
    #expect(toastSays("Copied cURL command · Not set: user and password"))
  }

  @Test
  func `a variable without a value stays readable in the address, and a binary body is only named`() {
    let request = RepeatableRequest(
      id: UUID(),
      source: .new,
      name: "Upload",
      method: "PUT",
      urlString: "{{baseUrl}}/files/{{id}}",
      body: Data([0xFF, 0xD8]),
    )

    expectNoDifference(
      TransactionCopyService.curlCommand(for: request),
      #"""
      curl -X 'PUT' '{{baseUrl}}/files/{{id}}' \
        --data-binary @- # (binary body, 2 bytes)
      """#,
    )
  }

  @Test
  func `nothing selected leaves what was copied before`() throws {
    let text = try copied {
      TransactionCopyService.pasteboard.setString("before", forType: .string)
      TransactionCopyService.copyCURLs([])
      TransactionCopyService.copyMethodsAndPaths([])
      TransactionCopyService.copyAsMarkdownTable([])
      TransactionCopyService.copyAsCSV([])
    }
    #expect(text == "before")
  }

  @Test
  func `the bodies of several requests load together, and those without theirs are left out`() async throws {
    let requests = try (1 ... 4).map { try request("POST", "/\($0)", loaded: false) }
    let core = Bodies(gone: [requests[1].id])
    let loader = TrafficBodyLoader(core.fetch)

    let loading = Task { await loader.load(requests) }
    await core.waitForAsked(4)
    core.answer([requests[3], requests[1], requests[0], requests[2]])

    let loaded = await loading.value
    expectNoDifference(loaded.map(\.url.path), ["/1", "/3", "/4"])
  }

  @Test
  func `requests that have their bodies are copied at once`() throws {
    let requests = try [request("GET", "/a"), request("GET", "/b")]
    var copied = [HttpTransaction]()

    TrafficBodyLoader { _ in Issue.record("Nothing to load") }.then(requests) { copied = $0 }

    expectNoDifference(copied.map(\.id), requests.map(\.id))
  }

  @Test
  func `when no body is left it says so and copies nothing`() async throws {
    let requests = try [request("POST", "/a", loaded: false), request("POST", "/b", loaded: false)]
    let message = "The captured body is no longer available."
    ToastCenter.shared.queue.toasts.filter { $0.message == message }.forEach { ToastCenter.shared.dismiss($0.id) }

    TrafficBodyLoader { _ in }.then(requests) { _ in Issue.record("There is nothing to copy") }

    for _ in 0 ..< 200 where !toastSays(message) {
      await Task.yield()
    }
    #expect(toastSays(message))
  }

  private func copied(_ copy: () -> Void) throws -> String {
    let pasteboard = NSPasteboard.withUniqueName()
    let general = TransactionCopyService.pasteboard
    TransactionCopyService.pasteboard = pasteboard
    defer {
      TransactionCopyService.pasteboard = general
      pasteboard.releaseGlobally()
    }
    copy()
    return try #require(pasteboard.string(forType: .string))
  }

  private func toastSays(_ message: String) -> Bool {
    ToastCenter.shared.queue.toasts.contains { $0.message == message }
  }

  private func request(
    _ method: String,
    _ path: String,
    body: String? = nil,
    loaded: Bool = true,
  ) throws -> HttpTransaction {
    let transaction = try HttpTransaction(
      sequenceNumber: 1,
      method: method,
      url: #require(URL(string: "https://api.example.com" + path)),
      host: "api.example.com",
      requestHeaders: [],
      requestBody: body.map { Data($0.utf8) },
      requestSize: body?.utf8.count ?? 0,
      isHTTPS: true,
    )
    transaction.bodiesLoaded = loaded
    return transaction
  }
}

@MainActor
private final class Bodies {
  private let gone: Set<UUID>
  private var waiting: [UUID: CheckedContinuation<Void, Never>] = [:]

  init(gone: Set<UUID>) {
    self.gone = gone
  }

  func fetch(_ transaction: HttpTransaction) async {
    await withCheckedContinuation { waiting[transaction.id] = $0 }
    transaction.bodiesLoaded = !gone.contains(transaction.id)
  }

  func waitForAsked(_ count: Int) async {
    while waiting.count < count {
      await Task.yield()
    }
  }

  func answer(_ transactions: [HttpTransaction]) {
    for transaction in transactions {
      waiting.removeValue(forKey: transaction.id)?.resume()
    }
  }
}
