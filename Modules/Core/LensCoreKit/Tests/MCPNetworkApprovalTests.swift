import Foundation
import LensMCPServer
import Testing
@testable import LensCoreKit

@MainActor
struct MCPNetworkApprovalTests {
  private let prompt = MCPNetworkApproval.Prompt(
    client: "Claude Code",
    host: "api.example.com",
    request: "GET https://api.example.com/items",
    appliesRules: true,
  )

  private func makeApproval(window: Duration = .seconds(60)) throws -> MCPNetworkApproval {
    let defaults = try #require(UserDefaults(suiteName: "lens.approval.tests.\(UUID().uuidString)"))
    return MCPNetworkApproval(defaults: defaults, approvalTimeout: window)
  }

  @Test
  func `the open prompt waits for the user's answer`() async throws {
    let approval = try makeApproval()

    async let decision = approval.authorize(prompt)
    while approval.pendingPrompt == nil {
      await Task.yield()
    }
    #expect(approval.pendingPrompt?.request?.host == "api.example.com")
    approval.answer(.always)

    #expect(try await decision == .always)
    #expect(approval.pendingPrompt == nil)
    #expect(approval.approvedHosts == ["api.example.com"])
  }

  @Test
  func `a host one process allowed for always is remembered by the other`() async throws {
    let suite = "lens.approval.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let core = MCPNetworkApproval(defaults: defaults) { _ in .always }
    let app = MCPNetworkApproval(defaults: defaults) { _ in
      Issue.record("The app shouldn't ask again")
      return nil
    }
    var told = 0
    core.onChange = { told += 1 }

    #expect(try await core.authorize(prompt) == .always)
    #expect(told == 1)
    #expect(try await app.authorize(prompt) == .remembered)

    app.forgetAll()
    core.reload()
    #expect(core.approvedHosts.isEmpty)
  }

  @Test
  func `an environment that asks every time is asked about on an allowed host too`() async throws {
    let suite = "lens.approval.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    var asked = [MCPNetworkApproval.Prompt]()
    let approval = MCPNetworkApproval(defaults: defaults) { prompt in
      asked.append(prompt)
      return prompt.offersAlways ? .always : .once
    }
    let change = MCPNetworkApproval.Prompt(
      client: "Claude Code",
      host: "api.example.com",
      request: "DELETE https://api.example.com/items/7",
      appliesRules: true,
      environment: "Prod",
    )

    #expect(try await approval.authorize(prompt) == .always)
    #expect(try await approval.authorize(change) == .once)
    #expect(try await approval.authorize(change) == .once)
    #expect(try await approval.authorize(prompt) == .remembered)
    #expect(asked == [prompt, change, change])
    #expect(change.message.contains("Prod"))
  }

  @Test
  func `the system proxy is remembered on its own, and forgotten with the hosts`() async throws {
    let suite = "lens.approval.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    var asked = [MCPNetworkApproval.Prompt]()
    let approval = MCPNetworkApproval(defaults: defaults) { prompt in
      asked.append(prompt)
      return .always
    }
    let systemProxy = MCPNetworkApproval.Prompt.systemProxy(client: "Claude Code")

    #expect(try await approval.authorize(prompt) == .always)
    #expect(!approval.allowsSystemProxy)
    #expect(try await approval.authorize(systemProxy) == .always)
    #expect(try await approval.authorize(systemProxy) == .remembered)
    #expect(asked == [prompt, systemProxy])
    #expect(approval.approvedHosts == ["api.example.com"])

    let core = MCPNetworkApproval(defaults: defaults)
    #expect(core.allowsSystemProxy)
    approval.forgetAll()
    core.reload()
    #expect(!core.allowsSystemProxy)
    #expect(core.approvedHosts.isEmpty)
  }

  @Test
  func `a refused system proxy says so to the agent`() async throws {
    let defaults = try #require(UserDefaults(suiteName: "lens.approval.tests.\(UUID().uuidString)"))
    let approval = MCPNetworkApproval(defaults: defaults) { _ in .deny }

    let failure = await #expect(throws: ControlFailure.self) {
      try await approval.authorize(.systemProxy(client: "Claude Code"))
    }
    #expect(failure?.message == "The user denied turning on the system proxy.")
    #expect(!approval.allowsSystemProxy)
  }

  @Test
  func `nobody answering refuses the request when the window closes`() async throws {
    let approval = try makeApproval(window: .milliseconds(50))

    await #expect(throws: ControlFailure.self) { try await approval.authorize(prompt) }
    #expect(approval.pendingPrompt == nil)
  }
}
