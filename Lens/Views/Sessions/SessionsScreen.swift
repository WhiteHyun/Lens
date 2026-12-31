import AppFeature
import AppKit
import ButtonsUI
import ComposableArchitecture
import DesignTokens
import LensDatabase
import MotionUI
import ProxyEngine
import SessionsFeature
import SwiftUI
import ThemeUI
import ToastUI
import TooltipUI
import TrafficFeature
import TransactionDetailUI
import WorkspaceChromeUI

struct SessionsScreen: View {
  @Environment(AppState.self) private var appState

  @State private var now: Date = .init()

  var body: some View {
    let store = appState.appStore.scope(state: \.sessions, action: \.sessions)
    Group {
      if let run = openedRun {
        SessionSnapshotView(
          run: run,
          store: store,
          transactions: appState.captureRunLibrary.snapshotTransactions,
          reading: appState.captureRunLibrary.reading,
        )
        .workspaceTopBar(title: run.name, subtitle: subtitle(of: run))
      } else {
        SessionsView(store: store)
          .workspaceTopBar(title: String(localized: "Sessions"), subtitle: listSubtitle)
      }
    }
    .followsDays($now)
    .sessionDialogs(store: store)
    .background { DeletionUndoSteps(appState.sessionsUndo, isCovered: appState.isManagingSpaces) }
  }

  private var openedRun: CaptureRunSummary? {
    guard let run = appState.captureRunLibrary.openedRun else { return nil }
    return appState.appStore.sessions.run(run.id) ?? run
  }

  private func subtitle(of run: CaptureRunSummary) -> String {
    let transactions = appState.captureRunLibrary.snapshotTransactions
    let connections = transactions.count { $0.isUninspectedTunnel }
    let parts = [
      String(localized: "Saved session"),
      SessionFormat.savedLabel(run.savedAt, now: now),
      SessionFormat.countLabel(requests: transactions.count - connections, connections: connections),
      run.environment ?? "",
    ]
    return parts.filter { !$0.isEmpty }.joined(separator: " · ")
  }

  private var listSubtitle: String {
    let count = appState.appStore.sessions.visibleRuns.count
    return count == 1 ? String(localized: "1 session") : String(localized: "\(count) sessions")
  }
}

private struct SessionSnapshotView: View {
  let run: CaptureRunSummary
  let store: StoreOf<SessionsFeature>
  let transactions: [HttpTransaction]
  let reading: SessionReading

  @Environment(AppState.self) private var appState
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  @State private var selection: Set<UUID> = []

  @State private var devices: TrafficClientRoster?

  @AppStorage(TrafficPreferenceKey.showsUninspectedConnections) private var showsUninspectedConnections = false
  @AppStorage(TrafficColumns.storageKey) private var columns: TrafficColumns = .default
  @AppStorage(TrafficListAppearance.alternatesRowsKey) private var alternatesRows = true

  @State private var ordered: [HttpTransaction] = []
  @State private var requests: [HttpTransaction] = []
  @State private var headerInsets: EdgeInsets = .init()
  @State private var widthStep = Int.max / 16
  @FocusState private var isListFocused: Bool

  private nonisolated static let rowInset: CGFloat = 4
  private nonisolated static let widthOfStep: CGFloat = 8

  private var usesCompactColumns: Bool {
    CGFloat(widthStep) * Self.widthOfStep < columns.compactBelow(showsDevice: devices != nil)
  }

  var body: some View {
    let uninspectedCount = ordered.count - requests.count
    VStack(spacing: 0) {
      SessionToolbar(store: store, run: run, rules: appState.captureRunLibrary.openedRunRules, reading: reading)
      Divider()
      TrafficColumnHeader(
        compact: usesCompactColumns,
        showsDevice: devices != nil,
        columns: $columns,
        sort: reading.sort,
        onSort: { reading.sort = $0 },
      ) { filteredCount }
        .padding(headerInsets)
      Divider()
      if uninspectedCount > 0 {
        UninspectedConnectionsBar(
          summary: showsUninspectedConnections ? .shown(count: uninspectedCount) : .folded(count: uninspectedCount)
        ) {
          toggleUninspectedConnections()
        }
      }
      if transactions.isEmpty {
        ContentUnavailableView {
          Label("Empty Session", systemImage: "clock.arrow.circlepath")
        } description: {
          Text("This saved session has no requests.")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else if ordered.isEmpty || listed.isEmpty && transactions.contains(where: { !$0.isUninspectedTunnel }) {
        ContentUnavailableView {
          Label("No Matching Results", systemImage: "magnifyingglass")
        } description: {
          Text("Try adjusting your search or filters.")
        } actions: {
          Button("Clear Filters", action: clearFiltersButtonTapped)
            .buttonStyle(.lensQuiet)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clearsDock()
      } else if listed.isEmpty {
        ContentUnavailableView {
          Label("No Inspected Requests", systemImage: "lock")
        } description: {
          Text("This session holds only connections Lens did not inspect.")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clearsDock()
      } else {
        GeometryReader { area in
          list(listed, in: area.frame(in: .global))
        }
      }
    }
    .frame(minWidth: 0, maxWidth: .infinity)
    .onGeometryChange(for: Int.self) { Int($0.size.width / Self.widthOfStep) } action: { widthStep = $0 }
    .onAppear {
      countDevices()
      restoreSelection()
    }
    .onChange(of: run.id) { countDevices() }
    .onChange(of: transactions.count) { countDevices() }
    .onChange(of: reading.sort) { order() }
    .onChange(of: reading.filter) { rowsChanged(from: listed) }
    .onChange(of: selection) { _, new in
      reading.hasSeveralSelected = new.count > 1
      if let id = new.first, new.count == 1 {
        appState.captureRunLibrary.hydrate(transactionId: id)
        if id != appState.appStore.traffic.selectedTransactionId {
          appState.appStore.send(.traffic(.selectionChanged(id)))
        }
      } else if new.isEmpty, appState.appStore.traffic.selectedTransactionId != nil {
        appState.appStore.send(.traffic(.selectionChanged(nil)), animation: DetailPresentation.dockSpring)
      }
    }
    .onChange(of: appState.appStore.traffic.selectedTransactionId) { _, id in
      if let id {
        appState.captureRunLibrary.hydrate(transactionId: id)
        bringIntoList(id)
        if !selection.contains(id) {
          selection = [id]
        }
      } else if !selection.isEmpty {
        selection = []
      }
    }
  }

  private func restoreSelection() {
    if let id = appState.appStore.traffic.selectedTransactionId, transactions.contains(where: { $0.id == id }) {
      selection = [id]
    }
  }

  private var openedID: UUID? {
    let traffic = appState.appStore.traffic
    return traffic.isDockOpen ? traffic.selectedTransactionId : nil
  }

  private func rowClicked(_ id: UUID) {
    guard
      openedID == nil, id == appState.appStore.traffic.selectedTransactionId,
      NSEvent.modifierFlags.isDisjoint(with: [.command, .shift])
    else { return }
    appState.appStore.send(.traffic(.selectionChanged(id)))
  }

  private var listed: [HttpTransaction] {
    showsUninspectedConnections ? ordered : requests
  }

  @ViewBuilder
  private var filteredCount: some View {
    let total = showsUninspectedConnections ? transactions.count : transactions.count { !$0.isUninspectedTunnel }
    if reading.filter != TrafficFilter(), listed.count < total {
      Text(verbatim: "· \(String(localized: "\(String(listed.count)) / \(String(total)) requests"))")
        .lineLimit(1)
        .textCase(nil)
    }
  }

  private func toggleUninspectedConnections() {
    let before = listed
    showsUninspectedConnections.toggle()
    rowsChanged(from: before)
  }

  private func clearFiltersButtonTapped() {
    SecondClickGuard.shared.start()
    reading.filter = TrafficFilter()
  }

  private func listEntered(_ listed: [HttpTransaction]) {
    if selection.isEmpty, let first = listed.first {
      selection = [first.id]
    }
  }

  private func bringIntoList(_ id: UUID) {
    if let request = transactions.first(where: { $0.id == id }), !reading.filter.matches(request) {
      reading.filter = TrafficFilter()
    }
  }

  private func countDevices() {
    let roster = TrafficClientRoster(transactions)
    devices = roster.hasSeveralSenders ? roster : nil
    order()
  }

  private func rowsChanged(from rows: [HttpTransaction]) {
    order()
    let traffic = appState.appStore.traffic
    let before = TrafficSelection(row: traffic.selectedTransactionId, isOpen: traffic.isDockOpen, among: selection)
    let hidden = traffic.hiddenSelection.flatMap {
      $0.shown(in: rows.lazy.map(\.id)).listedIDs == selection ? $0 : nil
    }
    let whole = hidden ?? before
    let shown = whole.shown(in: listed.lazy.map(\.id))
    guard shown != before || traffic.hiddenSelection != nil else { return }
    selection = shown.listedIDs
    appState.appStore.send(
      .traffic(.listChanged(selected: shown, hidden: shown == whole ? nil : whole)),
      animation: before.isOpen && !shown.isOpen ? DetailPresentation.dockSpring : nil,
    )
  }

  private func order() {
    let filter = reading.filter
    ordered = reading.sort.sorted(transactions.filter { filter.matches($0) })
    requests = ordered.filter { !$0.isUninspectedTunnel }
  }

  private func list(_ transactions: [HttpTransaction], in bounds: CGRect) -> some View {
    let topRowID = reading.topRowID
    return ScrollViewReader { reader in
      rows(transactions, in: bounds)
        .onAppear {
          if let topRowID {
            reader.scrollTo(topRowID, anchor: .top)
          }
        }
        .onChange(of: openedID) { _, id in
          guard let id else { return }
          DispatchQueue.main.async {
            withAnimation(DetailPresentation.dockSpring.unlessReduced(reduceMotion)) { reader.scrollTo(id) }
          }
        }
    }
  }

  private func rows(_ transactions: [HttpTransaction], in bounds: CGRect) -> some View {
    List(selection: $selection) {
      ForEach(transactions) { transaction in
        TrafficTransactionRow(
          transaction: transaction,
          compact: usesCompactColumns,
          client: devices?.label(for: transaction),
          columns: columns,
        )
        .background { ScrollBarRoom() }
        .onGeometryChange(for: EdgeInsets.self) { proxy in
          let row = proxy.frame(in: .global)
          let padding = AppLayout.Padding.md
          return EdgeInsets(
            top: 0,
            leading: max(0, row.minX - bounds.minX - padding),
            bottom: 0,
            trailing: max(0, bounds.maxX - row.maxX - padding),
          )
        } action: { insets in
          if headerInsets != insets {
            headerInsets = insets
          }
        }
        .onGeometryChange(for: Bool.self) { proxy in
          let row = proxy.frame(in: .global)
          return row.minY - Self.rowInset <= bounds.minY && row.maxY + Self.rowInset > bounds.minY
        } action: { isOnTop in
          if isOnTop {
            reading.topRowID = transaction.id
          }
        }
        .allowsWindowActivationEvents()
        .listRowInsets(EdgeInsets(
          top: Self.rowInset,
          leading: AppLayout.Padding.md,
          bottom: Self.rowInset,
          trailing: AppLayout.Padding.md,
        ))
        .simultaneousGesture(TapGesture().onEnded { rowClicked(transaction.id) })
      }
    }
    .focused($isListFocused)
    .pageList(.sessions, focus: $isListFocused) { listEntered(transactions) }
    .listStyle(.plain)
    .alternatingRowBackgrounds(alternatesRows ? .enabled : .disabled)
    .onKeyPress(.escape) {
      guard openedID != nil else { return .ignored }
      withAnimation(DetailPresentation.dockSpring) { appState.dismissDetail() }
      return .handled
    }
    .modifier(DetailToggleKeys(store: appState.appStore.scope(state: \.traffic, action: \.traffic)))
    .onCommand(#selector(NSText.copy(_:)), perform: selection.isEmpty ? nil : { copyChosen(from: transactions) })
    .contextMenu(forSelectionType: UUID.self) { ids in
      menuItems(for: transactions.filter { ids.contains($0.id) })
    }
    .clearsDock()
  }

  private func copyChosen(from listed: [HttpTransaction]) {
    TransactionCopyService.copyURLs(listed.filter { selection.contains($0.id) })
  }

  @ViewBuilder
  private func menuItems(for targets: [HttpTransaction]) -> some View {
    if !targets.isEmpty {
      TransactionCopyItems(targets, withBodies: withBodies)

      Divider()

      TransactionSendingItems(
        targets,
        store: appState.appStore.scope(state: \.traffic, action: \.traffic),
        origin: { .session },
        withBodies: withBodies,
      )
    }
  }

  private func withBodies(_ transactions: [HttpTransaction], _ action: @MainActor ([HttpTransaction]) -> Void) {
    let loaded = appState.captureRunLibrary.hydrate(transactions)
    if !loaded.isEmpty {
      action(loaded)
    }
  }
}
