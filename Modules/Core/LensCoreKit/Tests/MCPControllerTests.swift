import CustomDump
import Foundation
import LensMCPProtocol
import LensMCPServer
import MCPClient
import Testing
@testable import LensCoreKit

private nonisolated let profiles: [(Set<String>, Set<String>, [ChatChange])] = [
  ([], [], []),
  (["mcp.enabled"], [], []),
  ([], ["mcp.redactSecrets"], []),
  (["mcp.enabled"], ["mcp.enabled"], []),
  ([], ["mcp.enabled"], changes),
  (["mcp.enabled", "mcp.fullTools"], ["mcp.allowControl"], changes),
  (["mcp.enabled", "mcp.allowControl"], ["mcp.fullTools"], [.setCapturePaused(true)]),
  (["mcp.enabled", "mcp.allowControl", "mcp.fullTools"], ["mcp.enabled", "mcp.allowControl", "mcp.fullTools"], []),
]

private nonisolated let changes: [ChatChange] = [
  .setCapturePaused(true),
  .setBreakpointsArmed(true),
  .mockOnce(transaction: UUID()),
]

@MainActor
struct MCPControllerTests {
  @Test
  func `a switch the lens command wrote applies when Lens hears about it`() throws {
    let suite = "MCPControllerTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let controller = MCPController(defaults: defaults, socketPath: NSTemporaryDirectory() + "unused.sock", appVersion: "test")
    #expect(!controller.isEnabled)

    defaults.set(true, forKey: "mcp.enabled")
    controller.settingsChangedOutside()
    #expect(controller.isEnabled)

    defaults.set(false, forKey: "mcp.enabled")
    controller.settingsChangedOutside()
    #expect(!controller.isEnabled)
  }

  @Test
  func `attached to the core its activity shows with the app's, newest first`() throws {
    let suite = "MCPControllerTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let controller = MCPController(defaults: defaults, socketPath: NSTemporaryDirectory() + "unused.sock", appVersion: "test")
    let core = MCPActivityLog()
    core.record(client: "Claude Code", action: "Start the proxy", at: Date(timeIntervalSince1970: 100))
    controller.activity.record(client: "Claude Code", action: "Create rule", at: Date(timeIntervalSince1970: 200))

    controller.showCoreActivity(core.entries)
    #expect(controller.allActivity.map(\.action) == ["Create rule"])

    controller.servesSocket = false
    controller.showCoreActivity(core.entries)
    #expect(controller.allActivity.map(\.action) == ["Create rule", "Start the proxy"])
  }

  @Test
  func `switches set by a configuration profile report as managed`() throws {
    let suite = "MCPControllerTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let controller = MCPController(
      defaults: defaults,
      socketPath: NSTemporaryDirectory() + "unused.sock",
      appVersion: "test",
      isManaged: { $0 == "mcp.enabled" || $0 == "mcp.redactSecrets" },
    )

    #expect(controller.managed == MCPManagedSettings(isEnabled: true, redactsSecrets: true))
  }

  @Test(arguments: profiles)
  func `only what a profile turned off is kept from a person`(
    on: Set<String>,
    managed: Set<String>,
    turnedOff: [ChatChange],
  ) throws {
    let suite = "MCPControllerTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    for key in on {
      defaults.set(true, forKey: key)
    }
    let controller = MCPController(
      defaults: defaults,
      socketPath: NSTemporaryDirectory() + "unused.sock",
      appVersion: "test",
      isManaged: { managed.contains($0) },
    )

    let refused = changes.filter { controller.isTurnedOffByOrganization($0) }
    expectNoDifference(refused, turnedOff)
  }

  @Test
  func `a profile that arrives while Lens runs stops an approved change`() async throws {
    let suite = "MCPControllerTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(true, forKey: "mcp.enabled")
    defaults.set(true, forKey: "mcp.allowControl")
    var hasProfile = false
    let controller = MCPController(
      defaults: defaults,
      socketPath: NSTemporaryDirectory() + "unused.sock",
      appVersion: "test",
      isManaged: { hasProfile && $0 == "mcp.allowControl" },
    )
    #expect(!controller.isTurnedOffByOrganization(.setBreakpointsArmed(true)))

    hasProfile = true
    defaults.set(false, forKey: "mcp.allowControl")
    let refusal = ControlFailure("The organization that manages this Mac has turned this action off.")
    await #expect(throws: refusal) {
      try await controller.makeApproved(.setBreakpointsArmed(true), as: ClientIdentity(name: "Lens Chat", version: "1"))
    }
  }
}
