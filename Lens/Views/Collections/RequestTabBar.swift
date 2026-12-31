import AlertUI
import ButtonsUI
import CollectionsFeature
import ComposableArchitecture
import DesignTokens
import LensFoundation
import MotionUI
import RequestWindowFeature
import SwiftUI

struct RequestTabBar: View {
  @Bindable var store: StoreOf<RequestWindowFeature>
  let openInNewWindow: (UUID) -> Void

  @State private var renamingID: UUID?
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private var isOpen: Bool {
    store.tabs.count > 1 || (!store.tabs.isEmpty && store.activeTabID == nil) || renamingID != nil
  }

  var body: some View {
    let isOpen = isOpen
    UnfoldingLayout(fraction: isOpen ? 1 : 0) {
      HStack(spacing: AppLayout.Padding.sm) {
        RequestTabStrip(
          tabs: store.tabs.map(item),
          selection: store.activeTabID,
          renaming: renamingID,
          perform: perform,
        ) { tab in
          OutlineNameField(requestName: tab.title) { renamed(tab, to: $0) } onCancel: { renamingID = nil }
        }
        openRequests
      }
      .padding(.horizontal, AppLayout.Padding.lg)
    }
    .clipped()
    .disabled(!isOpen)
    .allowsHitTesting(isOpen)
    .accessibilityHidden(!isOpen)
    .animation(.lensToggle.unlessReduced(reduceMotion), value: isOpen)
    .onChange(of: store.activeTabID) {
      if renamingID != store.activeTabID {
        renamingID = nil
      }
    }
    .lensAlert($store.scope(state: \.alert, action: \.alert))
  }

  private var openRequests: some View {
    Menu {
      ForEach(store.tabs) { tab in
        Button { store.send(.selectTab(tab.id)) } label: {
          if tab.id == store.activeTabID {
            Label(tab.title, systemImage: "checkmark")
          } else {
            Text(tab.title)
          }
        }
      }
    } label: {
      Image(systemName: "chevron.down").accessibilityLabel("Open Requests")
    }
    .buttonStyle(.lensQuiet)
    .menuStyle(.button)
    .menuIndicator(.hidden)
    .fixedSize()
  }

  private func item(_ tab: RequestTab.State) -> RequestTabItem {
    RequestTabItem(
      id: tab.id,
      title: tab.title,
      isPreview: tab.isPreview,
      isEdited: tab.editor.needsConfirmation,
      isBusy: store.state.isTabBusy(tab.id),
      isSaving: store.state.isTabSaving(tab.id),
      canRename: canRename(tab),
    )
  }

  private func canRename(_ tab: RequestTab.State) -> Bool {
    !tab.editor.isSaving && (!tab.editor.isEditingSavedRequest || store.access.canPersistWorkspaceChanges)
  }

  private func perform(_ command: RequestTabCommand, on id: UUID) {
    switch command {
    case .select: store.send(.selectTab(id))
    case .keepOpen: keep(id)
    case .rename: renameChosen(id)
    case .openInNewWindow: openInNewWindow(id)
    case .close: store.send(.closeTabButtonTapped(id))
    case .closeOthers: store.send(.closeOtherTabsButtonTapped(id))
    case .closeToTheRight: store.send(.closeTabsToTheRightButtonTapped(id))
    case let .move(place): store.send(.tabMoved(id, to: place))
    }
  }

  private func keep(_ id: UUID) {
    guard let tab = store.tabs[id: id] else { return }
    store.send(.keepRequest(tab.editor.id))
  }

  private func renameChosen(_ id: UUID) {
    store.send(.selectTab(id))
    keep(id)
    if let tab = store.tabs[id: id], store.activeTabID == id, canRename(tab) {
      renamingID = id
    }
  }

  private func renamed(_ tab: RequestTabItem, to name: String) {
    if renamingID == tab.id {
      renamingID = nil
    }
    if store.tabs[id: tab.id] != nil, name != tab.title {
      store.send(.tabs(.element(id: tab.id, action: .editor(.tabNameCommitted(name)))))
    }
  }
}

private nonisolated struct UnfoldingLayout: Layout {
  var fraction: CGFloat

  var animatableData: CGFloat {
    get { fraction }
    set { fraction = newValue }
  }

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
    let size = subviews.first?.sizeThatFits(proposal) ?? .zero
    return CGSize(width: size.width, height: size.height * fraction)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
    subviews.first?.place(
      at: CGPoint(x: bounds.minX, y: bounds.maxY),
      anchor: .bottomLeading,
      proposal: ProposedViewSize(width: bounds.width, height: proposal.height),
    )
  }
}
