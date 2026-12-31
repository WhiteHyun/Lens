import Foundation
import LensMCPProtocol
import LensMCPServer
import Testing

struct RedactionTests {
  private let secretURL = "https://api.example.com/cb?code=abc123&state=xyz&access_token=t0k&client_secret=s3"

  @Test
  func `sensitive query values are redacted in list rows`() async throws {
    let toolbox = MCPToolbox(snapshots: FixedSnapshots(transactions: [.fixture(seq: 1, url: secretURL)]))

    let result = await toolbox.call("list_transactions", arguments: [:])

    let row = try #require(result.json()["transactions"]?[0])
    #expect(row["url"] == "https://api.example.com/cb?code=[REDACTED]&state=xyz&access_token=[REDACTED]&client_secret=[REDACTED]")
  }

  @Test
  func `turning redaction off returns the raw url`() async throws {
    let toolbox = MCPToolbox(snapshots: FixedSnapshots(
      redaction: RedactionPolicy(isEnabled: false, extraHeaderNames: []),
      transactions: [.fixture(seq: 1, url: secretURL)],
    ))

    let result = await toolbox.call("list_transactions", arguments: [:])

    #expect(try result.json()["transactions"]?[0]?["url"] == .string(secretURL))
  }
}
