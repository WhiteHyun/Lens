import AppKit
import ButtonsUI
import ComposableArchitecture
import SettingsUI
import SwiftUI
import WorkspaceChromeUI

public struct SettingsView<Page: View>: View {
  @Bindable var store: StoreOf<SettingsFeature>
  let page: (SettingsTab, SettingsDestination?) -> Page
  @Environment(PageKeyboard.self) private var keyboard: PageKeyboard?

  public init(
    store: StoreOf<SettingsFeature>,
    @ViewBuilder page: @escaping (SettingsTab, SettingsDestination?) -> Page,
  ) {
    self.store = store
    self.page = page
  }

  public var body: some View {
    HStack(spacing: 0) {
      VStack(alignment: .leading, spacing: 20) {
        SettingsSearch(store: store)
        SettingsPageList(store: store)
        Spacer()
      }
      .padding(20)
      .frame(width: SettingsPageList.sidebarWidth)
      .background(.bar)

      Divider()

      ZStack {
        SettingsPage(store: store, tab: store.selectedTab) {
          page(store.selectedTab, store.selectedDestination)
        }
        .id(store.selectedTab)
        .modifier(PageUnderResults(isCovered: store.isSearching))
        if store.isSearching {
          SettingsSearchResults(store: store)
        }
      }
    }
    .font(.system(size: 13))
    .frame(minWidth: 760, idealWidth: 840, minHeight: 560, idealHeight: 640)
    .background { WindowAccessor { keyboard?.window = $0 } }
    .onChange(of: store.listTurn, initial: true) { keyboard?.giveToList() }
    .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification), perform: windowCloses)
    #if DEBUG
      .onAppear {
        if
          ProcessInfo.processInfo.environment["LENS_FIGMA_CAPTURE"] == "1",
          let search = ProcessInfo.processInfo.environment["LENS_FIGMA_SETTINGS_SEARCH"] {
          store.searchText = search
        }
      }
    #endif
  }

  private func windowCloses(_ notification: Notification) {
    guard let window = notification.object as? NSWindow, window === keyboard?.window else { return }
    store.send(.windowClosed)
  }
}

private struct PageUnderResults: ViewModifier {
  let isCovered: Bool

  func body(content: Content) -> some View {
    content
      .opacity(isCovered ? 0 : 1)
      .allowsHitTesting(!isCovered)
      .disabled(isCovered)
      .accessibilityHidden(isCovered)
  }
}
