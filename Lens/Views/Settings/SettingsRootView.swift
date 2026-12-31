import AccountSettingsFeature
import AppFeature
import CaptureSettingsFeature
import CommandBarFeature
import ComposableArchitecture
import GeneralSettingsFeature
import HTTPSSettingsFeature
import MCPSettingsFeature
import SettingsFeature
import SettingsUI
import SwiftUI

struct SettingsRootView: View {
  @Environment(AppState.self) private var appState

  var body: some View {
    SettingsView(store: appState.appStore.scope(state: \.settings, action: \.settings)) { tab, _ in
      page(tab)
        .onAppear { appState.settingsPageAppeared(tab) }
    }
    .environment(appState.settingsKeyboard)
  }

  @ViewBuilder
  private func page(_ tab: SettingsTab) -> some View {
    switch tab {
    case .general: GeneralSettingsView(store: appState.appStore.scope(state: \.generalSettings, action: \.generalSettings))

    case .capture: CaptureSettingsView(store: appState.appStore.scope(state: \.captureSettings, action: \.captureSettings))

    case .https: HTTPSSettingsView(store: appState.appStore.scope(state: \.httpsSettings, action: \.httpsSettings))

    case .devices:
      DeviceConnectionSettingsView(store: appState.appStore.scope(state: \.httpsSettings, action: \.httpsSettings))

    case .account:
      AccountSettingsView(store: appState.appStore.scope(
        state: \.accountSettings,
        action: \.accountSettings,
      )) { userID, onAuthenticated in
        EmailReauthenticationSheet(expectedUserID: userID, onAuthenticated: onAuthenticated)
      } signIn: {
        SignInSheet(reason: .settings)
      }

    case .mcp: MCPSettingsView(store: appState.appStore.scope(state: \.mcpSettings, action: \.mcpSettings))

    case .privacy: PrivacySettingsView()

    case .shortcuts: ShortcutsSettingsView(commands: appState.commandRegistry.commands())
    }
  }
}
