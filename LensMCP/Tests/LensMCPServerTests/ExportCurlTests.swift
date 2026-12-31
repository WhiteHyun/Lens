import Foundation
import LensMCPProtocol
import LensMCPServer
import Testing

struct ExportCurlTests {
  private let id: UUID = .init()

  private func export(redaction: Bool) async throws -> JSONValue {
    let toolbox = MCPToolbox(snapshots: FixedSnapshots(
      redaction: RedactionPolicy(isEnabled: redaction, extraHeaderNames: []),
      transactions: [
        .fixture(
          id: id,
          seq: 1,
          method: "POST",
          url: "https://api.example.com/login?token=t1",
          requestHeaders: [("Authorization", "Bearer abc"), ("Content-Type", "application/json")],
          requestBody: Data(#"{"user":"kim"}"#.utf8),
        )
      ],
    ))
    return try await toolbox.call("export_curl", arguments: ["id": .string(id.uuidString)]).json()
  }

  @Test
  func `curl applies redaction and warns it will not replay`() async throws {
    let output = try await export(redaction: true)

    #expect(output["curl"] == """
      curl -X 'POST' 'https://api.example.com/login?token=[REDACTED]' \\
        -H 'Authorization: Bearer [REDACTED len=3]' \\
        -H 'Content-Type: application/json' \\
        --data '{"user":"kim"}'
      """)
    #expect(output["replayable"] == false)
  }

  @Test
  func `without redaction the command is verbatim`() async throws {
    let output = try await export(redaction: false)

    #expect(output["curl"]?.stringValue?.contains("Bearer abc") == true)
    #expect(output["replayable"] == true)
  }
}
