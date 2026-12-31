import AlertUI
import ButtonsUI
import ComposableArchitecture
import LensFoundation
import LensMCPProtocol
import LensMCPServer
import MCPClient
import SettingsUI
import SwiftUI
import TooltipUI

public struct MCPSettingsView: View {
  @Bindable var store: StoreOf<MCPSettingsFeature>

  @Environment(\.openURL) private var openURL

  public init(store: StoreOf<MCPSettingsFeature>) {
    self.store = store
  }

  public var body: some View {
    VStack(alignment: .leading, spacing: 24) {
      if store.server.managed.isAnyManaged {
        Label("Your organization manages some of these settings.", systemImage: "building.2")
          .font(.callout)
          .foregroundStyle(.secondary)
          .settingsTextInset()
      }
      accessGroup
      connectGroup
      if showsChanges {
        changesGroup
      }
      SettingsDisclosure("Advanced", isExpanded: $store.showsAdvanced) {
        privacyGroup
          .padding(.top, 12)
      }
    }
    .toggleStyle(.lensSwitch)
    .controlSize(.small)
    .onAppear { store.send(.appeared) }
    .task { await store.send(.task).finish() }
    .onSettingRevealed(perform: settingRevealed)
    .lensAlert(
      isPresented: $store.skillUpdatePending.isPresented,
      verbatimTitle: String(localized: "Replace the Lens Skill?"),
      message: {
        String(localized: """
          The lens skill installed for this client differs from the one in this version of Lens. \
          Replacing it discards any edits made to it.
          """)
      },
      primaryTitle: String(localized: "Replace"),
      cancelTitle: String(localized: "Cancel"),
      onPrimary: { store.send(.replaceSkillConfirmed) },
      onCancel: { store.skillUpdatePending = nil },
    )
    .lensAlert(
      isPresented: $store.skillError.isPresented,
      title: "Couldn’t Install the Skill",
      verbatimMessage: { store.skillError ?? "" },
      onPrimary: { store.skillError = nil },
    )
    .lensAlert(
      isPresented: $store.commandLineToolReplacing.isPresented,
      verbatimTitle: String(localized: "Replace \(store.commandLineToolPath)?"),
      message: {
        String(localized: """
          Something else is already there (\(store.commandLineToolReplacing ?? "")). \
          Lens replaces it with a link to this Lens's lens command.
          """)
      },
      primaryTitle: String(localized: "Replace"),
      cancelTitle: String(localized: "Cancel"),
      onPrimary: { store.send(.replaceCommandLineToolConfirmed) },
      onCancel: { store.commandLineToolReplacing = nil },
    )
    .lensAlert(
      isPresented: $store.commandLineToolError.isPresented,
      title: "Couldn’t Install the Command Line Tool",
      verbatimMessage: { store.commandLineToolError ?? "" },
      onPrimary: { store.commandLineToolError = nil },
    )
  }

  private func settingRevealed(_ setting: SettingsDestination) {
    if setting == .mcpRedaction {
      store.send(.advancedRevealed)
    }
  }

  private var accessGroup: some View {
    SettingsSection("Access") {
      VStack(alignment: .leading, spacing: 6) {
        LabeledContent("AI clients") {
          Picker("AI clients", selection: $store.server.settings.access) {
            ForEach(store.server.accessChoices, id: \.self) { access in
              Text(access.title).tag(access)
            }
          }
          .labelsHidden()
          .pickerStyle(.segmented)
          .fixedSize()
          .disabled(store.server.accessChoices.count < 2)
        }
        Text(verbatim: accessSummary)
          .settingsCaption()
      }
      .settingsAnchor(.mcpControl)
      LabeledContent {
        Toggle("Full tool set", isOn: $store.server.settings.offersFullTools)
          .labelsHidden()
          .disabled(!store.server.settings.isEnabled || store.server.managed.offersFullTools)
      } label: {
        rowLabel(
          Text("Full tool set"),
          detail: Text("""
            Adds tools for Sessions, Collections, the proxy and the system proxy. They take room in the agent's context.
            """),
        )
      }
      .settingsAnchor(.mcpTools)
      if store.server.settings.isEnabled || store.server.status != .off {
        LabeledContent {
          statusLabel
        } label: {
          SettingsRowLabel {
            Text("Status")
          } detail: {
            ForEach(store.server.connectedClients) { client in
              connectedClient(client)
            }
          }
        }
      }
    }
    .settingsAnchor(.mcpServer)
  }

  private var connectGroup: some View {
    SettingsSection("Connect") {
      clientRow("Claude Code", command: store.clientSetup.claudeCodeCommand, skill: .claudeCode)
      clientRow("Codex", command: store.clientSetup.codexCommand, skill: .codex)
      linkRow("Cursor", title: String(localized: "Add to Cursor"), url: store.clientSetup.cursorInstallURL)
      linkRow("VS Code", title: String(localized: "Add to VS Code"), url: store.clientSetup.vsCodeInstallURL)
      LabeledContent {
        CopyButton("Copy Configuration") { store.clientSetup.claudeDesktopConfig }
      } label: {
        rowLabel(Text(verbatim: "Claude Desktop"), detail: Text("Add to claude_desktop_config.json"))
      }
      commandLineToolRow
    } footer: {
      Text(
        """
        Paste a copied command in Terminal. The skill teaches an agent how to work with Lens and to clean up after \
        itself. The lens command has the same access as AI clients.
        """
      )
      .settingsFootnote()
    }
    .settingsAnchor(.mcpClients)
  }

  private var changesGroup: some View {
    SettingsSection("Changes by AI clients") {
      LabeledContent {
        HStack(spacing: 8) {
          if let turnedOffCount = store.turnedOffCount {
            Text(turnedOffCount == 1 ? "Turned off 1 rule" : "Turned off \(turnedOffCount) rules")
              .foregroundStyle(.secondary)
          }
          Button("Turn Off All") { store.send(.turnOffAgentRulesButtonTapped) }
            .disabled(store.server.agentRulesSwitchedOn == 0)
        }
      } label: {
        rowLabel(Text("Rules created by AI clients"), detail: Text(verbatim: agentRuleSummary))
      }
      LabeledContent {
        Button("Forget All") { store.send(.forgetApprovalsButtonTapped) }
          .disabled(allowedWithoutAsking.isEmpty)
      } label: {
        rowLabel(
          Text("Allowed without asking"),
          detail: Text(verbatim: allowedWithoutAsking.isEmpty
            ? String(localized: """
              Nothing yet. Lens asks before an AI client sends a request to a new host or turns on the system proxy.
              """)
            : allowedWithoutAsking.joined(separator: ", ")),
        )
      }
      if !store.server.activity.isEmpty {
        VStack(alignment: .leading, spacing: 6) {
          Text("Recent changes")
          ForEach(store.server.activity.prefix(8)) { entry in
            activityRow(entry)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
    .buttonsIgnoreActivatingClick()
  }

  private var privacyGroup: some View {
    SettingsSection("Privacy") {
      LabeledContent {
        Toggle("Redact credentials", isOn: $store.server.settings.redactsSecrets)
          .labelsHidden()
          .disabled(store.server.managed.redactsSecrets)
      } label: {
        rowLabel(
          Text("Redact credentials"),
          detail: Text("""
            Hides authorization, cookie, API key and token values in headers and URLs. Bodies are sent as captured.
            """),
        )
      }
      .settingsAnchor(.mcpRedaction)
      LabeledContent("Also redact headers") {
        TextField("X-Tenant-ID, X-Session", text: $store.extraHeadersText)
          .labelsHidden()
          .frame(width: 240)
          .disabled(!store.server.settings.redactsSecrets)
      }
    }
  }

  private func clientRow(_ name: String, command: String, skill client: AgentSkillInstaller.Client) -> some View {
    LabeledContent {
      HStack(spacing: 8) {
        if let skill = store.skills.first(where: { $0.client == client }) {
          skillControl(skill)
        }
        CopyButton("Copy Command") { command }
      }
    } label: {
      SettingsRowLabel {
        Text(verbatim: name)
      } detail: {
        Text(verbatim: command)
          .monospaced()
          .lineLimit(1)
          .truncationMode(.middle)
          .lensTooltip(verbatim: command)
      }
    }
  }

  @ViewBuilder
  private func skillControl(_ skill: AgentSkill) -> some View {
    switch skill.state {
    case .notInstalled:
      Button("Install Skill") { store.send(.installSkillButtonTapped(skill.client)) }
        .allowsWindowActivationEvents(false)
        .lensTooltip(verbatim: skill.path)

    case .installed:
      Label("Skill installed", systemImage: "checkmark.circle.fill")
        .foregroundStyle(.secondary)
        .lensTooltip(verbatim: skill.path)

    case .outdated:
      Button("Update Skill…") { store.send(.updateSkillButtonTapped(skill.client)) }
        .lensTooltip(verbatim: skill.path)
    }
  }

  private var commandLineToolRow: some View {
    LabeledContent {
      switch store.commandLineToolState {
      case .notInstalled:
        Button("Install Command Line Tool") { store.send(.installCommandLineToolButtonTapped) }
          .allowsWindowActivationEvents(false)

      case .installed:
        Label("Installed", systemImage: "checkmark.circle.fill")
          .foregroundStyle(.secondary)

      case .other:
        Button("Replace…") { store.send(.replaceCommandLineToolButtonTapped) }
      }
    } label: {
      rowLabel(Text("lens command for Terminal and scripts"), detail: Text(verbatim: store.commandLineToolPath))
    }
  }

  private func rowLabel(_ title: Text, detail: Text) -> some View {
    SettingsRowLabel {
      title
    } detail: {
      detail
    }
  }

  private var accessSummary: String {
    let settings = store.server.settings
    guard settings.access != .off else { return settings.access.summary }
    let credentials = settings.redactsSecrets
      ? String(localized: "Credentials in headers and URLs are hidden; bodies are sent as captured.")
      : String(localized: "Credentials are sent as captured.")
    return settings.access.summary + " " + credentials
  }

  private var showsChanges: Bool {
    let server = store.server
    return server.settings.access == .change || server.agentRuleCount > 0 || !allowedWithoutAsking.isEmpty
      || !server.activity.isEmpty
  }

  private var allowedWithoutAsking: [String] {
    (store.server.allowsSystemProxy ? [String(localized: "System Proxy")] : []) + store.server.approvedHosts
  }

  private var agentRuleSummary: String {
    let count = store.server.agentRuleCount
    let switchedOn = store.server.agentRulesSwitchedOn
    guard count > 0 || switchedOn > 0 else {
      return String(localized: "None yet. Rules agents create go into an “Agent changes” folder on the Rules page.")
    }
    let summary = count == 1
      ? String(localized: "1 rule in “Agent changes” folders across your Spaces.")
      : String(localized: "\(count) rules in “Agent changes” folders across your Spaces.")
    return switchedOn == 0 ? summary + " " + String(localized: "All switched off.") : summary
  }

  private func activityRow(_ entry: MCPActivity) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
      Image(systemName: entry.failure == nil ? "checkmark.circle" : "xmark.circle")
        .foregroundStyle(entry.failure == nil ? Color.secondary : Color.red)
      VStack(alignment: .leading, spacing: 2) {
        Text("\(entry.client): \(entry.action)")
          .lineLimit(1)
          .truncationMode(.middle)
        if let failure = entry.failure {
          Text(failure)
            .font(.caption)
            .foregroundStyle(.red)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
      Spacer(minLength: 8)
      Text(entry.date, format: .relative(presentation: .named))
        .font(.caption)
        .foregroundStyle(.secondary)
    }
  }

  private var statusLabel: some View {
    let connected = store.server.connectedClients.count
    let (color, text): (Color, String) =
      switch store.server.status {
      case .off:
        (.secondary, String(localized: "Off"))

      case .listening:
        (
          .green,
          connected == 0 ? String(localized: "Listening") : String(localized: "Listening · \(connected) connected"),
        )

      case let .failed(reason):
        (.red, String(localized: "Couldn't start: \(reason)"))
      }
    return HStack(spacing: 6) {
      Circle()
        .fill(color)
        .frame(width: 8, height: 8)
      Text(text)
        .foregroundStyle(.secondary)
        .lineLimit(2)
    }
  }

  private func linkRow(_ client: String, title: String, url: URL?) -> some View {
    LabeledContent(client) {
      Button(title) {
        if let url {
          openURL(url)
        }
      }
      .disabled(url == nil)
    }
  }

  private func connectedClient(_ client: ConnectedClient) -> some View {
    let name = client.client.map { "\($0.displayName) \($0.version)" } ?? String(localized: "Unknown client")
    let date = client.lastCallAt ?? client.connectedAt
    return client.lastCallAt == nil
      ? Text("\(name): connected \(date, format: .relative(presentation: .named))")
      : Text("\(name): last call \(date, format: .relative(presentation: .named))")
  }
}

extension MCPSettings.Access {
  var title: LocalizedStringResource {
    switch self {
    case .off: "Off"
    case .read: "Read only"
    case .change: "Read and change"
    }
  }

  var summary: String {
    switch self {
    case .off:
      String(localized: "AI clients such as Claude Code, Codex and Cursor, and the lens command, can't reach Lens.")

    case .read:
      String(localized: "They can read captured traffic and rules.")

    case .change:
      String(localized: """
        They can read captured traffic, change rules, handle breakpoints and send requests. Captured traffic can \
        contain instructions written by others, so allow only agents you trust.
        """)
    }
  }
}
