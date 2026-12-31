import Foundation
import LensMCPProtocol
import LensMCPServer
import ProxyEngine
import Testing

struct WebSocketMessagesTests {
  private let id: UUID = .init()

  private var toolbox: MCPToolbox {
    var transaction = TransactionSnapshot.fixture(id: id, seq: 1, status: 101)
    transaction.isWebSocket = true
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    transaction.webSocketMessages = [
      WebSocketMessage(timestamp: start, direction: .sent, opcode: .text, payload: Data("hello".utf8)),
      WebSocketMessage(timestamp: start, direction: .received, opcode: .binary, payload: Data([0, 1, 2])),
      WebSocketMessage(timestamp: start, direction: .received, opcode: .text, payload: Data("xxxxxxxxxx".utf8)),
    ]
    return MCPToolbox(snapshots: FixedSnapshots(transactions: [transaction, .fixture(seq: 2)]))
  }

  @Test
  func `messages list text inline and binary as size only`() async throws {
    let output = try await toolbox.call(
      "get_websocket_messages",
      arguments: ["id": .string(id.uuidString), "max_payload_bytes": 4],
    ).json()

    let messages = try #require(output["messages"]?.arrayValue)
    #expect(messages.count == 3)
    #expect(messages[0]["direction"] == "sent")
    #expect(messages[0]["text"] == "hell")
    #expect(messages[0]["truncated"] == true)
    #expect(messages[1]["opcode"] == "binary")
    #expect(messages[1]["bytes"] == 3)
    #expect(messages[1]["text"] == nil)
    #expect(output["total"] == 3)
  }

  @Test
  func `after_index and limit page forward`() async throws {
    let output = try await toolbox.call(
      "get_websocket_messages",
      arguments: ["id": .string(id.uuidString), "after_index": 0, "limit": 1],
    ).json()

    #expect(output["messages"]?.arrayValue?.map { $0["index"] } == [1])
    #expect(output["next_after_index"] == 1)
  }

  @Test
  func `a plain HTTP transaction is an error`() async throws {
    let plainID = try #require(await toolbox.call("list_transactions", arguments: [:]).json()["transactions"]?[0]?["id"])

    #expect(await toolbox.call("get_websocket_messages", arguments: ["id": plainID]).isError)
  }
}
