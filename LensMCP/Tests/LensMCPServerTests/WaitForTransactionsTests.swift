import Foundation
import LensMCPProtocol
import LensMCPServer
import Testing

struct WaitForTransactionsTests {
  private func toolbox(_ snapshots: ChangingSnapshots) -> MCPToolbox {
    MCPToolbox(snapshots: snapshots, pollInterval: .milliseconds(10))
  }

  private func seqs(_ output: JSONValue) -> [JSONValue]? {
    output["transactions"]?.arrayValue?.map { $0["seq"] ?? .null }
  }

  @Test
  func `returns at once when matching traffic already follows the cursor`() async throws {
    let first = UUID()
    let snapshots = ChangingSnapshots([.fixture(id: first, seq: 1), .fixture(seq: 2, status: 500)])

    let output = try await toolbox(snapshots).call(
      "wait_for_transactions",
      arguments: ["after": .string(first.uuidString), "filter": "status>=500", "timeout_seconds": 5],
    ).json()

    #expect(seqs(output) == [2])
    #expect(output["timed_out"] == false)
  }

  @Test
  func `without a cursor it waits for traffic captured after the call`() async throws {
    let snapshots = ChangingSnapshots([.fixture(seq: 1)])
    snapshots.later(.milliseconds(50)) { $0.append(.fixture(seq: 2)) }

    let output = try await toolbox(snapshots).call("wait_for_transactions", arguments: ["timeout_seconds": 5]).json()

    #expect(seqs(output) == [2])
    #expect(output["timed_out"] == false)
  }

  @Test
  func `in-flight requests count only once they finish`() async throws {
    let pending = UUID()
    let snapshots = ChangingSnapshots()
    snapshots.later(.milliseconds(20)) { $0.append(.fixture(id: pending, seq: 1, status: nil)) }
    snapshots.later(.milliseconds(80)) { $0.replace(.fixture(id: pending, seq: 1, status: 201)) }

    let output = try await toolbox(snapshots).call("wait_for_transactions", arguments: ["timeout_seconds": 5]).json()

    #expect(seqs(output) == [1])
    #expect(output["transactions"]?.arrayValue?.first?["status"] == 201)
  }

  @Test
  func `include_in_flight returns requests still waiting for a response`() async throws {
    let snapshots = ChangingSnapshots()
    snapshots.later(.milliseconds(20)) { $0.append(.fixture(seq: 1, status: nil)) }

    let output = try await toolbox(snapshots).call(
      "wait_for_transactions",
      arguments: ["include_in_flight": true, "timeout_seconds": 5],
    ).json()

    #expect(seqs(output) == [1])
  }

  @Test
  func `a timeout reports what is still in flight`() async throws {
    let snapshots = ChangingSnapshots([.fixture(seq: 1)])
    snapshots.later(.milliseconds(10)) { $0.append(.fixture(seq: 2, status: nil)) }

    let output = try await toolbox(snapshots).call("wait_for_transactions", arguments: ["timeout_seconds": 1]).json()

    #expect(seqs(output) == [])
    #expect(output["timed_out"] == true)
    #expect(output["in_flight"] == 1)
  }

  @Test
  func `min_count waits for that many matches`() async throws {
    let snapshots = ChangingSnapshots()
    snapshots.later(.milliseconds(20)) { $0.append(.fixture(seq: 1)) }
    snapshots.later(.milliseconds(60)) { $0.append(.fixture(seq: 2)) }

    let output = try await toolbox(snapshots).call(
      "wait_for_transactions",
      arguments: ["min_count": 2, "timeout_seconds": 5],
    ).json()

    #expect(seqs(output) == [2, 1])
    #expect(output["latest_transaction_id"] != .null)
  }

  @Test
  func `the capture is copied only when it changed`() async {
    let snapshots = ChangingSnapshots([.fixture(seq: 1)])

    _ = await toolbox(snapshots).call("wait_for_transactions", arguments: ["timeout_seconds": 1])

    #expect(await snapshots.snapshotCalls == 1)
  }

  @Test
  func `an unknown cursor is an error`() async {
    let snapshots = ChangingSnapshots([.fixture(seq: 1)])

    let result = await toolbox(snapshots).call(
      "wait_for_transactions",
      arguments: ["after": .string(UUID().uuidString), "timeout_seconds": 0],
    )

    #expect(result.isError)
    #expect(result.texts.first?.contains("Unknown cursor") == true)
  }
}
