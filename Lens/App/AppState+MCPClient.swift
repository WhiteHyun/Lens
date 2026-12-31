import AppKit
import Foundation
import LensCoreKit
import LensMCPServer
import MCPClient

extension MCPClient {
  static func live(_ owner: WeakAppState) -> Self {
    let skillInstaller = AgentSkillInstaller.bundledSkill.map {
      AgentSkillInstaller(home: FileManager.default.homeDirectoryForCurrentUser, skill: $0)
    }
    let setup = MCPClientSetup(
      bridgePath: Bundle.main.bundleURL.appending(path: "Contents/MacOS/lens-mcp").path(percentEncoded: false)
    )
    let commandLineTool = CommandLineToolLink(target: setup.bridgePath)
    return MCPClient(
      serverStates: {
        await observedValues {
          guard let appState = owner.appState else { return MCPServerState() }
          return appState.mcpServerState()
        }
      },
      updateSettings: { proposed in
        guard let appState = owner.appState else { return }
        let mcp = appState.mcp
        let settings = mcp.managed.applying(proposed, over: appState.mcpSettings())
        if mcp.allowsControl != settings.allowsControl {
          mcp.allowsControl = settings.allowsControl
        }
        if mcp.isEnabled != settings.isEnabled {
          mcp.isEnabled = settings.isEnabled
        }
        if mcp.offersFullTools != settings.offersFullTools {
          mcp.offersFullTools = settings.offersFullTools
        }
        if mcp.redactsSecrets != settings.redactsSecrets {
          mcp.redactsSecrets = settings.redactsSecrets
        }
        if mcp.extraRedactedHeaders != settings.extraRedactedHeaders {
          mcp.extraRedactedHeaders = settings.extraRedactedHeaders
        }
      },
      forgetApprovals: { owner.appState?.mcp.networkApproval.forgetAll() },
      turnOffAgentRules: { await owner.appState?.turnOffAgentFolders() ?? 0 },
      clientSetup: { setup },
      skills: {
        guard let skillInstaller else { return [] }
        return AgentSkillInstaller.Client.allCases.map { client in
          AgentSkill(
            client: client,
            state: skillInstaller.state(for: client),
            path: (skillInstaller.destination(for: client).path as NSString).abbreviatingWithTildeInPath,
          )
        }
      },
      installSkill: { client in try skillInstaller?.install(for: client) },
      commandLineToolState: { commandLineTool.state() },
      installCommandLineTool: {
        var error: NSDictionary?
        NSAppleScript(source: commandLineTool.installScript)?.executeAndReturnError(&error)
        guard let error, error[NSAppleScript.errorNumber] as? Int != -128 else { return nil }
        return error[NSAppleScript.errorMessage] as? String ?? String(localized: "macOS refused to create the link.")
      },
    )
  }
}

extension AppState {
  fileprivate func mcpSettings() -> MCPSettings {
    MCPSettings(
      isEnabled: mcp.isEnabled,
      offersFullTools: mcp.offersFullTools,
      allowsControl: mcp.allowsControl,
      redactsSecrets: mcp.redactsSecrets,
      extraRedactedHeaders: mcp.extraRedactedHeaders,
    )
  }

  func mcpServerState() -> MCPServerState {
    let summary = agentFolderSummary()
    let mcpServerStatus: MCPServerState.Status =
      switch mcp.status {
      case .off: .off
      case .listening: .listening
      case let .failed(reason): .failed(reason)
      }
    return MCPServerState(
      settings: mcpSettings(),
      managed: mcp.managed,
      status: mcpServerStatus,
      connectedClients: mcp.connectedClients,
      approvedHosts: mcp.networkApproval.approvedHosts,
      allowsSystemProxy: mcp.networkApproval.allowsSystemProxy,
      activity: mcp.allActivity.map {
        MCPActivity(id: $0.id, date: $0.date, client: $0.client, action: $0.action, failure: $0.failure)
      },
      agentRuleCount: summary.rules,
      agentRulesSwitchedOn: summary.switchedOn,
    )
  }
}
