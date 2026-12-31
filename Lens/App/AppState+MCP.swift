import AlertUI
import Foundation
import LensCoreKit
import LensMCPServer
import ProxyEngine

extension AppState {
  func activateMCP() {
    let mcp = mcp
    coordinator.keepProxyDevices(in: .defaults(.standard))
    if usesInProcessCore {
      mcp.startBreakpointWatchdog(engine: coordinator.breakpointEngine) { [weak self] id in
        self?.isAgentRule(id) ?? false
      }
    }
    Task { await migrateAgentRules(mcp.agentRules) }
    mcp.activate(
      snapshot: { [weak self] redaction in
        guard let self else {
          return TrafficSnapshot(status: Self.unavailableMCPStatus, redaction: redaction, transactions: [])
        }
        return mcpSnapshot(redaction: redaction)
      },
      version: { [weak self] in self?.mcpTrafficStore.listVersion ?? 0 },
      control: MCPRuleControl(
        appState: self,
        activity: mcp.activity,
        networkApproval: mcp.networkApproval,
        isControlEnabled: { [weak mcp] in mcp?.allowsControl ?? false },
        isFullToolSetEnabled: { [weak mcp] in mcp?.offersFullTools ?? false },
      ),
    )
  }

  func mcpSnapshot(redaction: RedactionPolicy) -> TrafficSnapshot {
    let store = mcpTrafficStore
    var status = LensStatus(
      appVersion: AccountInstallation.currentAppVersion(),
      isProxyRunning: isProxyRunning,
      proxyEndpoint: isProxyRunning ? advertisedProxyEndpoint.displayAddress : nil,
      isCapturePaused: store.isPaused,
      isRecording: captureRecorder.isRecording,
      captureLimitBytes: proxyConfiguration.maxBodyCaptureSize,
      pausedBreakpoints: usesInProcessCore
        ? coordinator.breakpointEngine.activeInterceptions.count
        : breakpointMirror.activeInterceptions.count,
    )
    status.isSystemProxyOn = isProxyRunning && MacSystemProxy.points(at: advertisedProxyEndpoint)
    status.inspectedHosts = proxyConfiguration.inspectedHosts
    return TrafficSnapshot(
      status: status,
      redaction: redaction,
      transactions: store.transactions.map(TransactionSnapshot.init(copying:)),
    )
  }

  private var mcpTrafficStore: TrafficStore {
    usesInProcessCore ? coordinator.trafficStore : trafficMirror
  }

  private static let unavailableMCPStatus: LensStatus = .init(
    appVersion: AccountInstallation.currentAppVersion(),
    isProxyRunning: false,
    proxyEndpoint: nil,
    isCapturePaused: false,
    isRecording: false,
    captureLimitBytes: ProxyConfiguration().maxBodyCaptureSize,
  )
}

extension MCPNetworkApproval.Presenter {
  static func alertPanel() -> Self {
    let panel = AlertPanel()
    return Self(
      present: { prompt, respond in panel.present(.networkApproval(prompt, respond: respond)) },
      dismiss: { panel.dismiss() },
    )
  }
}

extension AlertContent {
  static func networkApproval(
    _ prompt: MCPNetworkApproval.Prompt,
    respond: @escaping @MainActor (MCPNetworkApproval.Answer?) -> Void,
  ) -> Self {
    var actions = [AlertAction(title: "Deny", role: .secondary, shortcut: .cancel) { respond(.deny) }]
    if prompt.offersAlways {
      actions.append(AlertAction(title: "Always Allow", role: .secondary) { respond(.always) })
    }
    actions.append(AlertAction(title: "Allow Once", role: .primary) { respond(.once) })
    return Self(title: prompt.title, message: prompt.message, actions: actions, opensByItself: true)
  }
}
