import AlertUI
import ComposableArchitecture
import EnvironmentsFeature
import LensFoundation
import SwiftUI

public enum RequestEditorPlace {
  case window
  case collections(openInNewWindow: () -> Void)

  var isWindow: Bool {
    if case .window = self {
      true
    } else {
      false
    }
  }

  var openInNewWindow: (() -> Void)? {
    if case let .collections(openInNewWindow) = self {
      openInNewWindow
    } else {
      nil
    }
  }
}

public struct RequestWindowView<Response: View, SaveLocation: View>: View {
  @Bindable var store: StoreOf<RequestWindowFeature>
  let place: RequestEditorPlace
  let isInTeamSpace: Bool
  let response: (RequestEditor.LastSend) -> Response
  let hasResponse: (UUID) -> Bool
  let saveLocation: () -> SaveLocation
  let showCollection: (UUID) -> Void
  let saveAs: ((RequestEditor.State) -> Void)?
  let pathOfRequest: (UUID) -> CollectionPath?

  public init(
    store: StoreOf<RequestWindowFeature>,
    place: RequestEditorPlace = .window,
    isInTeamSpace: Bool = false,
    saveAs: ((RequestEditor.State) -> Void)? = nil,
    pathOfRequest: @escaping (_ requestID: UUID) -> CollectionPath? = { _ in nil },
    hasResponse: @escaping (_ transactionID: UUID) -> Bool = { _ in false },
    @ViewBuilder response: @escaping (RequestEditor.LastSend) -> Response,
    @ViewBuilder saveLocation: @escaping () -> SaveLocation,
    showCollection: @escaping (UUID) -> Void = { _ in },
  ) {
    self.store = store
    self.place = place
    self.isInTeamSpace = isInTeamSpace
    self.saveAs = saveAs
    self.pathOfRequest = pathOfRequest
    self.response = response
    self.hasResponse = hasResponse
    self.saveLocation = saveLocation
    self.showCollection = showCollection
  }

  public var body: some View {
    ZStack {
      if place.isWindow {
        editor(store.scope(state: \.editor, action: \.editor))
      } else {
        tabEditors
      }
    }
    .task(id: store.variables.spaceId) { await store.send(.variables(.task)).finish() }
    .environmentMenu(store.scope(state: \.environments, action: \.environments))
  }

  private var tabEditors: some View {
    let minimum = store.activeTabID == nil ? nil : RequestEditorView<Response, SaveLocation>.minimumSize
    return KeptRequestEditors(kept: store.switcherIDs, shown: store.activeTabID) { id in
      let tab = Array(store.scope(\.tabs, action: \.tabs)).first { $0.id == id }
      editor(tab?.scope(state: \.editor, action: \.editor), of: tab)
    }
    .frame(minWidth: minimum?.width, minHeight: minimum?.height)
  }

  @ViewBuilder
  private func editor(_ editorStore: StoreOf<RequestEditor>?, of tab: StoreOf<RequestTab>? = nil) -> some View {
    if let editorStore {
      RequestEditorView(
        store: editorStore,
        variables: store.scope(state: \.variables, action: \.variables),
        environments: store.scope(state: \.environments, action: \.environments),
        place: place,
        isInTeamSpace: isInTeamSpace,
        close: { store.send(.closeButtonTapped) },
        saveAs: saveAs,
        pathOfRequest: pathOfRequest,
        keepOpen: tab?.isPreview == true ? { store.send(.keepRequest(editorStore.id)) } : nil,
        response: response,
        shownSend: tab?.history.selected?.result ?? editorStore.lastSend,
        hasResponse: hasResponse,
        saveLocation: saveLocation,
        showCollection: showCollection,
      )
      .id(tab?.id ?? editorStore.id)
      .lensAlert(
        isPresented: Binding(
          get: { store.pendingChange != nil && !store.isAwaitingSaveRequest && tab?.id == store.activeTabID },
          set: { _ in },
        ),
        title: "Save Request Changes?",
        message: { "Your edits to this request haven't been saved." },
        actions: {
          var actions = [
            AlertAction(title: "Cancel", role: .secondary, shortcut: .cancel) {
              store.send(.unsavedChoiceMade(.cancel))
            },
            AlertAction(title: "Discard", role: .destructive) { store.send(.unsavedChoiceMade(.discard)) },
          ]
          if
            store.access.canPersistWorkspaceChanges,
            editorStore.isEditingSavedRequest ? editorStore.canSaveChanges : editorStore.canSubmit {
            actions
              .append(AlertAction(title: "Save", role: .primary, shortcut: .return) { store.send(.unsavedChoiceMade(.save)) })
          }
          return actions
        },
      )
    }
  }
}
