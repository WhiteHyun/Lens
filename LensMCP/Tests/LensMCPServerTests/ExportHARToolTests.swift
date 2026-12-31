import Foundation
import LensMCPProtocol
import LensMCPServer
import ProxyEngine
import Testing

struct ExportHARToolTests {
  private let item: TransactionSnapshot = .init(
    id: UUID(),
    sequenceNumber: 1,
    startTime: Date(),
    method: "GET",
    url: URL(string: "https://api.example.com/items")!,
    host: "api.example.com",
    requestHeaders: [],
    requestBody: nil,
    requestSize: 0,
    statusCode: 200,
    responseHeaders: [("Content-Type", "text/plain")],
    responseBody: Data(String(repeating: "x", count: 50).utf8),
    completionTime: Date(),
    isHTTPS: true,
    connectionState: .completed,
  )

  @Test
  func `the live capture comes back as a summary and a HAR with capped bodies`() async throws {
    let toolbox = MCPToolbox(snapshots: FixedSnapshots(transactions: [item]), control: FakeControl())

    let result = await toolbox.call("export_session_har", arguments: ["max_body_bytes": 10])

    #expect(!result.isError, "\(result.texts)")
    #expect(try JSONValue.decode(result.texts[0])["entries"] == 1)
    let har = try JSONValue.decode(result.texts[1])
    #expect(har["log"]?["entries"]?[0]?["response"]?["content"]?["text"] == "xxxxxxxxxx")
  }

  @Test
  func `a session id exports that session`() async throws {
    let control = FakeControl()
    let session = UUID()
    await control.addSession(
      SessionSummary(
        id: session,
        name: "Login bug",
        kind: .snapshot,
        startedAt: Date(),
        completedAt: Date(),
        transactionCount: 1,
      ),
      transactions: [item],
    )
    let toolbox = MCPToolbox(snapshots: FixedSnapshots(transactions: []), control: control)

    let result = await toolbox.call("export_session_har", arguments: ["session_id": .string(session.uuidString)])

    #expect(!result.isError, "\(result.texts)")
    #expect(try JSONValue.decode(result.texts[1])["log"]?["entries"]?.arrayValue?.count == 1)
  }
}
