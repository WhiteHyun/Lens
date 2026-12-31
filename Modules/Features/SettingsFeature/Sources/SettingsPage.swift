import ButtonsUI
import ComposableArchitecture
import SettingsUI
import SwiftUI

struct SettingsPage<Content: View>: View {
  @MainActor
  private final class Place {
    var offset: CGFloat = 0
  }

  let store: StoreOf<SettingsFeature>
  let tab: SettingsTab
  let content: Content
  @State private var position: ScrollPosition
  @State private var place: Place = .init()

  init(store: StoreOf<SettingsFeature>, tab: SettingsTab, @ViewBuilder content: () -> Content) {
    self.store = store
    self.tab = tab
    self.content = content()
    _position = State(initialValue: ScrollPosition(y: store.offsets[tab] ?? 0))
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 24) {
        Text(tab.title)
          .font(.title2.weight(.semibold))
        content
          .buttonStyle(.lensQuiet)
      }
      .revealedSettingHighlight()
      .padding(28)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .environment(\.settingsDestination, store.selectedDestination)
    .environment(\.arrivingSetting, store.arrival?.setting)
    .scrollPosition($position)
    .onScrollGeometryChange(for: CGFloat.self, of: { max(0, $0.contentOffset.y + $0.contentInsets.top) }) {
      place.offset = $1
    }
    .onChange(of: store.arrival, initial: true) { arrive() }
    .onDisappear { store.send(.pageLeft(tab, offset: place.offset)) }
  }

  private func arrive() {
    switch store.arrival {
    case .top: position.scrollTo(edge: .top)
    case let .setting(destination): position.scrollTo(id: destination, anchor: .center)
    case nil: return
    }
    store.send(.pageArrived)
  }
}
