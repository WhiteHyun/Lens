import AppFeature
import ComposableArchitecture
import LensCoreKit
import RulesFeature
import SwiftUI
import ToastUI
import WorkspaceChromeUI

struct RulesScreen: View {
  @Environment(AppState.self) private var appState

  var body: some View {
    let store = appState.appStore.scope(state: \.rules, action: \.rules)
    RulesPageView(store: store)
      .environment(appState.trafficMirror)
      .background { DeletionUndoSteps(appState.rulesUndo, isCovered: appState.isManagingSpaces) }
      .workspaceTopBar(title: String(localized: "Rules"), subtitle: store.subtitle)
  }
}
