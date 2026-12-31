import Dependencies
import DependenciesMacros
import Foundation
import LensMCPServer

public struct MCPSettings: Equatable, Sendable {
  public var isEnabled: Bool
  public var offersFullTools: Bool
  public var allowsControl: Bool
  public var redactsSecrets: Bool
  public var extraRedactedHeaders: [String]

  public init(
    isEnabled: Bool = false,
    offersFullTools: Bool = false,
    allowsControl: Bool = false,
    redactsSecrets: Bool = true,
    extraRedactedHeaders: [String] = [],
  ) {
    self.isEnabled = isEnabled
    self.offersFullTools = offersFullTools
    self.allowsControl = allowsControl
    self.redactsSecrets = redactsSecrets
    self.extraRedactedHeaders = extraRedactedHeaders
  }

  public enum Access: CaseIterable, Sendable {
    case off
    case read
    case change
  }

  public var access: Access {
    get { isEnabled ? (allowsControl ? .change : .read) : .off }
    set {
      isEnabled = newValue != .off
      if newValue != .off {
        allowsControl = newValue == .change
      }
    }
  }
}

public struct MCPManagedSettings: Equatable, Sendable {
  public var isEnabled: Bool
  public var offersFullTools: Bool
  public var allowsControl: Bool
  public var redactsSecrets: Bool

  public init(
    isEnabled: Bool = false,
    offersFullTools: Bool = false,
    allowsControl: Bool = false,
    redactsSecrets: Bool = false,
  ) {
    self.isEnabled = isEnabled
    self.offersFullTools = offersFullTools
    self.allowsControl = allowsControl
    self.redactsSecrets = redactsSecrets
  }

  public var isAnyManaged: Bool {
    isEnabled || offersFullTools || allowsControl || redactsSecrets
  }

  public func applying(_ proposed: MCPSettings, over current: MCPSettings) -> MCPSettings {
    var settings = proposed
    if isEnabled {
      settings.isEnabled = current.isEnabled
    }
    if offersFullTools {
      settings.offersFullTools = current.offersFullTools
    }
    if allowsControl {
      settings.allowsControl = current.allowsControl
    }
    if redactsSecrets {
      settings.redactsSecrets = current.redactsSecrets
    }
    return settings
  }
}

public struct MCPActivity: Identifiable, Equatable, Sendable {
  public let id: UUID
  public let date: Date
  public let client: String
  public let action: String
  public let failure: String?

  public init(id: UUID, date: Date, client: String, action: String, failure: String? = nil) {
    self.id = id
    self.date = date
    self.client = client
    self.action = action
    self.failure = failure
  }
}

public struct MCPServerState: Equatable, Sendable {
  public enum Status: Equatable, Sendable {
    case off
    case listening
    case failed(String)
  }

  public var settings: MCPSettings
  public var managed: MCPManagedSettings
  public var status: Status
  public var connectedClients: [ConnectedClient]
  public var approvedHosts: [String]
  public var allowsSystemProxy: Bool
  public var activity: [MCPActivity]
  public var agentRuleCount: Int
  public var agentRulesSwitchedOn: Int

  public init(
    settings: MCPSettings = MCPSettings(),
    managed: MCPManagedSettings = MCPManagedSettings(),
    status: Status = .off,
    connectedClients: [ConnectedClient] = [],
    approvedHosts: [String] = [],
    allowsSystemProxy: Bool = false,
    activity: [MCPActivity] = [],
    agentRuleCount: Int = 0,
    agentRulesSwitchedOn: Int = 0,
  ) {
    self.settings = settings
    self.managed = managed
    self.status = status
    self.connectedClients = connectedClients
    self.approvedHosts = approvedHosts
    self.allowsSystemProxy = allowsSystemProxy
    self.activity = activity
    self.agentRuleCount = agentRuleCount
    self.agentRulesSwitchedOn = agentRulesSwitchedOn
  }
}

extension MCPServerState {
  public var accessChoices: [MCPSettings.Access] {
    MCPSettings.Access.allCases.filter { access in
      var proposed = settings
      proposed.access = access
      return managed.applying(proposed, over: settings).access == access
    }
  }
}

public struct AgentSkill: Equatable, Sendable {
  public var client: AgentSkillInstaller.Client
  public var state: AgentSkillInstaller.State
  public var path: String

  public init(client: AgentSkillInstaller.Client, state: AgentSkillInstaller.State, path: String) {
    self.client = client
    self.state = state
    self.path = path
  }
}

@DependencyClient
public struct MCPClient: Sendable {
  public var serverStates: @Sendable () async -> AsyncStream<MCPServerState> = { .finished }
  public var updateSettings: @MainActor @Sendable (_ settings: MCPSettings) -> Void
  public var forgetApprovals: @MainActor @Sendable () -> Void
  public var turnOffAgentRules: @MainActor @Sendable () async -> Int = { 0 }
  public var clientSetup: @Sendable () -> MCPClientSetup = { MCPClientSetup(bridgePath: "") }
  public var skills: @Sendable () -> [AgentSkill] = { [] }
  public var installSkill: @Sendable (_ client: AgentSkillInstaller.Client) throws -> Void
  public var commandLineToolState: @Sendable () -> CommandLineToolLink.State = { .notInstalled }
  public var installCommandLineTool: @MainActor @Sendable () async -> String?
}

extension MCPClient: TestDependencyKey {
  public static let testValue: MCPClient = .init()
}

extension DependencyValues {
  public var mcp: MCPClient {
    get { self[MCPClient.self] }
    set { self[MCPClient.self] = newValue }
  }
}
