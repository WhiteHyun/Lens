import ComposableArchitecture
import Foundation
import LensMCPServer
import MCPClient

@Reducer
public struct MCPSettingsFeature {
  @ObservableState
  public struct State: Equatable {
    public var server: MCPServerState = .init()
    public var extraHeadersText = ""
    public var clientSetup: MCPClientSetup = .init(bridgePath: "")
    public var skills: [AgentSkill] = []
    public var commandLineToolState: CommandLineToolLink.State = .notInstalled
    public var turnedOffCount: Int?
    public var skillUpdatePending: AgentSkillInstaller.Client?
    public var skillError: String?
    public var commandLineToolReplacing: String?
    public var commandLineToolError: String?
    public var showsAdvanced = false
    var hasLoaded = false

    public var commandLineToolPath: String {
      CommandLineToolLink(target: clientSetup.bridgePath).linkPath
    }

    public init() {
    }
  }

  public enum Action: BindableAction, Equatable {
    case advancedRevealed
    case appeared
    case binding(BindingAction<State>)
    case commandLineToolInstalled(error: String?)
    case forgetApprovalsButtonTapped
    case installCommandLineToolButtonTapped
    case installSkillButtonTapped(AgentSkillInstaller.Client)
    case replaceCommandLineToolButtonTapped
    case replaceCommandLineToolConfirmed
    case replaceSkillConfirmed
    case serverStateChanged(MCPServerState)
    case task
    case turnOffAgentRulesButtonTapped
    case agentRulesTurnedOff(Int)
    case updateSkillButtonTapped(AgentSkillInstaller.Client)
  }

  @Dependency(\.mcp) var mcp

  public init() {
  }

  public var body: some Reducer<State, Action> {
    BindingReducer()
      .onChange(of: \.server.settings) { previous, proposed in
        Reduce { state, _ in
          let settings = state.server.managed.applying(proposed, over: previous)
          state.server.settings = settings
          guard settings != previous else { return .none }
          return .run { [mcp] _ in await mcp.updateSettings(settings) }
        }
      }
      .onChange(of: \.extraHeadersText) { _, text in
        Reduce { state, _ in
          let headers = text
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
          guard headers != state.server.settings.extraRedactedHeaders else { return .none }
          state.server.settings.extraRedactedHeaders = headers
          return .run { [mcp, settings = state.server.settings] _ in await mcp.updateSettings(settings) }
        }
      }
    Reduce { state, action in
      switch action {
      case .advancedRevealed:
        state.showsAdvanced = true
        return .none

      case .appeared:
        state.clientSetup = mcp.clientSetup()
        state.skills = mcp.skills()
        state.commandLineToolState = mcp.commandLineToolState()
        return .none

      case .binding:
        return .none

      case let .commandLineToolInstalled(error):
        state.commandLineToolError = error
        state.commandLineToolState = mcp.commandLineToolState()
        return .none

      case .forgetApprovalsButtonTapped:
        return .run { [mcp] _ in await mcp.forgetApprovals() }

      case .installCommandLineToolButtonTapped, .replaceCommandLineToolConfirmed:
        state.commandLineToolReplacing = nil
        return .run { [mcp] send in
          await send(.commandLineToolInstalled(error: mcp.installCommandLineTool()))
        }

      case let .installSkillButtonTapped(client):
        return installSkill(client, &state)

      case .replaceCommandLineToolButtonTapped:
        if case let .other(path) = state.commandLineToolState {
          state.commandLineToolReplacing = path
        }
        return .none

      case .replaceSkillConfirmed:
        guard let client = state.skillUpdatePending else { return .none }
        state.skillUpdatePending = nil
        return installSkill(client, &state)

      case let .serverStateChanged(server):
        state.server = server
        if !state.hasLoaded {
          state.hasLoaded = true
          state.extraHeadersText = server.settings.extraRedactedHeaders.joined(separator: ", ")
        }
        return .none

      case .task:
        return .run { [mcp] send in
          for await server in await mcp.serverStates() {
            await send(.serverStateChanged(server))
          }
        }

      case .turnOffAgentRulesButtonTapped:
        return .run { [mcp] send in
          await send(.agentRulesTurnedOff(mcp.turnOffAgentRules()))
        }

      case let .agentRulesTurnedOff(count):
        state.turnedOffCount = count
        return .none

      case let .updateSkillButtonTapped(client):
        state.skillUpdatePending = client
        return .none
      }
    }
  }

  private func installSkill(_ client: AgentSkillInstaller.Client, _ state: inout State) -> Effect<Action> {
    do {
      try mcp.installSkill(client)
    } catch {
      state.skillError = error.localizedDescription
    }
    state.skills = mcp.skills()
    return .none
  }
}
