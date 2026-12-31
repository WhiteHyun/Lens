import ButtonsUI
import ComposableArchitecture
import DesignTokens
import FilterToggleUI
import SearchFieldUI
import SwiftUI
import ThemeUI
import TooltipUI
import WorkspaceChromeUI

public struct SessionsView: View {
  @Bindable var store: StoreOf<SessionsFeature>
  @Environment(ThemeManager.self) private var theme: ThemeManager?
  @Environment(\.lensThemePalette) private var palette
  @State private var isCompact = false
  @State private var showsImport = false

  private nonisolated static let compactWidth: CGFloat = 560

  public init(store: StoreOf<SessionsFeature>) {
    self.store = store
  }

  public var body: some View {
    let runs = store.state.visibleRuns
    VStack(spacing: 0) {
      toolbar
      Divider()
      if runs.isEmpty {
        emptyState
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        SessionsList(store: store, runs: runs, isCompact: isCompact)
      }
    }
    .onGeometryChange(for: Bool.self) { $0.size.width < Self.compactWidth } action: { isCompact = $0 }
    .onAppear { store.send(.listAppeared) }
    .task(id: store.isImporting) { await importChanged() }
  }

  private func importChanged() async {
    if store.isImporting {
      try? await Task.sleep(for: WorkFeedback.patience)
      guard !Task.isCancelled else { return }
    }
    showsImport = store.isImporting
  }

  private var toolbar: some View {
    PageToolbarLayout(spacing: AppLayout.Padding.sm, rowSpacing: AppLayout.Padding.xs) {
      LensSearchField(placeholder: "Search name, tag or host", text: $store.searchText, idealWidth: 180, maxWidth: .infinity)
        .pageSearch(.sessions, text: $store.searchText)
      filters
      HStack(spacing: AppLayout.Padding.sm) {
        if !isCompact {
          saveCaptureButton
            .buttonStyle(.lensQuiet)
        }
        moreMenu
      }
      .fixedSize()
    }
    .padding(.horizontal, AppLayout.Padding.sm)
    .padding(.vertical, AppLayout.Padding.xs)
  }

  private var filters: some View {
    HStack(spacing: AppLayout.Padding.sm) {
      HStack(spacing: AppLayout.Padding.xs) {
        ForEach(SessionFilter.allCases, id: \.self) { filter in
          FilterToggleButton(
            label: filter.label,
            identifier: filter.rawValue,
            isSelected: store.filter == filter,
            color: theme?.palette.fillAccent ?? palette.fillAccent,
            isMonospaced: false,
          ) {
            store.filter = filter
          }
        }
      }
      if store.filter == .archived {
        Picker("Show archived sessions", selection: $store.showsAllArchivedSpaces) {
          Text("This Space").tag(false)
          Text("All Spaces").tag(true)
        }
        .labelsHidden()
        .controlSize(.small)
      }
    }
    .fixedSize()
  }

  private var saveCaptureButton: some View {
    Button("Save Current Capture", systemImage: "square.and.arrow.down") { store.send(.saveCaptureButtonTapped) }
      .disabled(!store.hasLiveCapture || !store.keepsSessions)
      .lensTooltip(saveCaptureTooltip)
  }

  private var saveCaptureTooltip: LocalizedStringResource {
    guard store.keepsSessions else { return "Team Spaces don’t keep sessions" }
    return store.hasLiveCapture
      ? "Save the current capture as a session"
      : "Capture traffic before saving a session"
  }

  private var moreMenu: some View {
    Menu {
      if isCompact {
        Button("Save Current Capture") { store.send(.saveCaptureButtonTapped) }
          .disabled(!store.hasLiveCapture || !store.keepsSessions)
      }
      Button(importTitle) { store.send(.importButtonTapped) }
        .disabled(!store.canImport || store.isImporting)
    } label: {
      Image(systemName: "ellipsis")
        .font(.system(size: AppLayout.IconSize.sm, weight: .medium))
        .foregroundStyle(.secondary)
        .opacity(showsImport ? 0 : 1)
        .frame(width: 28, height: 28)
        .contentShape(Rectangle())
        .hoverHighlight()
    }
    .menuStyle(.button)
    .buttonStyle(.plain)
    .menuIndicator(.hidden)
    .fixedSize()
    .overlay { importSpinner }
    .lensTooltip("More")
    .accessibilityLabel("More")
    .accessibilityValue(showsImport ? Text("Importing…") : Text(verbatim: ""))
    .accessibilityIdentifier("sessions-more")
  }

  @ViewBuilder
  private var importSpinner: some View {
    if showsImport {
      ProgressView()
        .controlSize(.small)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
  }

  private var importTitle: LocalizedStringKey {
    store.isImporting ? "Importing…" : "Import HAR…"
  }

  private var emptyState: some View {
    ContentUnavailableView {
      Label(emptyTitle, systemImage: store.filter == .archived ? "archivebox" : "clock.arrow.circlepath")
    } description: {
      Text(emptyDescription)
    } actions: {
      emptyActions
    }
  }

  @ViewBuilder
  private var emptyActions: some View {
    if !store.searchText.isEmpty {
      Button("Clear Search", action: clearSearchButtonTapped)
        .buttonStyle(.lensQuiet)
    } else if store.filter != .all {
      Button("Show All Sessions", action: showAllButtonTapped)
        .buttonStyle(.lensQuiet)
    } else {
      ViewThatFits(in: .horizontal) {
        HStack(spacing: AppLayout.Padding.sm) { firstSessionButtons }
        VStack(spacing: AppLayout.Padding.sm) { firstSessionButtons }
      }
    }
  }

  private func clearSearchButtonTapped() {
    SecondClickGuard.shared.start()
    store.searchText = ""
  }

  private func showAllButtonTapped() {
    SecondClickGuard.shared.start()
    store.filter = .all
  }

  @ViewBuilder
  private var firstSessionButtons: some View {
    if store.hasLiveCapture {
      saveCaptureButton
        .buttonStyle(.lensPrimary)
    } else {
      Button("Go to Traffic") { store.send(.goToTrafficButtonTapped) }
        .buttonStyle(.lensPrimary)
    }
    if store.canImport {
      Button { store.send(.importButtonTapped) } label: {
        WorkLabel("Import HAR…", working: "Importing…", phase: showsImport ? .working : .idle)
      }
      .buttonStyle(.lensQuiet)
      .disabled(store.isImporting)
    }
  }

  private var emptyTitle: LocalizedStringKey {
    if !store.searchText.isEmpty {
      return "No Matching Sessions"
    }
    return switch store.filter {
    case .all: "No Saved Sessions"
    case .pinned: "No Pinned Sessions"
    case .archived: "No Archived Sessions"
    }
  }

  private var emptyDescription: LocalizedStringKey {
    if !store.searchText.isEmpty {
      return "No sessions match \"\(store.searchText)\"."
    }
    return switch store.filter {
    case .all where !store.keepsSessions:
      "Team Spaces don’t keep sessions. Save and import them in a personal Space."

    case .all:
      store.hasLiveCapture
        ? "Save the current capture, or record a session, to reopen it later."
        : "Start in Traffic to capture requests, then save or record a session to reopen it here."

    case .pinned: "Pin a session to keep it here."

    case .archived: "Archived sessions are kept for 30 days, then removed."
    }
  }
}
