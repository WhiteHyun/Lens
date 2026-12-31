import AccountSettingsFeature
import AppFeature
import CaptureSettingsFeature
import ComposableArchitecture
import GeneralSettingsFeature
import HTTPSSettingsFeature
import MCPSettingsFeature
import ProxyApplyFeature
import ProxyEngine
import SettingsUI
import WorkspaceChromeUI

extension AppState {
  func searchSettings() {
    guard !settingsKeyboard.isCovered() else { return }
    settingsKeyboard.focusSearch()
  }

  func settingsPageAppeared(_ page: SettingsTab) {
    switch page {
    case .general:
      appStore.send(.generalSettings(.preferencesChanged(UpdateCenter.shared.readPreferences())))

    case .capture:
      appStore.send(.captureSettings(.configurationLoaded(proxyConfiguration)))
      appStore.send(.captureSettings(.endpointChanged(advertisedProxyEndpoint)))
      appStore.send(.captureSettings(.helperStateChanged(helperState)))
      appStore.send(.captureSettings(.routeChanged(systemProxyRoute)))

    case .https:
      appStore.send(.httpsSettings(.mitmEnabledLoaded(proxyConfiguration.mitmEnabled)))
      appStore.send(.httpsSettings(.certificateTrustChanged(certificateTrust)))
      appStore.send(.httpsSettings(.simulatorTrustChanged(simulatorTrust)))

    case .devices:
      appStore.send(.httpsSettings(.endpointChanged(advertisedProxyEndpoint)))

    case .account:
      if profile == nil {
        Task { await refreshProfile() }
      }
      appStore.send(.accountSettings(.accountChanged(account)))
      appStore.send(.accountSettings(.syncChanged(spacesSync)))

    case .mcp:
      appStore.send(.mcpSettings(.serverStateChanged(mcpServerState())))

    case .privacy, .shortcuts:
      break
    }
  }
}
