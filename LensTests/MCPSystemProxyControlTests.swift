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
struct MCPSystemProxyControlTests {
  private let client: ClientIdentity = .init(name: "claude-code", version: "2.1.0")

  private final class Person {
    var answer: MCPNetworkApproval.Answer? = .once
    var asked = [MCPNetworkApproval.Prompt]()
    var beforeAnswering: () async -> Void = {
    }
  }

  private struct Harness {
    let appState: AppState
    let control: MCPRuleControl
    let person: Person
    let helper: FakeSystemProxyClient
    let activity: MCPActivityLog

    var pointsAtLens: Bool {
      helper.states.values.allSatisfy { $0.web.isEnabled && $0.secureWeb.isEnabled && $0.web.host == "127.0.0.1" }
    }
  }

  private func makeHarness(
    helperStatus: SystemProxyManager.HelperStatus = .installed,
    startsProxy: Bool = true,
  ) async throws -> Harness {
    let persistence = try PersistenceManager(database: LensDatabase.makeTemporary())
    persistence.ensureDefaultSpace()
    let off = SystemProxyEndpointSnapshot(isEnabled: false, host: "", port: 0)
    let helper = FakeSystemProxyClient(states: [
      "Wi-Fi": .init(service: "Wi-Fi", web: off, secureWeb: off, bypassDomains: [])
    ])
    let appState = AppState(
      configuration: ProxyConfiguration(port: 0, bindAddress: "127.0.0.1"),
      persistence: persistence,
      systemProxyManager: SystemProxyManager(
        clientFactory: { helper },
        ownershipStore: InMemorySystemProxyOwnershipStore(),
        initialHelperStatus: helperStatus,
      ),
    )
    appState.routesMacTraffic = false
    let defaults = try #require(UserDefaults(suiteName: "lens.mcp.tests.\(UUID().uuidString)"))
    let person = Person()
    let activity = MCPActivityLog()
    let control = MCPRuleControl(
      appState: appState,
      activity: activity,
      networkApproval: MCPNetworkApproval(defaults: defaults) { prompt in
        person.asked.append(prompt)
        await person.beforeAnswering()
        return person.answer
      },
      isControlEnabled: { true },
      isFullToolSetEnabled: { true },
    )
    if startsProxy {
      _ = try await control.startProxy(client: client)
    }
    return Harness(appState: appState, control: control, person: person, helper: helper, activity: activity)
  }

  @Test
  func `turning it on asks the person, and turning it off doesn't`() async throws {
    let harness = try await makeHarness()

    #expect(try await harness.control.setSystemProxy(true, client: client))
    #expect(harness.person.asked == [.systemProxy(client: "claude-code")])
    #expect(harness.pointsAtLens)
    #expect(harness.appState.routesMacTraffic)

    #expect(try await !harness.control.setSystemProxy(true, client: client))
    #expect(harness.person.asked.count == 1)

    #expect(try await harness.control.setSystemProxy(false, client: client))
    #expect(harness.person.asked.count == 1)
    #expect(!harness.pointsAtLens)
    #expect(!harness.appState.routesMacTraffic)
    #expect(harness.activity.entries.map(\.action) == [
      "Turn off the system proxy",
      "Turn on the system proxy",
      "Turn on the system proxy",
      "Start the proxy",
    ])
    try await harness.appState.stopProxy()
  }

  @Test
  func `Always Allow turns it on again without asking`() async throws {
    let harness = try await makeHarness()
    harness.person.answer = .always

    _ = try await harness.control.setSystemProxy(true, client: client)
    _ = try await harness.control.setSystemProxy(false, client: client)
    #expect(try await harness.control.setSystemProxy(true, client: client))

    #expect(harness.person.asked.count == 1)
    #expect(harness.pointsAtLens)
    try await harness.appState.stopProxy(disableSystemProxy: true)
  }

  @Test(arguments: [MCPNetworkApproval.Answer.deny, nil])
  func `a denial or no answer changes nothing`(answer: MCPNetworkApproval.Answer?) async throws {
    let harness = try await makeHarness()
    harness.person.answer = answer

    await #expect(throws: ControlFailure.self) { try await harness.control.setSystemProxy(true, client: client) }

    #expect(!harness.pointsAtLens)
    #expect(!harness.appState.routesMacTraffic)
    #expect(harness.activity.entries.first?.failure != nil)
    try await harness.appState.stopProxy()
  }

  @Test(arguments: [SystemProxyManager.HelperStatus.notInstalled, .requiresApproval])
  func `without the Helper it refuses before asking`(status: SystemProxyManager.HelperStatus) async throws {
    let harness = try await makeHarness(helperStatus: status)
    harness.helper.failures = Array(repeating: .init(operation: .healthCheck), count: 5)

    let failure = await #expect(throws: ControlFailure.self) {
      try await harness.control.setSystemProxy(true, client: client)
    }

    #expect(failure?.message.contains("Helper") == true)
    #expect(harness.person.asked.isEmpty)
    #expect(!harness.appState.routesMacTraffic)
    try await harness.appState.stopProxy()
  }

  @Test
  func `one the person turns on while the question is open isn't the agent's`() async throws {
    let harness = try await makeHarness()
    harness.person.beforeAnswering = { _ = await harness.appState.setRoutesMacTraffic(true) }

    #expect(try await !harness.control.setSystemProxy(true, client: client))

    #expect(harness.person.asked.count == 1)
    #expect(harness.pointsAtLens)
    #expect(harness.appState.routesMacTraffic)
    try await harness.appState.stopProxy(disableSystemProxy: true)
  }

  @Test
  func `a stopped proxy is never pointed at`() async throws {
    let stopped = try await makeHarness(startsProxy: false)
    await #expect(throws: ControlFailure.self) { try await stopped.control.setSystemProxy(true, client: client) }
    #expect(stopped.person.asked.isEmpty)

    let stopping = try await makeHarness()
    stopping.person.beforeAnswering = { try? await stopping.appState.stopProxy() }
    await #expect(throws: ControlFailure.self) { try await stopping.control.setSystemProxy(true, client: client) }
    #expect(stopping.person.asked.count == 1)
    #expect(!stopping.pointsAtLens)
    #expect(!stopping.appState.routesMacTraffic)
  }

  @Test
  func `a failure to set it leaves the switch off and tells the agent why`() async throws {
    let harness = try await makeHarness()
    harness.helper.failure = .init(operation: .setWebProxy, service: "Wi-Fi")

    let failure = await #expect(throws: ControlFailure.self) {
      try await harness.control.setSystemProxy(true, client: client)
    }

    #expect(failure?.message.hasPrefix("Lens couldn't turn on the system proxy: ") == true)
    #expect(!harness.appState.routesMacTraffic)
    #expect(!harness.appState.systemProxyManager.wantsSystemProxyEnabled)
    harness.helper.failure = nil
    try await harness.appState.stopProxy(disableSystemProxy: true)
  }
}
