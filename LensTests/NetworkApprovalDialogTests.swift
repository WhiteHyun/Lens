import AlertUI
import LensCoreKit
import Testing
@testable import Lens

@MainActor
struct NetworkApprovalDialogTests {
  private let prompt: MCPNetworkApproval.Prompt = .init(
    client: "Claude",
    host: "api.example.com",
    request: "POST https://api.example.com/v1/orders",
    appliesRules: true,
  )

  @Test(arguments: [false, true])
  func `no key allows it, and Esc denies it`(isSystemProxy: Bool) {
    var answers = [MCPNetworkApproval.Answer?]()
    let prompt = isSystemProxy ? .systemProxy(client: "Claude") : prompt
    let content = AlertContent.networkApproval(prompt) { answers.append($0) }

    #expect(content.opensByItself)
    #expect(content.actions.map(\.title) == ["Deny", "Always Allow", "Allow Once"])
    #expect(content.actions.map(\.shortcut) == [.cancel, .none, .none])

    for item in content.actions {
      item.action()
    }
    #expect(answers == [.deny, .always, .once])
  }

  @Test
  func `an environment that asks every time has no Always Allow`() {
    let prompt = MCPNetworkApproval.Prompt(
      client: "Claude",
      host: "api.example.com",
      request: "POST https://api.example.com/v1/orders",
      appliesRules: true,
      environment: "Prod",
    )
    #expect(AlertContent.networkApproval(prompt) { _ in }.actions.map(\.title) == ["Deny", "Allow Once"])
  }
}
