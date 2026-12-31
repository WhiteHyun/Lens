import Foundation
import LensMCPProtocol
import LensMCPServer
import Testing

struct CursorTests {
  private let ids = (1 ... 5).map { _ in UUID() }

  private var toolbox: MCPToolbox {
    MCPToolbox(snapshots: FixedSnapshots(transactions: ids.enumerated().map { index, id in
      .fixture(id: id, seq: index + 1, start: TimeInterval(index))
    }))
  }

  private func cursor(_ seq: Int) -> JSONValue {
    .string(ids[seq - 1].uuidString)
  }

  @Test
  func `limit pages backwards through next_before`() async throws {
    let first = try await toolbox.call("list_transactions", arguments: ["limit": 2]).json()
    #expect(first["transactions"]?.arrayValue?.map { $0["seq"] } == [5, 4])
    #expect(first["next_before"] == cursor(4))

    let second = try await toolbox.call("list_transactions", arguments: ["limit": 2, "before": cursor(4)]).json()
    #expect(second["transactions"]?.arrayValue?.map { $0["seq"] } == [3, 2])

    let last = try await toolbox.call("list_transactions", arguments: ["limit": 2, "before": cursor(2)]).json()
    #expect(last["transactions"]?.arrayValue?.map { $0["seq"] } == [1])
    #expect(last["next_before"] == .null)
  }

  @Test
  func `after returns only what was captured since the cursor`() async throws {
    let output = try await toolbox.call("list_transactions", arguments: ["after": cursor(3)]).json()

    #expect(output["transactions"]?.arrayValue?.map { $0["seq"] } == [5, 4])
    #expect(output["latest_transaction_id"] == cursor(5))
  }

  @Test
  func `unknown cursor is an error that points at get_status`() async {
    let result = await toolbox.call("list_transactions", arguments: ["after": .string(UUID().uuidString)])

    #expect(result.isError)
    #expect(result.texts[0].contains("get_status"))
  }

  @Test
  func `limit outside 1 to 200 is rejected`() async {
    let zero = await toolbox.call("list_transactions", arguments: ["limit": 0])
    let huge = await toolbox.call("list_transactions", arguments: ["limit": 201])

    #expect(zero.isError)
    #expect(huge.isError)
  }
}
