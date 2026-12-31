import ButtonsUI
import ComposableArchitecture
import DesignTokens
import LensFoundation
import SearchFieldUI
import SettingsUI
import SwiftUI
import WorkspaceChromeUI

struct SettingsSearch: View {
  @Bindable var store: StoreOf<SettingsFeature>
  @Environment(PageKeyboard.self) private var keyboard: PageKeyboard?
  @FocusState private var isFocused: Bool

  var body: some View {
    LensSearchField(
      placeholder: "Search settings",
      text: $store.searchText,
      minWidth: 0,
      maxWidth: .infinity,
      identifier: "settings.search",
    )
    .focused($isFocused)
    .pageSearch(nil, focus: $isFocused)
    .onSubmit { store.send(.searchSubmitted) }
    .onExitCommand { store.send(.searchCancelled) }
    .onKeyPress(keys: [.upArrow, .downArrow], phases: [.down, .repeat], action: arrowPressed)
  }

  private func arrowPressed(_ press: KeyPress) -> KeyPress.Result {
    guard
      press.modifiers.isDisjoint(with: [.command, .option, .control, .shift]),
      keyboard?.isComposing != true
    else { return .ignored }
    if store.isSearching {
      store.send(.resultsMoved(press.key == .upArrow ? .up : .down))
      return .handled
    }
    return press.key == .downArrow && keyboard?.enterList() == true ? .handled : .ignored
  }
}

struct SettingsSearchResults: View {
  let store: StoreOf<SettingsFeature>

  var body: some View {
    let results = store.searchResults
    VStack(alignment: .leading, spacing: 20) {
      Text("Search results")
        .font(.title2.weight(.semibold))
      if results.isEmpty {
        ContentUnavailableView.search(text: store.searchText)
      } else {
        list(results)
      }
      Spacer(minLength: 0)
    }
    .padding(28)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .contentShape(Rectangle())
    .onContinuousHover(coordinateSpace: .global) { store.send(pointer: $0) }
  }

  private func list(_ results: [SettingsDestination]) -> some View {
    ScrollViewReader { scroller in
      ScrollView {
        VStack(spacing: 4) {
          ForEach(results) { result in
            SettingsResultRow(result: result, isSelected: result == store.selectedResult) { resultClicked(result) }
              .onPress { _ in store.send(.resultPressed(result)) }
              .onContinuousHover(coordinateSpace: .global) { store.send(pointer: $0, over: result) }
          }
        }
      }
      .onScrollGeometryChange(for: CGFloat.self, of: \.contentOffset.y) { _, _ in store.send(.resultsScrolled) }
      .onChange(of: store.selectedResult) { _, result in result.map { scroller.scrollTo($0) } }
      .onChange(of: results) { results.first.map { scroller.scrollTo($0) } }
    }
  }

  private func resultClicked(_ result: SettingsDestination) {
    SecondClickGuard.shared.start()
    store.send(.reveal(result))
  }
}

extension StoreOf<SettingsFeature> {
  fileprivate func send(pointer phase: HoverPhase, over result: SettingsDestination? = nil) {
    guard case let .active(location) = phase else { return }
    send(.pointerMoved(location, over: result))
  }
}

private struct SettingsResultRow: View {
  let result: SettingsDestination
  let isSelected: Bool
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      HStack {
        VStack(alignment: .leading, spacing: 5) {
          Text(result.title).fontWeight(.medium)
          Text("Settings › \(result.tab.title)")
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        Spacer()
        Image(systemName: "chevron.right")
          .foregroundStyle(.tertiary)
          .accessibilityHidden(true)
      }
      .padding(12)
      .background(
        isSelected ? Color.primary.opacity(0.08) : .clear,
        in: RoundedRectangle(cornerRadius: AppLayout.CornerRadius.lg, style: .continuous),
      )
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(isSelected ? .isSelected : [])
  }
}
