import Foundation
import LensMCPProtocol
import LensMCPServer
import Testing

struct UncheckedTransactionsTests {
  private static let filter: JSONValue = "status>=500 OR body=~(y+)+$ method:GET"
  private static let runawayText: Data = .init((String(repeating: "y", count: 40) + "!").utf8)

  private let client: ClientIdentity = .init(name: "claude-code", version: "2.1.0")

  private func kept(_ seq: Int, id: UUID = UUID()) -> TransactionSnapshot {
    .fixture(id: id, seq: seq, status: 500, responseBody: Self.runawayText)
  }

  private func unchecked(_ seq: Int, id: UUID = UUID(), status: Int? = 200) -> TransactionSnapshot {
    .fixture(id: id, seq: seq, status: status, requestBody: Self.runawayText, responseBody: Self.runawayText)
  }

  private func seqs(_ output: JSONValue) -> [JSONValue?]? {
    output["transactions"]?.arrayValue?.map { $0["seq"] }
  }

  private func uncheckedIDs(_ output: JSONValue) -> [JSONValue]? {
    output["unchecked"]?["ids"]?.arrayValue
  }

  private func strings(_ ids: [UUID]) -> [JSONValue] {
    ids.map { .string($0.uuidString) }
  }

  @Test
  func `list_transactions reports the rows a pattern did not finish on`() async throws {
    let older = UUID()
    let newer = UUID()
    let toolbox = MCPToolbox(snapshots: FixedSnapshots(transactions: [
      kept(1),
      unchecked(2, id: older),
      .fixture(seq: 3, method: "POST", responseBody: Self.runawayText),
      unchecked(4, id: newer),
      kept(5),
    ]))

    let output = try await toolbox.call("list_transactions", arguments: ["filter": Self.filter]).json()

    #expect(seqs(output) == [5, 1])
    #expect(output["unchecked"]?["count"] == 2)
    #expect(uncheckedIDs(output) == strings([newer, older]))
    #expect(output["unchecked"]?["note"]?.stringValue?.contains("time limit") == true)
  }

  @Test
  func `a filter that answers every row reports nothing unchecked`() async throws {
    let toolbox = MCPToolbox(snapshots: FixedSnapshots(transactions: [kept(1), .fixture(seq: 2)]))

    for filter: JSONValue in ["status>=500", "resp-body~yyy", "resp-body=~^y+!$"] {
      let output = try await toolbox.call("list_transactions", arguments: ["filter": filter]).json()

      #expect(seqs(output) == [1], "\(filter)")
      #expect(output["unchecked"] == nil, "\(filter)")
    }
  }

  @Test
  func `each page reports the unchecked rows down to its last row`() async throws {
    let older = UUID()
    let newer = UUID()
    let lastOnFirstPage = UUID()
    let toolbox = MCPToolbox(snapshots: FixedSnapshots(transactions: [
      kept(1),
      unchecked(2, id: older),
      kept(3, id: lastOnFirstPage),
      unchecked(4, id: newer),
    ]))

    let first = try await toolbox.call("list_transactions", arguments: ["filter": Self.filter, "limit": 1]).json()

    #expect(seqs(first) == [3])
    #expect(uncheckedIDs(first) == strings([newer]))
    #expect(first["next_before"] == .string(lastOnFirstPage.uuidString))

    let second = try await toolbox.call(
      "list_transactions",
      arguments: ["filter": Self.filter, "limit": 1, "before": .string(lastOnFirstPage.uuidString)],
    ).json()

    #expect(seqs(second) == [1])
    #expect(uncheckedIDs(second) == strings([older]))
    #expect(second["next_before"] == .null)
  }

  @Test
  func `summarize_traffic counts the rows kept and lists the newest unchecked ones`() async throws {
    let rows = [kept(1)] + (2 ... 26).map { unchecked($0) }
    let toolbox = MCPToolbox(snapshots: FixedSnapshots(transactions: rows))

    let output = try await toolbox.call("summarize_traffic", arguments: ["filter": Self.filter]).json()

    #expect(output["totals"]?["count"] == 1)
    #expect(output["unchecked"]?["count"] == 25)
    #expect(uncheckedIDs(output) == strings(rows.dropFirst().reversed().prefix(20).map(\.id)))
  }

  @Test
  func `wait_for_transactions reports an unchecked request once it finishes, as it returns rows`() async throws {
    let cursor = UUID()
    let finished = UUID()
    let inFlight = UUID()
    let snapshots = ChangingSnapshots([
      .fixture(id: cursor, seq: 1),
      kept(2),
      unchecked(3, id: finished),
      unchecked(4, id: inFlight, status: nil),
    ])
    let toolbox = MCPToolbox(snapshots: snapshots, pollInterval: .milliseconds(10))

    let output = try await toolbox.call(
      "wait_for_transactions",
      arguments: ["after": .string(cursor.uuidString), "filter": Self.filter, "timeout_seconds": 5],
    ).json()

    #expect(seqs(output) == [2])
    #expect(uncheckedIDs(output) == strings([finished]))

    let withInFlight = try await toolbox.call(
      "wait_for_transactions",
      arguments: [
        "after": .string(cursor.uuidString),
        "filter": Self.filter,
        "include_in_flight": true,
        "timeout_seconds": 5,
      ],
    ).json()

    #expect(uncheckedIDs(withInFlight) == strings([inFlight, finished]))
  }

  @Test
  func `save_snapshot saves the rows kept and reports the unchecked ones`() async throws {
    let control = FakeControl()
    let keptID = UUID()
    let uncheckedID = UUID()
    let toolbox = MCPToolbox(
      snapshots: FixedSnapshots(transactions: [kept(1, id: keptID), unchecked(2, id: uncheckedID)]),
      control: control,
    )

    let output = try await toolbox.call("save_snapshot", arguments: ["filter": Self.filter], client: client).json()

    let saved = try #require(await control.savedSnapshots.first)
    #expect(saved.1 == [keptID])
    #expect(uncheckedIDs(output) == strings([uncheckedID]))
  }

  @Test
  func `save_snapshot with only unchecked rows says why nothing was saved`() async {
    let control = FakeControl()
    let toolbox = MCPToolbox(
      snapshots: FixedSnapshots(transactions: [unchecked(1), unchecked(2)]),
      control: control,
    )

    let result = await toolbox.call("save_snapshot", arguments: ["filter": Self.filter], client: client)

    #expect(result.isError)
    #expect(result.texts.first?.contains("time limit on 2 transactions") == true)
    #expect(await control.savedSnapshots.isEmpty)
  }
}
