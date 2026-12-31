import AppFeature
import CollectionsFeature
import CommandBarFeature
import ComposableArchitecture
import DesignTokens
import LensDatabase
import LensFoundation
import LensPersistence
import ProxyEngine
import RequestWindowFeature
import SaveRequestFeature
import SQLiteData
import SwiftUI
import ToastUI
import TransactionDetailUI
import WorkspaceChromeUI

struct CollectionsScreen: View {
  @Environment(AppState.self) private var appState

  let importFile: () -> Void

  var body: some View {
    let store = appState.appStore
    CollectionsView(
      store: store.scope(state: \.collections, action: \.collections),
      showsEditor: store.collectionsRequest.editor != nil,
      requestInWindow: store.requestWindow.editor?.id,
      onShowWindow: { [appState] in appState.requestWindow?.show() },
      onShowCollection: { [appState] in appState.showCollection($0) },
      importFile: importFile,
      tabs: {
        RequestTabBar(
          store: store.scope(state: \.collectionsRequest, action: \.collectionsRequest),
          openInNewWindow: { store.send(.openTabInNewWindowButtonTapped($0)) },
        )
      },
    ) {
      RequestWindowView(
        store: store.scope(state: \.collectionsRequest, action: \.collectionsRequest),
        place: .collections(openInNewWindow: { store.send(.openInNewWindowButtonTapped) }),
        isInTeamSpace: appState.isTeamSpace(appState.activeSpaceId),
        saveAs: { editor in
          let collection = store.collections.library.requests.first { $0.id == editor.id }?.collectionId
          store.send(.collectionsRequest(.duplicate(editor.request, destination: collection ?? editor.saveLocationID)))
        },
        pathOfRequest: { store.collections.path(toRequest: $0) },
        hasResponse: { [appState] in appState.showsResponse(to: $0) },
      ) { lastSend in
        let tabs = Array(store.scope(\.collectionsRequest.tabs, action: \.collectionsRequest.tabs))
        let sender = tabs.first { $0.editor.lastSend?.transactionID == lastSend.transactionID }
        RequestWindowResponseView(lastSend: lastSend, requestTab: sender)
      } saveLocation: {
        SaveLocationChip(
          store: store.scope(state: \.saveRequest, action: \.saveRequest),
          destination: store.collectionsRequest.editor?.saveLocationID,
        ) { id in
          store.send(.collectionsRequest(.pickDestination(id)))
        }
      } showCollection: { [appState] id in
        appState.showCollection(id)
      }
      .background {
        if store.collectionsRequest.editor != nil {
          Color.lensBackgroundDefault
        }
      }
    }
    .requestSwitcher(store.scope(state: \.collectionsRequest, action: \.collectionsRequest)) { [appState] in
      appState.selectedSidebarSection == .collections && !appState.commandBarStore.isPresented
    }
    .background { DeletionUndoSteps(appState.collectionsUndo, isCovered: appState.isManagingSpaces) }
  }
}

struct CollectionsSidebarScreen<SpaceMenu: View>: View {
  @Environment(AppState.self) private var appState
  let importFile: () -> Void

  var spaceID: UUID?
  var isPaging = false
  @ViewBuilder let spaceMenu: () -> SpaceMenu
  @State private var preview: StoreOf<CollectionsFeature>?

  var body: some View {
    let store = appState.appStore
    let id = spaceID ?? appState.activeSpaceId
    let active = id == appState.activeSpaceId && id == store.collections.spaceId
    let access = appState.spaceAccess(for: id)
    let frozen = access != .unavailable && preview?.spaceId == id ? preview : nil
    let awaitingRows = isPaging && frozen != nil && store.collections.library.collections.isEmpty
    let outline = active && !awaitingRows ? store.scope(state: \.collections, action: \.collections) : frozen
    ZStack {
      if let outline {
        CollectionsSidebar(
          store: outline,
          acceptCapture: active && access.canPersistWorkspaceChanges && !isPaging
            ? { payload, folder in
              appState.saveCapturedRequests(payload, folder: folder)
            }
            : nil,
          activeRequestID: active && store.collectionsRequest.editor?.isEditingSavedRequest == true
            ? store.collectionsRequest.editor?.id
            : nil,
          requestBeingSent: active ? store.collectionsRequest.editor.flatMap { $0.isSending ? $0.id : nil } : nil,
          keepRequest: { store.send(.collectionsRequest(.keepRequest($0))) },
          importFile: importFile,
          searchBadge: { BreakpointWaitingBadge() },
          emptyAreaMenu: spaceMenu,
        )
        .environment(active && !awaitingRows ? appState.pageKeyboard : nil)
      }
    }
    .onChange(of: isPaging, initial: true) { _, paging in
      if !paging {
        preview = nil
      } else if active {
        var state = CollectionsFeature.State()
        state.spaceId = id
        state.access = store.collections.access
        state.library = .init(collections: store.collections.library.collections, requests: store.collections.library.requests)
        state.expandedCollectionIDs = store.collections.expandedCollectionIDs
        state.searchText = store.collections.searchText
        state.selection = store.collections.selection
        preview = Self.frozen(state)
      }
    }
    .task(id: isPaging && !active && access != .unavailable ? id : nil) {
      guard
        isPaging, !active, access != .unavailable, preview == nil,
        let database = appState.persistence?.database
      else { return }
      let library = try? await database.read { try CollectionsRequest(spaceId: id).sidebarPreview($0) }
      guard !Task.isCancelled, let library, appState.spaceAccess(for: id) != .unavailable else { return }
      var state = CollectionsFeature.State()
      state.spaceId = id
      state.access = access
      state.library = library
      @Dependency(\.defaultAppStorage) var defaults
      state.expandedCollectionIDs = CollectionsFeature.expandedIDs(spaceId: id, defaults: defaults)
      preview = Self.frozen(state)
    }
  }

  private static func frozen(_ state: CollectionsFeature.State) -> StoreOf<CollectionsFeature> {
    Store(initialState: state) { EmptyReducer<CollectionsFeature.State, CollectionsFeature.Action>() }
  }
}

extension AppState {
  fileprivate func saveCapturedRequests(_ drag: CapturedRequestDrag, folder: UUID) -> Bool {
    let space = drag.spaceID
    let store = appStore
    guard
      !drag.ids.isEmpty, drag.ids.contains(drag.id), Set(drag.ids).count == drag.ids.count,
      space == activeSpaceId, space == store.collections.spaceId,
      spaceAccess(for: space).canPersistWorkspaceChanges,
      let destination = store.collections.library.collections.first(where: { $0.id == folder })
    else { return false }
    Task { @MainActor [self] in
      var requests = [RepeatableRequest]()
      for id in drag.ids {
        guard
          activeSpaceId == space,
          let row = trafficMirror.transaction(byId: id), !row.isUninspectedTunnel,
          await trafficBodyLoader.load(row), trafficMirror.transaction(byId: id) === row
        else {
          ToastCenter.shared.show(String(localized: "This request is no longer captured"), kind: .failure)
          return
        }
        let source = RepeatableRequest(from: row)
        requests.append(RepeatableRequest(
          id: UUID(),
          source: .transaction,
          name: source.name,
          method: source.method,
          urlString: source.urlString,
          headers: source.headers,
          body: source.body,
        ))
      }
      guard activeSpaceId == space, let first = requests.first else { return }
      await store.send(.collections(.dropRequests(requests, folder: folder, space: space, undo: false))).finish()
      guard store.collections.completedDrop == first.id, space == activeSpaceId else { return }
      let copies = requests
      ToastCenter.shared.show(
        String(localized: "Saved to “\(destination.name)”"),
        topic: .savedToCollection,
        action: String(localized: "Undo"),
      ) { [weak self] in
        guard
          self?.activeSpaceId == space, !copies.contains(where: {
            store.collectionsRequest.tab(for: $0.id)?.editor.needsConfirmation == true ||
              (store.requestWindow.editor?.id == $0.id && store.requestWindow.editor?.needsConfirmation == true)
          })
        else {
          ToastCenter.shared.show(String(localized: "The saved requests have changed."), kind: .failure)
          return
        }
        store.send(.collections(.dropRequests(copies, folder: folder, space: space, undo: true)))
      }
    }
    return true
  }
}
