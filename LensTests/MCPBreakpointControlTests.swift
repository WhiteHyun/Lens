import Foundation
import LensCoreKit
import LensDatabase
import LensFoundation
import LensMCPProtocol
import LensMCPServer
import LensPersistence
import NIOCore
import NIOPosix
import Testing
@testable import Lens
@testable import ProxyEngine

@MainActor
struct MCPBreakpointControlTests {
  private let client: ClientIdentity = .init(name: "claude-code", version: "2.1.0")

  private struct Harness {
    let appState: AppState
    let control: MCPRuleControl
    let activity: MCPActivityLog

    @MainActor
    var engine: BreakpointEngine {
      appState.coordinator.breakpointEngine
    }
  }

  private func makeHarness() throws -> Harness {
    let persistence = try PersistenceManager(database: LensDatabase.makeTemporary())
    persistence.ensureDefaultSpace()
    let appState = AppState(persistence: persistence)
    let defaults = try #require(UserDefaults(suiteName: "lens.mcp.tests.\(UUID().uuidString)"))
    let activity = MCPActivityLog()
    let control = MCPRuleControl(
      appState: appState,
      activity: activity,
      networkApproval: MCPNetworkApproval(defaults: defaults) { _ in nil },
      isControlEnabled: { true },
    )
    return Harness(appState: appState, control: control, activity: activity)
  }

  private func markAsAgents(_ rule: BreakpointRule, in harness: Harness) async {
    await harness.appState.replaceBreakpointRules(harness.engine.rules + [rule], forSpace: Space.defaultID)
    await harness.appState.moveIntoAgentFolder(rule.id)
  }

  private func makeWatchdog(_ harness: Harness) -> MCPBreakpointWatchdog {
    MCPBreakpointWatchdog(
      engine: harness.engine,
      isAgentRule: { [appState = harness.appState] in appState.ruleTree.agentRuleIDs.contains($0) },
      activity: harness.activity,
    )
  }

  private func pause(
    _ harness: Harness,
    rule: BreakpointRule = BreakpointRule(name: "Pause orders"),
    body: String = #"{"qty":1}"#,
  ) async -> (UUID, EventLoopFuture<BreakpointResolution>) {
    let id = UUID()
    let future = harness.engine.publishInterception(
      interceptionId: id,
      transactionId: UUID(),
      phase: .request,
      rule: rule,
      method: "POST",
      url: "https://api.example.com/v1/orders",
      headers: [("Content-Type", "application/json")],
      body: Data(body.utf8),
      eventLoop: MultiThreadedEventLoopGroup.singleton.next(),
    )
    for _ in 0 ..< 50 where !harness.engine.activeInterceptions.contains(where: { $0.id == id }) {
      await Task.yield()
    }
    return (id, future)
  }

  private func releaseRemaining(_ harness: Harness) {
    for interception in harness.engine.activeInterceptions {
      harness.engine.cancel(interceptionId: interception.id)
    }
  }

  @Test
  func `paused traffic is listed, with auto-resume only for the agent's breakpoints`() async throws {
    let harness = try makeHarness()
    defer { releaseRemaining(harness) }
    let agents = BreakpointRule(name: "Agent's")
    await markAsAgents(agents, in: harness)
    let (mine, _) = await pause(harness)
    let (theirs, _) = await pause(harness, rule: agents)

    let paused = await harness.control.pausedBreakpoints()

    #expect(paused.map(\.interception.id) == [mine, theirs])
    #expect(paused[0].autoResumeAt == nil)
    let autoResume = try #require(paused[1].autoResumeAt)
    #expect(abs(autoResume.timeIntervalSince(paused[1].interception.createdAt) - 60) < 0.001)
  }

  @Test
  func `an edited resume reaches the waiting handler`() async throws {
    let harness = try makeHarness()
    let (id, future) = await pause(harness)
    var edited = try #require(harness.engine.activeInterceptions.first)
    edited.body = Data("qty=2".utf8)

    try await harness.control.resolveBreakpoint(.resume(edited), client: client)

    let resolution = try await future.get()
    #expect(resolution.body == Data("qty=2".utf8))
    #expect(!harness.engine.activeInterceptions.contains { $0.id == id })
    #expect(harness.activity.entries.first?.client == "claude-code")
  }

  @Test
  func `resume original forwards the captured request`() async throws {
    let harness = try makeHarness()
    let (id, future) = await pause(harness, body: "original")

    try await harness.control.resolveBreakpoint(.resumeOriginal(interceptionID: id), client: client)

    #expect(try await future.get().body == Data("original".utf8))
  }

  @Test
  func `drop fails the handler so the connection closes`() async throws {
    let harness = try makeHarness()
    let (id, future) = await pause(harness)

    try await harness.control.resolveBreakpoint(.drop(interceptionID: id), client: client)

    await #expect(throws: BreakpointError.self) {
      _ = try await future.get()
    }
  }

  @Test
  func `something already resolved is refused`() async throws {
    let harness = try makeHarness()

    await #expect(throws: ControlFailure.self) {
      try await harness.control.resolveBreakpoint(.drop(interceptionID: UUID()), client: client)
    }
  }

  @Test
  func `the watchdog forwards the agent's breakpoints that wait too long and leaves people's alone`() async throws {
    let harness = try makeHarness()
    defer { releaseRemaining(harness) }
    let agents = BreakpointRule(name: "Agent's")
    await markAsAgents(agents, in: harness)
    let (mine, _) = await pause(harness)
    let (theirs, future) = await pause(harness, rule: agents, body: "untouched")
    let watchdog = makeWatchdog(harness)

    #expect(watchdog.tick(now: Date().addingTimeInterval(30)) == 0)
    #expect(watchdog.tick(now: Date().addingTimeInterval(61)) == 1)

    #expect(try await future.get().body == Data("untouched".utf8))
    #expect(harness.engine.activeInterceptions.map(\.id) == [mine])
    #expect(!harness.engine.activeInterceptions.contains { $0.id == theirs })
    #expect(harness.activity.entries.first?.action.contains("60 s") == true)
  }

  @Test
  func `a breakpoint a person moved out of the Agent changes folder waits like theirs`() async throws {
    let harness = try makeHarness()
    defer { releaseRemaining(harness) }
    let adopted = BreakpointRule(name: "Adopted")
    await markAsAgents(adopted, in: harness)
    #expect(await harness.appState.moveRuleTreeItem(.rule(adopted.id), toFolder: nil, at: 0))
    _ = await pause(harness, rule: adopted)

    #expect(makeWatchdog(harness).tick(now: Date().addingTimeInterval(61)) == 0)
    #expect(await harness.control.pausedBreakpoints().first?.autoResumeAt == nil)
  }
}
