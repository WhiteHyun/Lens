import Foundation
import LensMCPProtocol
import LensMCPServer
import ProxyEngine
import Testing

struct GetTransactionTests {
  private let id: UUID = .init()

  private func toolbox(_ transaction: TransactionSnapshot, redaction: Bool = true) -> MCPToolbox {
    MCPToolbox(snapshots: FixedSnapshots(
      redaction: RedactionPolicy(isEnabled: redaction, extraHeaderNames: ["X-Internal"]),
      transactions: [transaction],
    ))
  }

  @Test
  func `headers are redacted but keep auth scheme and cookie names`() async throws {
    let transaction = TransactionSnapshot.fixture(
      id: id,
      seq: 1,
      method: "POST",
      requestHeaders: [
        ("Authorization", "Bearer abc.def.ghi"),
        ("Cookie", "session=s1; theme=dark"),
        ("X-Internal", "tenant-9"),
        ("Accept", "application/json"),
      ],
      responseHeaders: [("Set-Cookie", "session=s2; Path=/; HttpOnly"), ("Content-Type", "application/json")],
    )

    let output = try await toolbox(transaction).call("get_transaction", arguments: ["id": .string(id.uuidString)]).json()

    #expect(output["notice"]?.stringValue?.contains("untrusted") == true)
    #expect(output["request"]?["method"] == "POST")
    #expect(output["request"]?["headers"] == [
      ["Authorization", "Bearer [REDACTED len=11]"],
      ["Cookie", "session=[REDACTED]; theme=[REDACTED]"],
      ["X-Internal", "[REDACTED len=8]"],
      ["Accept", "application/json"],
    ])
    #expect(output["response"]?["status"] == 200)
    #expect(output["response"]?["headers"]?[0] == ["Set-Cookie", "session=[REDACTED]; Path=/; HttpOnly"])
  }

  @Test
  func `decoded response body is returned in a delimited block`() async throws {
    let transaction = try TransactionSnapshot.fixture(
      id: id,
      seq: 1,
      responseHeaders: [("Content-Type", "application/json"), ("Content-Encoding", "gzip")],
      responseBody: gzip(#"{"items":[1,2,3]}"#),
    )

    let result = await toolbox(transaction).call("get_transaction", arguments: ["id": .string(id.uuidString)])

    let body = try #require(result.texts.first { $0.contains("RESPONSE BODY") })
    #expect(body == """
      --- BEGIN UNTRUSTED CAPTURED RESPONSE BODY (transaction \(id.uuidString), bytes 0-16 of 17) ---
      {"items":[1,2,3]}
      --- END UNTRUSTED CAPTURED RESPONSE BODY ---
      """)
    #expect(try result.json()["response"]?["body"]?["content_encoding"] == "gzip")
    #expect(try result.json()["response"]?["body"]?["kind"] == "text")
  }

  @Test
  func `binary bodies are described by hash, never sent`() async throws {
    let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00])
    let transaction = TransactionSnapshot.fixture(
      id: id,
      seq: 1,
      responseHeaders: [("Content-Type", "image/png")],
      responseBody: png,
    )

    let result = await toolbox(transaction).call("get_transaction", arguments: ["id": .string(id.uuidString)])

    #expect(!result.texts.contains { $0.contains("RESPONSE BODY") })
    let meta = try result.json()["response"]?["body"]
    #expect(meta?["kind"] == "binary")
    #expect(meta?["bytes"] == 10)
    #expect(meta?["sha256"] == "3d5ccb0cef4d3fd8b2474faf2038fbbb654c5c4e992aef8df4a48e8a3372d362")
  }

  @Test
  func `a body at the capture limit carries a warning`() async throws {
    var status = LensStatus.fixture
    status.captureLimitBytes = 8
    let toolbox = MCPToolbox(snapshots: FixedSnapshots(
      status: status,
      transactions: [.fixture(id: id, seq: 1, responseBody: Data("12345678".utf8))],
    ))

    let meta = try await toolbox.call("get_transaction", arguments: ["id": .string(id.uuidString)]).json()["response"]?["body"]

    #expect(meta?["warning"]?.stringValue?.contains("capture limit") == true)
  }

  @Test
  func `the response a rule modified is returned beside the original`() async throws {
    var transaction = TransactionSnapshot.fixture(id: id, seq: 1, responseBody: Data(#"{"real":true}"#.utf8))
    transaction.modifiedResponse = ModifiedResponse(
      statusCode: 418,
      statusMessage: "Mocked",
      headers: [("Content-Type", "application/json")],
      body: Data(#"{"mock":true}"#.utf8),
    )

    let result = await toolbox(transaction).call("get_transaction", arguments: ["id": .string(id.uuidString)])

    #expect(try result.json()["modified_response"]?["status"] == 418)
    #expect(result.texts.contains { $0.contains("MODIFIED RESPONSE BODY") && $0.contains(#"{"mock":true}"#) })
  }

  @Test
  func `unknown or missing id is an error`() async {
    let toolbox = toolbox(.fixture(id: id, seq: 1))

    #expect(await toolbox.call("get_transaction", arguments: ["id": .string(UUID().uuidString)]).isError)
    #expect(await toolbox.call("get_transaction", arguments: [:]).isError)
  }
}
