import Foundation
import ProxyEngine
import Testing
@testable import TransactionDetailUI

@MainActor
struct MethodAndPathTests {
  @Test
  func `the host and the query are left out`() throws {
    let transaction = try transaction("POST", "https://api.example.com/auth/123/fff?debug=1#top")

    #expect(TransactionCopyService.methodAndPath(for: transaction) == "POST /auth/123/fff")
  }

  @Test
  func `a URL with no path reads as the root`() throws {
    let transaction = try transaction("GET", "https://example.com")

    #expect(TransactionCopyService.methodAndPath(for: transaction) == "GET /")
    #expect(TransactionCopyService.methodAndPath(for: transaction, idPlaceholder: ":id") == "GET /")
  }

  @Test
  func `the path stays percent-encoded and keeps its trailing slash`() throws {
    let transaction = try transaction("get", "https://example.com/search/hello%20world/a%2Fb/")

    #expect(TransactionCopyService.methodAndPath(for: transaction) == "GET /search/hello%20world/a%2Fb/")
  }

  @Test
  func `a tunnel reads as its host and port`() throws {
    let transaction = try transaction("CONNECT", "https://example.com:443", host: "example.com:443")

    #expect(TransactionCopyService.methodAndPath(for: transaction) == "CONNECT example.com:443")
    #expect(TransactionCopyService.methodAndPath(for: transaction, idPlaceholder: ":id") == "CONNECT example.com:443")
  }

  @Test(arguments: [
    ("/auth/123/fff", "/auth/:id/fff"),
    ("/users/42", "/users/:id"),
    ("/orders/7B0A1F6E-3C1D-4E55-9F5B-0A7C2D1E4F90/items/9", "/orders/:id/items/:id"),
    ("/files/9f86d081884c7d659a2feaa0c55ad015", "/files/:id"),
    ("/v2/users/me", "/v2/users/me"),
    ("/users/whitehyun/repos", "/users/whitehyun/repos"),
    ("/users/42/", "/users/:id/"),
    ("/users/42.json", "/users/:id.json"),
    ("/photos/9f86d081884c7d659a2feaa0c55ad015.jpg", "/photos/:id.jpg"),
    ("/docs/1.2/intro", "/docs/1.2/intro"),
    ("/api/v1.0/users", "/api/v1.0/users"),
    ("/files/report.final.pdf", "/files/report.final.pdf"),
  ])
  func `each id in the path is written as the placeholder`(path: String, pattern: String) throws {
    let transaction = try transaction("GET", "https://example.com\(path)?page=2")

    #expect(TransactionCopyService.methodAndPath(for: transaction, idPlaceholder: ":id") == "GET \(pattern)")
  }

  private func transaction(_ method: String, _ url: String, host: String = "example.com") throws -> HttpTransaction {
    try HttpTransaction(
      sequenceNumber: 1,
      method: method,
      url: #require(URL(string: url)),
      host: host,
      requestHeaders: [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
    )
  }
}
