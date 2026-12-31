import Foundation
import LensCoreKit
import LensDatabase
import LensMCPProtocol
import LensMCPServer
import LensPersistence
import Testing
@testable import Lens
@testable import ProxyEngine

@MainActor
struct MCPReplayControlTests {
  private let client: ClientIdentity = .init(name: "claude-code", version: "2.1.0")

  @MainActor
  private final class Recorder {
    var prompts: [MCPNetworkApproval.Prompt] = []
    var sent: [ReplayRequest] = []
    var answer: MCPNetworkApproval.Answer? = .once
    var sendDelay: Duration = .zero
    var sendFailure: String?
  }

  private struct Harness {
    let appState: AppState
    let control: MCPRuleControl
    let approval: MCPNetworkApproval
    let activity: MCPActivityLog
    let recorder: Recorder
  }

  private func makeHarness(proxyRunning: Bool = true) throws -> Harness {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    let appState = AppState(persistence: persistence)
    appState.isProxyRunning = proxyRunning
    let defaults = try #require(UserDefaults(suiteName: "lens.mcp.tests.\(UUID().uuidString)"))
    let recorder = Recorder()
    let approval = MCPNetworkApproval(defaults: defaults) { prompt in
      recorder.prompts.append(prompt)
      try? await Task.sleep(for: .milliseconds(20))
      return recorder.answer
    }
    let activity = MCPActivityLog()
    let control = MCPRuleControl(
      appState: appState,
      activity: activity,
      networkApproval: approval,
      isControlEnabled: { true },
      send: { request in
        recorder.sent.append(request)
        try? await Task.sleep(for: recorder.sendDelay)
        return recorder.sendFailure
      },
      database: database,
    )
    return Harness(appState: appState, control: control, approval: approval, activity: activity, recorder: recorder)
  }

  private func request(
    _ url: String = "https://api.example.com/v1/orders?token=abc",
    timeout: Duration = .seconds(5),
  ) throws -> ReplayRequest {
    try ReplayRequest(
      source: .transaction(UUID()),
      method: "POST",
      url: #require(URL(string: url)),
      headers: [("Authorization", "Bearer s3cret")],
      body: Data("{}".utf8),
      appliesRules: true,
      timeout: timeout,
    )
  }

  @Test
  func `allowing once sends the request and asks again next time`() async throws {
    let harness = try makeHarness()
    let first = try request()

    let outcome = try await harness.control.replay(first, client: client)
    _ = try await harness.control.replay(request(), client: client)

    #expect(outcome == ReplayOutcome(approval: .once, completed: true))
    #expect(harness.recorder.sent.first?.transactionID == first.transactionID)
    #expect(harness.recorder.prompts.count == 2)
    let prompt = try #require(harness.recorder.prompts.first)
    #expect(prompt.client == "claude-code")
    #expect(prompt.request?.host == "api.example.com")
    #expect(prompt.request?.target == "POST https://api.example.com/v1/orders")
    #expect(harness.activity.entries.first?.action == "Replay POST https://api.example.com/v1/orders")
    #expect(harness.approval.approvedHosts.isEmpty)
  }

  @Test
  func `always allowing a host remembers it, also for calls waiting behind the prompt`() async throws {
    let harness = try makeHarness()
    harness.recorder.answer = .always

    async let first = harness.control.replay(request(), client: client)
    async let second = harness.control.replay(request("https://API.example.com/v2"), client: client)
    let outcomes = try await [first.approval, second.approval]

    #expect(outcomes.sorted { $0.rawValue < $1.rawValue } == [.always, .remembered])
    #expect(harness.recorder.prompts.count == 1)
    #expect(harness.recorder.sent.count == 2)
    #expect(harness.approval.approvedHosts == ["api.example.com"])

    harness.approval.forgetAll()
    #expect(harness.approval.approvedHosts.isEmpty)
  }

  @Test(arguments: [MCPNetworkApproval.Answer.deny, nil])
  func `a denial or no answer sends nothing and is logged`(answer: MCPNetworkApproval.Answer?) async throws {
    let harness = try makeHarness()
    harness.recorder.answer = answer

    await #expect(throws: ControlFailure.self) {
      try await harness.control.replay(request(), client: client)
    }
    #expect(harness.recorder.sent.isEmpty)
    #expect(harness.activity.entries.first?.failure?.contains("api.example.com") == true)
  }

  @Test
  func `nothing is asked while the proxy is stopped`() async throws {
    let harness = try makeHarness(proxyRunning: false)

    await #expect(throws: ControlFailure.self) {
      try await harness.control.replay(request(), client: client)
    }
    #expect(harness.recorder.prompts.isEmpty)
    #expect(harness.recorder.sent.isEmpty)
  }

  @Test
  func `a slow response answers as still running`() async throws {
    let harness = try makeHarness()
    harness.recorder.sendDelay = .seconds(2)

    let outcome = try await harness.control.replay(request(timeout: .milliseconds(50)), client: client)

    #expect(!outcome.completed)
    #expect(harness.recorder.sent.count == 1)
  }

  @Test
  func `a failed send is the error`() async throws {
    let harness = try makeHarness()
    harness.recorder.sendFailure = "Could not connect to the server."

    await #expect(throws: ControlFailure("Lens couldn't send the request: Could not connect to the server.")) {
      try await harness.control.replay(request(), client: client)
    }
  }
}
