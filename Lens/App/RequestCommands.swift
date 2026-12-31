import AppFeature
import ComposableArchitecture
import LensFoundation
import RequestWindowFeature
import SwiftUI
import TrafficFeature

struct RequestCommands: Commands {
  let appState: AppState
  @Environment(\.openWindow) private var openWindow
  @FocusedValue(\.isWorkspaceSidebarCollapsed) private var isSidebarCollapsed

  var body: some Commands {
    CommandMenu("Request") {
      selectedRequestItems
      Divider()
      openRequestItems
    }
  }

  @ViewBuilder
  private var selectedRequestItems: some View {
    let transaction = isSidebarCollapsed == nil ? nil : appState.transactionInSight

    Button(catalogText(appState.appStore.traffic.repeatItem.title)) {
      appState.repeatMenuItemSelected()
    }
    .keyboardShortcut("r", modifiers: .command)
    .disabled(!appState.canRepeatSelectedTransaction)

    Button("Edit and Repeat…") {
      appState.editAndRepeatSelectedTransaction()
    }
    .keyboardShortcut("e", modifiers: .command)
    .disabled(appState.repeatableTransaction == nil)

    Button("Open in Collections") {
      appState.openInCollectionsCommandChosen()
    }
    .disabled(transaction.map(appState.canOpenInCollections) != true)

    Button("Save to Collection") {
      appState.saveToCollectionCommandChosen()
    }
    .disabled(transaction == nil || !appState.canSaveToCollection)

    Divider()

    Button("Copy URL") { appState.copyURLCommandChosen() }
      .disabled(transaction == nil)
    Button("Copy as cURL") { appState.copyCURLCommandChosen() }
      .disabled(transaction == nil)
  }

  @ViewBuilder
  private var openRequestItems: some View {
    Button("Previous Request") { stepRequest(-1) }
      .keyboardShortcut("[", modifiers: [.command, .shift])
      .disabled(!canStepRequest)
    Button("Next Request") { stepRequest(1) }
      .keyboardShortcut("]", modifiers: [.command, .shift])
      .disabled(!canStepRequest)
    Button("Reopen Closed Request") {
      if !appState.reopenClosedRequest() {
        openWindow(id: "lens-main")
      }
    }
    .keyboardShortcut("t", modifiers: [.command, .shift])
    .disabled(appState.appStore.collectionsRequest.nextClosedRequestID == nil)
  }

  private var canStepRequest: Bool {
    isSidebarCollapsed != nil && appState.selectedSidebarSection == .collections
      && appState.appStore.collectionsRequest.tab(steppedBy: 1) != nil
  }

  private func stepRequest(_ delta: Int) {
    guard canStepRequest, let id = appState.appStore.collectionsRequest.tab(steppedBy: delta) else { return }
    appState.appStore.send(.collectionsRequest(.selectTab(id)))
  }
}
