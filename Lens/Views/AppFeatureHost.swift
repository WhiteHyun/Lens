import AlertUI
import AppFeature
import CollectionsFeature
import ComposableArchitecture
import LensCoreKit
import LensFoundation
import ProxyEngine
import RequestWindowFeature
import RulesFeature
import SaveRequestFeature
import SessionsFeature
import SwiftUI
import ToastUI

struct AppFeatureHost: ViewModifier {
  @Bindable var store: StoreOf<AppFeature>
  @Environment(AppState.self) private var appState

  func body(content: Content) -> some View {
    content
      .onAppear { store.send(.windowAppeared) }
      .onChange(of: appState.spaceAccess(for: appState.activeSpaceId), initial: true) { _, access in
        store.send(.workspaceAccessChanged(access))
      }
      .onChange(of: appState.activeSpaceId, initial: true) { _, space in
        appState.rulesUndo.scopeChanged(to: space)
        appState.collectionsUndo.scopeChanged(to: space)
        appState.sessionsUndo.scopeChanged(to: space)
      }
      .task {
        await store.send(.rules(.task)).finish()
      }
      .task(id: store.sessions.spaceId) {
        await store.send(.sessions(.task)).finish()
      }
      .onChange(of: sessionSpaces, initial: true) { _, spaces in
        store.send(.sessions(.spacesChanged(spaces)))
      }
      .onChange(of: appState.trafficMirror.isEmpty, initial: true) { _, isEmpty in
        store.send(.sessions(.liveCaptureChanged(!isEmpty)))
      }
      .task(id: store.saveRequest.spaceId) {
        await store.send(.saveRequest(.task)).finish()
      }
      .onChange(of: store.saveRequest.lastSaved) { _, saved in
        if let saved {
          savedToCollection(saved)
        }
      }
      .task(id: followedLibrary) {
        guard followedLibrary != nil else { return }
        await store.send(.collections(.task)).finish()
      }
      .lensAlert($store.scope(state: \.collections.alert, action: \.collections.alert))
      .onChange(of: store.collectionsPageRequest) {
        appState.selectedSidebarSection = .collections
      }
      .lensAlert($store.scope(state: \.saveRequest.alert, action: \.saveRequest.alert))
      .lensAlert($store.scope(state: \.rules.exitQuestion, action: \.rules.exitQuestion))
  }

  private func savedToCollection(_ saved: SaveRequestFeature.Saved) {
    ToastCenter.shared.show(
      String(localized: "Saved to “\(saved.collectionName)”"),
      topic: .savedToCollection,
      action: String(localized: "Change"),
    ) { [appState] in
      appState.revealSavedRequest(saved.requestID)
    }
  }

  private var followedLibrary: UUID? {
    let isShown = appState.workspace.mode == .collections
      || store.requestWindow.editor?.isEditingSavedRequest == true
    return isShown ? store.collections.spaceId : nil
  }

  private var sessionSpaces: [UUID: SessionSpace] {
    Dictionary(uniqueKeysWithValues: appState.spaces.map { space in
      let session = SessionSpace(
        name: space.name,
        access: appState.spaceAccess(for: space.id),
        keepsSessions: !appState.isTeamSpace(space.id),
      )
      return (space.id, session)
    })
  }
}
