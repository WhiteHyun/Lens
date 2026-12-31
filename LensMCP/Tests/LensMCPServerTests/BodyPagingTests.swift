import Foundation
import LensMCPProtocol
import LensMCPServer
import Testing

struct BodyPagingTests {
  private let id: UUID = .init()

  private var toolbox: MCPToolbox {
    MCPToolbox(snapshots: FixedSnapshots(transactions: [
      .fixture(
        id: id,
        seq: 1,
        requestBody: Data("ping".utf8),
        responseHeaders: [("Content-Type", "text/plain; charset=utf-8")],
        responseBody: Data("가나다라마".utf8),
      )
    ]))
  }

  private func call(_ arguments: [String: JSONValue]) async -> ToolResult {
    var arguments = arguments
    arguments["id"] = .string(id.uuidString)
    return await toolbox.call("get_transaction", arguments: .object(arguments))
  }

  private func responseBlock(_ result: ToolResult) -> String? {
    result.texts.first { $0.contains("RESPONSE BODY") }
  }

  @Test
  func `a cut body never splits a character and says where to continue`() async throws {
    let result = await call(["body": "response", "max_body_bytes": 4])

    #expect(responseBlock(result)?.contains("가\n--- END") == true)
    #expect(responseBlock(result)?.contains("bytes 0-2 of 15, truncated; continue with body_offset=3") == true)
    let meta = try result.json()["response"]?["body"]
    #expect(meta?["truncated"] == true)
    #expect(meta?["next_offset"] == 3)
  }

  @Test
  func `body_offset continues from the previous page`() async {
    let result = await call(["body": "response", "body_offset": 3, "max_body_bytes": 6])

    #expect(responseBlock(result)?.contains("(transaction \(id.uuidString), bytes 3-8 of 15, truncated") == true)
    #expect(responseBlock(result)?.contains("\n나다\n") == true)
  }

  @Test
  func `body selector leaves the other body as metadata only`() async throws {
    let result = await call(["body": "request"])

    #expect(result.texts.contains { $0.contains("REQUEST BODY") && $0.contains("\nping\n") })
    #expect(responseBlock(result) == nil)
    #expect(try result.json()["response"]?["body"]?["bytes"] == 15)
    #expect(try result.json()["response"]?["body"]?["returned"] == .null)
  }

  @Test
  func `max_body_bytes above 512 KiB is rejected`() async {
    #expect(await call(["max_body_bytes": 524_289]).isError)
  }
}
