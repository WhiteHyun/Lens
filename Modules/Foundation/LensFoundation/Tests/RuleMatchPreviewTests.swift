import Foundation
import ProxyEngine
import Testing
@testable import LensFoundation

@MainActor
struct RuleMatchPreviewTests {
  @Test
  func `a wildcard and a method count every match and keep the last five, newest first`() async throws {
    let captured = try (1 ... 8).map { number in
      try transaction(number, method: number == 1 ? "POST" : "GET", "https://api.example.com/orders/\(number)?include=items")
    }

    let counted = try #require(await preview(
      of: RuleMatchTest(pattern: "https://api.example.com/orders/*", method: "GET", mode: .glob),
      in: captured,
    ))

    #expect(counted.totalCount == 7)
    #expect(counted.recentMatches.map(\.sequenceNumber) == [8, 7, 6, 5, 4])
  }

  @Test
  func `a regex ignores case and reads the query`() async throws {
    let matcher = RuleMatchTest(pattern: #"api\.example\.com/orders/[0-9]+\?include=items"#, method: "GET", mode: .regex)
    let captured = try [transaction(1, method: "get", "https://API.EXAMPLE.COM/orders/42?include=items")]
    #expect(await preview(of: matcher, in: captured)?.totalCount == 1)
  }

  @Test
  func `no match is a count of zero, and a regex that can't be read has no count`() async throws {
    let captured = try [transaction(1, "https://api.example.com/users/1")]
    let none = try #require(await preview(of: RuleMatchTest(pattern: "*orders*", mode: .glob), in: captured))
    #expect(none.totalCount == 0)
    #expect(none.recentMatches.isEmpty)
    #expect(await preview(of: RuleMatchTest(pattern: "[", mode: .regex), in: captured) == nil)
    #expect(await preview(of: RuleMatchTest(mode: .regex), in: captured)?.totalCount == 1)
  }

  @Test
  func `a connection Lens passed through is no request, and plain HTTP is one`() async throws {
    let captured = try [
      transaction(1, method: "CONNECT", "https://api.example.com:443"),
      transaction(2, "http://api.example.com/orders", isHTTPS: false),
      transaction(3, "https://api.example.com/orders"),
    ]
    let counted = try #require(await preview(of: RuleMatchTest(pattern: "*example.com*", mode: .glob), in: captured))
    #expect(counted.totalCount == 2)
    #expect(counted.recentMatches.map(\.sequenceNumber) == [3, 2])
  }

  @Test
  func `traffic that comes and goes changes the count`() async throws {
    let store = TrafficStore()
    let id = UUID()
    let matcher = RuleMatchTest(pattern: "*orders*", mode: .glob)
    let initialVersion = store.listVersion

    try store.recordNewRequest(
      id: id,
      method: "GET",
      url: #require(URL(string: "https://api.example.com/orders/42")),
      host: "api.example.com",
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: .now,
    )
    for _ in 0 ..< 20 where store.transactions.isEmpty {
      await Task.yield()
    }
    #expect(store.listVersion > initialVersion)
    #expect(await preview(of: matcher, in: store.transactions)?.totalCount == 1)

    let addedVersion = store.listVersion
    store.deleteTransactions(ids: [id])
    #expect(store.listVersion > addedVersion)
    #expect(await preview(of: matcher, in: store.transactions)?.totalCount == 0)
  }

  private func preview(of matcher: RuleMatchTest, in captured: [HttpTransaction]) async -> RuleMatchPreview? {
    await RuleMatchPreview.evaluate(matcher, among: RuleMatchPreview.candidates(from: captured))
  }
}

struct RuleSourceRequestTests {
  @Test
  func `a request reads as its host, its decoded path and its query`() throws {
    let request = try RuleRequest(transaction(1, "https://api.example.com:8443/%EC%A3%BC%EB%AC%B8/?page=1&q=a%20b"))
    #expect(request.address == "api.example.com:8443/주문/?page=1&q=a%20b")
    #expect(request.matchingURL == "api.example.com:8443/%EC%A3%BC%EB%AC%B8/?page=1&q=a%20b")
    #expect(try RuleRequest(transaction(1, "https://api.example.com")).address == "api.example.com/")
  }

  @Test
  func `a rule made from a request matches it alone until its condition changes`() throws {
    let captured = try transaction(1, "https://api.example.com/orders?page=1")
    let source = RuleSourceRequest(captured)
    let pattern = TransactionRuleSource(captured).pattern

    #expect(source.isOnlyMatch(of: RuleMatchTest(pattern: pattern, method: "get", mode: .regex)))
    #expect(!source.isOnlyMatch(of: RuleMatchTest(pattern: pattern, method: nil, mode: .regex)))
    #expect(!source.isOnlyMatch(of: RuleMatchTest(pattern: pattern, method: "POST", mode: .regex)))
    #expect(!source.isOnlyMatch(of: RuleMatchTest(pattern: pattern, method: "GET", mode: .glob)))
    #expect(!source.isOnlyMatch(of: RuleMatchTest(pattern: #"^api\.example\.com/orders"#, method: "GET", mode: .regex)))
  }
}

private func transaction(
  _ number: Int,
  method: String = "GET",
  _ address: String,
  isHTTPS: Bool = true,
) throws -> HttpTransaction {
  let url = try #require(URL(string: address))
  return HttpTransaction(
    sequenceNumber: number,
    startTime: Date(timeIntervalSince1970: TimeInterval(number)),
    method: method,
    url: url,
    host: url.host() ?? "",
    requestHeaders: [],
    requestBody: nil,
    requestSize: 0,
    isHTTPS: isHTTPS,
  )
}
