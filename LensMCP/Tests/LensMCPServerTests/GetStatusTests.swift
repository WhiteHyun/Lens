import Foundation
import LensMCPProtocol
import LensMCPServer
import Testing

struct GetStatusTests {
  @Test
  func `status reports proxy, capture and the latest cursor`() async throws {
    let latest = UUID()
    var status = LensStatus.fixture
    status.isSystemProxyOn = true
    let toolbox = MCPToolbox(snapshots: FixedSnapshots(
      status: status,
      redaction: RedactionPolicy(isEnabled: true, extraHeaderNames: ["X-Tenant"]),
      transactions: [.fixture(seq: 1), .fixture(id: latest, seq: 2)],
    ))

    let output = try await toolbox.call("get_status", arguments: [:]).json()

    #expect(output["lens_version"] == "1.0 (100)")
    #expect(output["proxy"] == ["running": true, "endpoint": "127.0.0.1:9090", "system_proxy": true])
    #expect(output["capture"] == [
      "paused": false,
      "recording": false,
      "transactions": 2,
      "latest_transaction_id": .string(latest.uuidString),
      "inspected_hosts": [],
    ])
    #expect(output["redaction"] == ["enabled": true, "extra_headers": ["X-Tenant"]])
  }

  @Test
  func `status lists inspected hosts the way requests name them`() async throws {
    var status = LensStatus.fixture
    status.inspectedHosts = ["api.example.com", "한글.kr", "https://API.example.com/v1", "*.München.de"]
    let toolbox = MCPToolbox(snapshots: FixedSnapshots(status: status, transactions: []))

    let output = try await toolbox.call("get_status", arguments: [:]).json()

    #expect(output["capture"]?["inspected_hosts"] == ["api.example.com", "xn--bj0bj06e.kr", "*.xn--mnchen-3ya.de"])
  }

  @Test
  func `an empty capture has no latest cursor`() async throws {
    let output = try await MCPToolbox(snapshots: FixedSnapshots(transactions: [])).call("get_status", arguments: [:]).json()

    #expect(output["capture"]?["latest_transaction_id"] == .null)
  }
}
