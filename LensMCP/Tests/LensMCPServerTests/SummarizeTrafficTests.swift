import Foundation
import LensMCPProtocol
import LensMCPServer
import Testing

struct SummarizeTrafficTests {
  private let slow: UUID = .init()
  private let latest: UUID = .init()

  private var toolbox: MCPToolbox {
    MCPToolbox(snapshots: FixedSnapshots(transactions: [
      .fixture(seq: 1, url: "https://api.example.com/v1/items?page=1", durationMs: 100),
      .fixture(id: slow, seq: 2, url: "https://api.example.com/v1/items?page=2", durationMs: 300),
      .fixture(seq: 3, url: "https://api.example.com/v1/orders", status: 500, durationMs: 200),
      .fixture(seq: 4, url: "https://cdn.example.com/a.png", status: 404, durationMs: 50),
      .fixture(id: latest, seq: 5, url: "https://api.example.com/v1/items", status: nil),
    ]))
  }

  private func groups(_ output: JSONValue) -> [JSONValue] {
    output["groups"]?.arrayValue ?? []
  }

  @Test
  func `groups by host with counts errors and latency`() async throws {
    let output = try await toolbox.call("summarize_traffic", arguments: [:]).json()

    let api = try #require(groups(output).first)
    #expect(api["key"] == "api.example.com")
    #expect(api["count"] == 4)
    #expect(api["errors"] == 1)
    #expect(api["in_flight"] == 1)
    #expect(api["p50_ms"] == 200)
    #expect(api["p95_ms"] == 300)
    #expect(api["slowest_id"] == .string(slow.uuidString))
    #expect(api["latest_id"] == .string(latest.uuidString))
    #expect(groups(output).map { $0["key"] } == ["api.example.com", "cdn.example.com"])

    let totals = output["totals"]
    #expect(totals?["count"] == 5)
    #expect(totals?["errors"] == 2)
  }

  @Test
  func `path groups drop the query and keep the host`() async throws {
    let output = try await toolbox.call("summarize_traffic", arguments: ["group_by": "path"]).json()

    #expect(groups(output).first?["key"] == "api.example.com/v1/items")
    #expect(groups(output).first?["count"] == 3)
  }

  @Test
  func `status groups name requests without a response`() async throws {
    let output = try await toolbox.call("summarize_traffic", arguments: ["group_by": "status"]).json()

    #expect(Set(groups(output).compactMap { $0["key"]?.stringValue }) == ["200", "404", "500", "no_response"])
  }

  @Test
  func `filter narrows what is summarized`() async throws {
    let output = try await toolbox.call("summarize_traffic", arguments: ["filter": "status>=400"]).json()

    #expect(output["totals"]?["count"] == 2)
    #expect(output["totals"]?["errors"] == 2)
  }

  @Test
  func `limit folds the remaining groups into other_groups`() async throws {
    let output = try await toolbox.call("summarize_traffic", arguments: ["group_by": "path", "limit": 1]).json()

    #expect(groups(output).count == 1)
    #expect(output["other_groups"] == 2)
  }

  @Test
  func `an unknown group_by is an error`() async {
    let result = await toolbox.call("summarize_traffic", arguments: ["group_by": "planet"])

    #expect(result.isError)
  }

  @Test
  func `duplicate calls are counted, filtered and named by the call they repeat`() async throws {
    let first = UUID()
    let repeated = UUID()
    var duplicate = TransactionSnapshot.fixture(id: repeated, seq: 2, url: "https://api.example.com/v1/menu")
    duplicate.duplicateOf = first
    let toolbox = MCPToolbox(snapshots: FixedSnapshots(transactions: [
      .fixture(id: first, seq: 1, url: "https://api.example.com/v1/menu"),
      duplicate,
      .fixture(seq: 3, url: "https://api.example.com/v1/me"),
    ]))

    let summary = try await toolbox.call("summarize_traffic", arguments: [:]).json()
    #expect(summary["totals"]?["duplicates"] == 1)
    #expect(groups(summary).first?["duplicates"] == 1)

    let filtered = try await toolbox.call("summarize_traffic", arguments: ["filter": "is-duplicate"]).json()
    #expect(filtered["totals"]?["count"] == 1)
    #expect(filtered["totals"]?["latest_id"] == .string(repeated.uuidString))

    let detail = try await toolbox.call("get_transaction", arguments: ["id": .string(repeated.uuidString)]).json()
    #expect(detail["duplicate_of"] == .string(first.uuidString))
    let original = try await toolbox.call("get_transaction", arguments: ["id": .string(first.uuidString)]).json()
    #expect(original["duplicate_of"] == .null)
  }

  @Test
  func `an N+1 is counted, listed by its kind of call and found from each of its calls`() async throws {
    let ids = (0 ..< 5).map { _ in UUID() }
    var calls: [TransactionSnapshot] = ids.enumerated().map { index, id in
      var call = TransactionSnapshot.fixture(id: id, seq: index + 1, url: "https://api.example.com/v1/users/\(index + 1)")
      call.nPlusOneGroup = ids[0]
      return call
    }
    calls.append(.fixture(seq: 6, url: "https://api.example.com/v1/users"))
    let toolbox = MCPToolbox(snapshots: FixedSnapshots(transactions: calls))

    let summary = try await toolbox.call("summarize_traffic", arguments: [:]).json()
    #expect(summary["totals"]?["n_plus_one"] == 5)
    let run = summary["n_plus_one_runs"]?[0]
    #expect(run?["call"] == "GET api.example.com/v1/users/{id}")
    #expect(run?["count"] == 5)
    #expect(run?["first_id"] == .string(ids[0].uuidString))

    let filtered = try await toolbox.call("summarize_traffic", arguments: ["filter": "is-n-plus-one"]).json()
    #expect(filtered["totals"]?["count"] == 5)

    let detail = try await toolbox.call("get_transaction", arguments: ["id": .string(ids[3].uuidString)]).json()
    #expect(detail["n_plus_one"]?["count"] == 5)
    #expect(detail["n_plus_one"]?["first_id"] == .string(ids[0].uuidString))
    let list = try await toolbox.call("list_transactions", arguments: ["filter": "is-n-plus-one"]).json()
    #expect(list["transactions"]?[0]?["n_plus_one_of"] == .string(ids[0].uuidString))
  }
}
