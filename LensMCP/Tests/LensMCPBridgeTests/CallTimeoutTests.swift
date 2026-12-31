import LensMCPProtocol
import Testing
@testable import LensMCPBridge

struct CallTimeoutTests {
  private func timeout(_ tool: String, _ arguments: JSONValue = [:]) -> Duration {
    LensAppConnection.timeout(for: tool, arguments: arguments, default: .seconds(30))
  }

  @Test(arguments: ["replay_transaction", "send_request", "set_system_proxy"])
  func `a tool that asks the person first waits out the question`(tool: String) {
    #expect(LensToolCatalog.approvalTools.contains(tool))
    #expect(timeout(tool) > LensToolCatalog.networkApprovalWindow)
    #expect(timeout(tool, ["timeout_seconds": 120]) >= LensToolCatalog.networkApprovalWindow + .seconds(120))
  }

  @Test
  func `other tools keep the default, or the time they ask for`() {
    #expect(timeout("get_status") == .seconds(30))
    #expect(timeout("wait_for_transactions", ["timeout_seconds": 60]) == .seconds(65))
  }
}
