import ComposableArchitecture
import CustomDump
import Foundation
import LensMCPServer
import MCPClient
import Testing
@testable import MCPSettingsFeature

@MainActor
struct MCPSettingsFeatureTests {
  @Test
  func `what is installed is there with the first frame`() async {
    let setup = MCPClientSetup(bridgePath: "/Applications/Lens.app/Contents/MacOS/lens-mcp")
    let skills = [AgentSkill(client: .codex, state: .outdated, path: "~/.codex/skills/lens")]
    let store = TestStore(initialState: MCPSettingsFeature.State()) { MCPSettingsFeature() } withDependencies: {
      $0.mcp.clientSetup = { setup }
      $0.mcp.skills = { skills }
      $0.mcp.commandLineToolState = { .installed }
    }

    await store.send(.appeared) {
      $0.clientSetup = setup
      $0.skills = skills
      $0.commandLineToolState = .installed
    }
  }

  @Test
  func `the tab follows the server and fills the headers field once`() async {
    let first = MCPServerState(settings: MCPSettings(isEnabled: true, extraRedactedHeaders: ["X-Tenant-ID"]))
    let second = MCPServerState(
      settings: MCPSettings(isEnabled: true, extraRedactedHeaders: ["X-Tenant-ID", "X-Session"]),
      status: .listening,
    )
    let store = TestStore(initialState: MCPSettingsFeature.State()) { MCPSettingsFeature() } withDependencies: {
      $0.mcp.serverStates = {
        AsyncStream {
          $0.yield(first)
          $0.yield(second)
          $0.finish()
        }
      }
    }
    store.exhaustivity = .off

    await store.send(.task)
    await store.skipReceivedActions()
    #expect(store.state.server == second)
    #expect(store.state.extraHeadersText == "X-Tenant-ID")
  }

  @Test
  func `switches and the headers field save the settings`() async {
    let saved = LockIsolated<[MCPSettings]>([])
    let store = TestStore(initialState: MCPSettingsFeature.State()) { MCPSettingsFeature() } withDependencies: {
      $0.mcp.updateSettings = { settings in saved.withValue { $0.append(settings) } }
    }

    await store.send(.binding(.set(\.server.settings.isEnabled, true))) { $0.server.settings.isEnabled = true }
    await store.send(.binding(.set(\.extraHeadersText, " X-Tenant-ID, ,X-Session "))) {
      $0.extraHeadersText = " X-Tenant-ID, ,X-Session "
      $0.server.settings.extraRedactedHeaders = ["X-Tenant-ID", "X-Session"]
    }
    await store.finish()
    #expect(saved.value == [
      MCPSettings(isEnabled: true),
      MCPSettings(isEnabled: true, extraRedactedHeaders: ["X-Tenant-ID", "X-Session"]),
    ])
  }

  @Test
  func `one choice sets reading and changing, and Off keeps what was allowed`() async {
    let saved = LockIsolated<[MCPSettings]>([])
    let store = TestStore(initialState: MCPSettingsFeature.State()) { MCPSettingsFeature() } withDependencies: {
      $0.mcp.updateSettings = { settings in saved.withValue { $0.append(settings) } }
    }

    await store.send(.binding(.set(\.server.settings.access, .change))) {
      $0.server.settings.isEnabled = true
      $0.server.settings.allowsControl = true
    }
    await store.send(.binding(.set(\.server.settings.access, .off))) { $0.server.settings.isEnabled = false }
    await store.send(.binding(.set(\.server.settings.access, .read))) {
      $0.server.settings.isEnabled = true
      $0.server.settings.allowsControl = false
    }
    await store.finish()
    expectNoDifference(saved.value, [
      MCPSettings(isEnabled: true, allowsControl: true),
      MCPSettings(allowsControl: true),
      MCPSettings(isEnabled: true),
    ])
  }

  @Test(arguments: [
    (MCPSettings(isEnabled: true), MCPManagedSettings(), MCPSettings.Access.allCases),
    (MCPSettings(isEnabled: true), MCPManagedSettings(isEnabled: true), [.read, .change]),
    (MCPSettings(isEnabled: true), MCPManagedSettings(allowsControl: true), [.off, .read]),
    (MCPSettings(allowsControl: true), MCPManagedSettings(allowsControl: true), [.off, .change]),
    (MCPSettings(isEnabled: true), MCPManagedSettings(isEnabled: true, allowsControl: true), [.read]),
    (MCPSettings(), MCPManagedSettings(isEnabled: true), [.off]),
  ])
  func `only the choices a profile leaves open are offered`(
    settings: MCPSettings,
    managed: MCPManagedSettings,
    choices: [MCPSettings.Access],
  ) {
    expectNoDifference(MCPServerState(settings: settings, managed: managed).accessChoices, choices)
  }

  @Test
  func `a switch the organization manages stays put while the others save`() async {
    let saved = LockIsolated<[MCPSettings]>([])
    var state = MCPSettingsFeature.State()
    state.server.managed = MCPManagedSettings(isEnabled: true, allowsControl: true)
    let store = TestStore(initialState: state) { MCPSettingsFeature() } withDependencies: {
      $0.mcp.updateSettings = { settings in saved.withValue { $0.append(settings) } }
    }

    await store.send(.binding(.set(\.server.settings.isEnabled, true)))
    await store.send(.binding(.set(\.server.settings.allowsControl, true)))
    await store.send(.binding(.set(\.server.settings.offersFullTools, true))) {
      $0.server.settings.offersFullTools = true
    }
    await store.finish()
    #expect(saved.value == [MCPSettings(offersFullTools: true)])
  }

  @Test
  func `the app's report of a managed switch is taken as is`() async {
    let saved = LockIsolated<[MCPSettings]>([])
    var state = MCPSettingsFeature.State()
    state.server.managed = MCPManagedSettings(isEnabled: true)
    let store = TestStore(initialState: state) { MCPSettingsFeature() } withDependencies: {
      $0.mcp.updateSettings = { settings in saved.withValue { $0.append(settings) } }
    }
    let reported = MCPServerState(settings: MCPSettings(isEnabled: true), managed: MCPManagedSettings(isEnabled: true))

    await store.send(.serverStateChanged(reported)) {
      $0.server = reported
      $0.hasLoaded = true
    }
    await store.finish()
    #expect(saved.value.isEmpty)
  }

  @Test
  func `a changed skill is replaced only after confirming, and a failure is shown`() async {
    struct DiskFull: LocalizedError {
      var errorDescription: String? {
        "The disk is full."
      }
    }
    let installs = LockIsolated<[AgentSkillInstaller.Client]>([])
    let store = TestStore(initialState: MCPSettingsFeature.State()) { MCPSettingsFeature() } withDependencies: {
      $0.mcp.installSkill = { client in
        installs.withValue { $0.append(client) }
        throw DiskFull()
      }
      $0.mcp.skills = { [] }
    }

    await store.send(.updateSkillButtonTapped(.claudeCode)) { $0.skillUpdatePending = .claudeCode }
    #expect(installs.value.isEmpty)
    await store.send(.replaceSkillConfirmed) {
      $0.skillUpdatePending = nil
      $0.skillError = "The disk is full."
    }
    #expect(installs.value == [.claudeCode])
  }

  @Test
  func `replacing another lens command asks first and reports a failure`() async {
    var initial = MCPSettingsFeature.State()
    initial.commandLineToolState = .other("/opt/homebrew/bin/lens")
    let store = TestStore(initialState: initial) { MCPSettingsFeature() } withDependencies: {
      $0.mcp.installCommandLineTool = { "macOS refused to create the link." }
      $0.mcp.commandLineToolState = { .other("/opt/homebrew/bin/lens") }
    }

    await store.send(.replaceCommandLineToolButtonTapped) { $0.commandLineToolReplacing = "/opt/homebrew/bin/lens" }
    await store.send(.replaceCommandLineToolConfirmed) { $0.commandLineToolReplacing = nil }
    await store.receive(\.commandLineToolInstalled) { $0.commandLineToolError = "macOS refused to create the link." }
  }

  @Test
  func `turning off agent rules shows how many were switched off`() async {
    let store = TestStore(initialState: MCPSettingsFeature.State()) { MCPSettingsFeature() } withDependencies: {
      $0.mcp.turnOffAgentRules = { 3 }
    }

    await store.send(.turnOffAgentRulesButtonTapped)
    await store.receive(\.agentRulesTurnedOff) { $0.turnedOffCount = 3 }
  }
}
