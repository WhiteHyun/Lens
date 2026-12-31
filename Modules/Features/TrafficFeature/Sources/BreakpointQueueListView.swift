import AppKit
import BreakpointInterceptUI
import BreakpointQueueClient
import BreakpointQueueFeature
import ButtonsUI
import ComposableArchitecture
import DesignTokens
import MethodBadgeUI
import MotionUI
import ProxyEngine
import SwiftUI
import WorkspaceChromeUI

public struct BreakpointQueueListView: View {
  let store: StoreOf<BreakpointQueueFeature>
  let interceptions: [BreakpointInterception]

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @FocusState private var isFocused: Bool

  public init(store: StoreOf<BreakpointQueueFeature>, interceptions: [BreakpointInterception]) {
    self.store = store
    self.interceptions = interceptions
  }

  private var visibleInterceptions: [BreakpointInterception] {
    store.state.listed(interceptions)
  }

  public var body: some View {
    let visible = visibleInterceptions
    VStack(spacing: 0) {
      columnHeader
      Divider()
      queueList(visible)
        .overlay {
          if visible.isEmpty, !interceptions.isEmpty {
            emptySearchState
          }
        }
    }
    .onAppear {
      reconcileSelection()
      isFocused = true
    }
    .onChange(of: interceptions.map(\.id)) { _, _ in
      reconcileSelection(animation: .lensToggle.unlessReduced(reduceMotion))
    }
    .onChange(of: store.searchText) { _, _ in reconcileSelection() }
    .onChange(of: store.selectedInterceptionId) { Task { selectionMoved() } }
    .accessibilityLabel("Breakpoint queue")
  }

  private var columnHeader: some View {
    HStack(spacing: 12) {
      Text("Method · Path").frame(maxWidth: .infinity, alignment: .leading)
      Text("Host").frame(width: TrafficColumnLayout.host, alignment: .leading)
      Text("Phase").frame(width: TrafficColumnLayout.status, alignment: .leading)
      Text("Waiting").frame(width: TrafficColumnLayout.time, alignment: .trailing)
    }
    .font(.appCaption.weight(.medium))
    .foregroundStyle(.tertiary)
    .padding(.horizontal, AppLayout.Padding.md)
    .padding(.vertical, AppLayout.Padding.sm)
  }

  private func queueList(_ visible: [BreakpointInterception]) -> some View {
    ScrollViewReader { proxy in
      ScrollView {
        LazyVStack(spacing: 0) {
          ForEach(visible) { interception in
            queueRow(interception)
              .geometryGroup()
              .transition(.opacity)
          }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .animation(.lensToggle.unlessReduced(reduceMotion), value: interceptions.map(\.id))
      }
      .onChange(of: store.selectedInterceptionId) { _, id in
        if let id {
          proxy.scrollTo(id)
        }
      }
    }
    .clearsDock()
    .focusable()
    .holdsKeyboard($isFocused)
    .pageList(.allTraffic, focus: $isFocused) { listEntered() }
    .focusEffectDisabled()
    .onKeyPress(keys: [.upArrow, .downArrow]) { keyPress in
      moveSelection(keyPress.key == .upArrow ? -1 : 1)
      return .handled
    }
    .onDeleteCommand(perform: deletePressed)
  }

  private func queueRow(_ interception: BreakpointInterception) -> some View {
    let isSelected = store.selectedInterceptionId == interception.id
    return HStack(spacing: 12) {
      MethodBadge(method: interception.method)
        .frame(width: TrafficColumnLayout.method, alignment: .leading)

      Text(path(for: interception))
        .font(.appBody)
        .lineLimit(1)
        .truncationMode(.middle)
        .frame(maxWidth: .infinity, alignment: .leading)

      Text(host(for: interception))
        .font(.appCaption)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .frame(width: TrafficColumnLayout.host, alignment: .leading)

      Text(interception.phase == .request ? "Request" : "Response")
        .font(.appCaption.weight(.medium))
        .foregroundStyle(.orange)
        .frame(width: TrafficColumnLayout.status, alignment: .leading)

      BreakpointWaitingLabel(since: interception.createdAt)
        .frame(width: TrafficColumnLayout.time, alignment: .trailing)
    }
    .padding(.horizontal, AppLayout.Padding.md)
    .padding(.vertical, 5)
    .frame(maxWidth: .infinity, alignment: .leading)
    .contentShape(Rectangle())
    .background(isSelected ? Color.accentColor.opacity(isFocused ? 0.18 : 0.1) : Color.clear)
    .overlay(alignment: .bottom) { Divider().allowsHitTesting(false) }
    .onPress { _ in rowPressed(interception) }
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(isSelected ? .isSelected : [])
    .accessibilityAction {
      store.send(.rowSelected(interception.id, visibleIds: visibleInterceptions.map(\.id)))
    }
  }

  private var emptySearchState: some View {
    ContentUnavailableView {
      Label("No Matching Interceptions", systemImage: "magnifyingglass")
    } description: {
      Text("Try a different queue search.")
    } actions: {
      Button("Clear Search") {
        store.send(.binding(.set(\.searchText, "")))
      }
      .buttonStyle(.lensQuiet)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .accessibilityIdentifier("emptyBreakpointQueueSearch")
  }

  private func reconcileSelection(animation: Animation? = nil) {
    store.send(
      .interceptionsChanged(activeIds: interceptions.map(\.id), visibleIds: visibleInterceptions.map(\.id)),
      animation: animation,
    )
  }

  private func rowPressed(_ interception: BreakpointInterception) {
    isFocused = true
    store.send(.rowSelected(interception.id, visibleIds: visibleInterceptions.map(\.id)))
  }

  private func selectionMoved() {
    if let window = NSApp.keyWindow, window.firstResponder === window {
      isFocused = true
    }
  }

  private func deletePressed() {
    guard let id = store.selectedInterceptionId, NSApp.currentEvent?.isHeldKey != true else { return }
    store.send(
      .answered(
        [BreakpointAnswer(id: id, kind: .drop)],
        activeIds: interceptions.map(\.id),
        visibleIds: visibleInterceptions.map(\.id),
      ),
      animation: .lensToggle.unlessReduced(reduceMotion),
    )
  }

  private func listEntered() {
    if store.selectedInterceptionId == nil {
      moveSelection(1)
    }
  }

  private func moveSelection(_ offset: Int) {
    let ids = visibleInterceptions.map(\.id)
    guard !ids.isEmpty else { return }
    guard let currentIndex = store.selectedInterceptionId.flatMap(ids.firstIndex(of:)) else {
      if let fallback = offset < 0 ? ids.last : ids.first {
        store.send(.rowSelected(fallback, visibleIds: ids))
      }
      return
    }
    let nextIndex = min(max(currentIndex + offset, 0), ids.count - 1)
    store.send(.rowSelected(ids[nextIndex], visibleIds: ids))
  }

  private func path(for interception: BreakpointInterception) -> String {
    guard let url = URL(string: interception.url) else { return interception.url }
    let path = url.path.isEmpty ? "/" : url.path
    return path + (url.query.map { "?\($0)" } ?? "")
  }

  private func host(for interception: BreakpointInterception) -> String {
    interception.host.isEmpty ? "—" : interception.host
  }
}
