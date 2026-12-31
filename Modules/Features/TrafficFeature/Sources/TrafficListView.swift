import AlertUI
import AppKit
import BreakpointQueueFeature
import ButtonsUI
import ComposableArchitecture
import DesignTokens
import LensFoundation
import MotionUI
import ProxyControlClient
import ProxyEngine
import Sharing
import SwiftUI
import TransactionDetailUI
import WorkspaceChromeUI

public struct TrafficListView: View {
  @Bindable var store: StoreOf<TrafficFeature>
  let hostFilter: String?
  let deviceFilter: TrafficClientID?
  let appFilter: TrafficClientApp.ID?
  let mutedHosts: Set<String>
  let isRecording: Bool
  let routesMacTraffic: Bool
  var onStartProxy: (() -> Void)?
  private let emptyActions: EmptyTrafficActions?
  var onClearTraffic: () -> Void
  private let onOpenPage: ((TrafficPage, UUID) -> Void)?
  private let onToggleMute: ((String) -> Void)?

  @Environment(TrafficStore.self) private var trafficStore
  @Environment(TrafficPeek.self) private var peek: TrafficPeek?
  @Environment(TrafficTools.self) private var tools: TrafficTools?
  @Environment(TrafficListPlacement.self) private var dockPlacement: TrafficListPlacement?
  private let onSaveSegment: ((Set<UUID>, String) -> Void)?
  @Environment(BreakpointEngine.self) private var breakpointEngine
  @Environment(\.trafficBodyLoader) private var bodies
  @Environment(\.coreClient) private var core
  @Environment(\.recordFeatureUse) private var recordFeatureUse
  @Environment(TrafficContentSearch.self) private var sharedContentSearch: TrafficContentSearch?
  @State private var ownContentSearch: TrafficContentSearch = .init()
  @Environment(TrafficPlaces.self) private var sharedPlaces: TrafficPlaces?
  @State private var ownPlaces: TrafficPlaces = .init()
  @SharedReader(.proxyStatus) private var proxyStatus
  @State private var cachedFilteredTransactions: [HttpTransaction] = []

  @State private var cachedDuplicateCount = 0
  @State private var cachedNPlusOneCount = 0
  @State private var cachedPageTransactionCount = 0
  @State private var cachedUninspected: TrafficListProjection.UninspectedConnections = .init()
  @State private var cachedUnchecked: TrafficListProjection.UncheckedRows = .init()
  @State private var cachedDevices: TrafficClientRoster = .init()
  @State private var processedListVersion = 0
  @State private var projectedAppliedRevision = 0
  @State private var projectionRevision = 0
  @State private var selection: TrafficListSelection = .init()
  @State private var updateCoalescer: TrafficListUpdateCoalescer = .init()
  @State private var ownPlacement: TrafficListPlacement = .init()
  @State private var ruleDraft: TransactionRuleDraft?
  @State private var shortcutMonitor: TrafficShortcutMonitor = .init()
  @State private var curlImportError: String?

  public init(
    store: StoreOf<TrafficFeature>,
    hostFilter: String?,
    deviceFilter: TrafficClientID? = nil,
    appFilter: TrafficClientApp.ID? = nil,
    mutedHosts: Set<String>,
    isRecording: Bool,
    routesMacTraffic: Bool = false,
    onStartProxy: (() -> Void)?,
    emptyActions: EmptyTrafficActions? = nil,
    onClearTraffic: @escaping () -> Void,
    onSaveSegment: ((Set<UUID>, String) -> Void)? = nil,
    onOpenPage: ((TrafficPage, UUID) -> Void)? = nil,
    onToggleMute: ((String) -> Void)? = nil,
  ) {
    self.store = store
    self.hostFilter = hostFilter
    self.deviceFilter = deviceFilter
    self.appFilter = appFilter
    self.mutedHosts = mutedHosts
    self.isRecording = isRecording
    self.routesMacTraffic = routesMacTraffic
    self.onStartProxy = onStartProxy
    self.emptyActions = emptyActions
    self.onClearTraffic = onClearTraffic
    self.onSaveSegment = onSaveSegment
    self.onOpenPage = onOpenPage
    self.onToggleMute = onToggleMute
  }

  public var body: some View {
    VStack(spacing: 0) {
      FilterBarView(
        filter: $store.filter,
        store: store,
        contentSearch: contentSearch,
        uncheckedCount: cachedUnchecked.count,
        isRecording: isRecording,
        onStartProxy: onStartProxy,
        duplicateCount: cachedDuplicateCount,
        nPlusOneCount: cachedNPlusOneCount,
        clearTitle: page.clearTitle(devices: cachedDevices),
        onClearTraffic: onClearTraffic,
      )

      if let tools, !store.queue.isPresented {
        TrafficWatchStrip(tools: tools)
        TrafficMarkerScope(tools: tools, sort: TrafficSort(column: store.sortColumn, ascending: store.sortAscending)) {
          store.send(.sortChosen(.sequenceNumber, ascending: false))
        }
      }

      ZStack {
        normalTrafficContent
          .opacity(store.queue.isPresented ? 0 : 1)
          .allowsHitTesting(!store.queue.isPresented)
          .accessibilityHidden(store.queue.isPresented)

        if store.queue.isPresented {
          BreakpointQueueListView(
            store: store.scope(state: \.queue, action: \.queue),
            interceptions: breakpointEngine.activeInterceptions,
          )
          .transition(.opacity)
        }
      }
    }
    .workspaceTopBar(title: topBarTitle, subtitle: topBarSubtitle)
    .modifier(TrafficToolsSheet(tools: tools, save: segmentSave))
    .modifier(TransactionRuleSheet(draft: $ruleDraft, access: store.access, spaceId: store.activeSpaceId))
    .lensAlert(isPresented: $curlImportError.isPresented) {
      String(localized: "Couldn’t Import curl Command")
    } message: {
      curlImportError ?? ""
    } onPrimary: {
      curlImportError = nil
    }
    .background {
      WindowAccessor { window in
        Task { @MainActor in shortcutMonitor.window = window }
      }
    }
    .onAppear {
      tools?.activate(spaceID: store.activeSpaceId)
      places.now = { request in
        request.map { keeper.place(bringing: $0, from: listedRows) } ?? keeper.place(in: listedRows)
      }
      rebuildProjection()
      shortcutMonitor.onPaste = { curlCommandPasted($0) }
      shortcutMonitor.addMarker = { [weak tools = tools, store] in
        guard let tools, !store.queue.isPresented else { return false }
        tools.addMarker()
        return true
      }
      shortcutMonitor.install()
    }
    #if DEBUG
    .onAppear {
        guard
          ProcessInfo.processInfo.environment["LENS_FIGMA_CAPTURE"] == "1",
          ProcessInfo.processInfo.environment["LENS_FIGMA_EDIT_REPEAT"] == "1",
          let transaction = trafficStore.transactions.first
        else { return }
        bodies.then(transaction) { store.send(.editAndRepeatButtonTapped(RepeatableRequest(from: $0))) }
      }
    #endif
      .onDisappear {
        updateCoalescer.cancel()
        shortcutMonitor.remove()
        places.leave()
        places.now = nil
        tools?.suspend()
        peek?.clear()
      }
      .onChange(of: page) { peek?.clear() }
      .onChange(of: store.queue.isPresented) { peek?.clear() }
      .onChange(of: store.pendingSelection) { pendingSelectionChanged() }
      .background { captureObservers }
      .background {
        TrafficSearchObserver(search: contentSearch) {
          rebuildProjection()
        } onAnswers: {
          applySearchAnswers()
        }
      }
      .onChange(of: tools?.focusedMarkerID) {
        projectionRevision &+= 1
        peek?.reconcile(with: listedRows)
        keeper.rowsChanged(to: listedRows)
      }
      .onChange(of: store.filter) { old, _ in filterChanged(from: old) }
      .onChange(of: projectionInputs) { rebuildProjection() }
      .onChange(of: store.activeSpaceId) { _, _ in
        peek?.clear()
        activeSpaceChanged()
      }
      .onChange(of: store.access) { _, access in
        workspaceAccessChanged(to: access)
      }
    #if DEBUG
      .onChange(of: breakpointEngine.activeInterceptions.map(\.id)) { openBreakpointQueueForDebugVerification() }
    #endif
  }

  @ViewBuilder
  private var captureObservers: some View {
    TrafficListChangeObserver { captureChanged() }
    TrafficPlacesObserver(places: places) { placeRestored() }
    TrafficUndoSteps(isCovered: store.queue.isPresented)
  }

  private var projectionInputs: TrafficProjectionInputs {
    TrafficProjectionInputs(
      showsUninspectedConnections: store.showsUninspectedConnections,
      sortColumn: store.sortColumn,
      sortAscending: store.sortAscending,
      hostFilter: hostFilter,
      deviceFilter: deviceFilter,
      appFilter: appFilter,
      mutedHosts: mutedHosts,
    )
  }

  private var listedRows: [HttpTransaction] {
    tools?.focusedRows ?? cachedFilteredTransactions
  }

  private var segmentSave: ((Set<UUID>, String) -> Void)? {
    store.access.canPersistWorkspaceChanges ? onSaveSegment : nil
  }

  @ViewBuilder
  private var normalTrafficContent: some View {
    if listedRows.isEmpty {
      VStack(spacing: 0) {
        if let tools, tools.focusedMarkerID == nil, let marker = tools.waitingMarker {
          TrafficMarkerLine(tools: tools, marker: marker, count: 0, ascending: store.sortAscending, save: nil)
        }
        if showsUninspectedHostsGuide {
          UninspectedHostsGuide(
            hosts: cachedUninspected.busiestHosts(limit: UninspectedHostsGuide.hostLimit),
            connectionCount: cachedUninspected.matchingCount,
          ) {
            store.send(.uninspectedConnectionsButtonTapped)
          }
        } else {
          emptyStateView
            .frame(maxHeight: .infinity, alignment: .top)
            .padding(.top, AppLayout.Padding.xl * 4)
        }
      }
      .clearsDock()
    } else {
      TrafficListEntrance {
        TrafficListContentView(
          transactions: listedRows,
          saveSegment: segmentSave,
          totalTransactionCount: listedTransactionCount,
          filterSummary: filterSummary,
          uninspected: uninspectedSummary,
          projectionRevision: projectionRevision,
          devices: showsClientColumn ? cachedDevices : nil,
          store: store,
          placement: placement,
          listSelection: selection,
          ruleDraft: $ruleDraft,
          links: links,
        )
      }
    }
  }

  private var links: TrafficPageLinks? {
    guard let onOpenPage, let onToggleMute else { return nil }
    return TrafficPageLinks(page: page, mutedHosts: mutedHosts, open: onOpenPage, toggleMute: onToggleMute)
  }

  private var placement: TrafficListPlacement {
    dockPlacement ?? ownPlacement
  }

  private var places: TrafficPlaces {
    sharedPlaces ?? ownPlaces
  }

  private var keeper: TrafficSelectionKeeper {
    TrafficSelectionKeeper(
      store: store,
      capture: trafficStore,
      placement: placement,
      list: selection,
      latest: tools?.highWater ?? 0,
    )
  }

  private var page: TrafficPage {
    TrafficPage(host: hostFilter, device: deviceFilter, app: appFilter)
  }

  private var showsClientColumn: Bool {
    guard appFilter == nil else { return false }
    guard let deviceFilter else { return cachedDevices.hasSeveralSenders }
    return cachedDevices.hasSeveralSenders(of: deviceFilter, host: hostFilter)
  }

  private var topBarTitle: String {
    page.title(devices: cachedDevices)
  }

  private var topBarSubtitle: String {
    let state =
      if proxyStatus == .starting {
        String(localized: "Starting")
      } else if proxyStatus != .running {
        String(localized: "Proxy stopped")
      } else if trafficStore.isPaused {
        String(localized: "Paused")
      } else {
        String(localized: "Capturing")
      }
    return Self.subtitle(requests: requestCount, connections: cachedUninspected.totalCount, state: state)
  }

  nonisolated static func subtitle(requests: Int, connections: Int, state: String) -> String {
    var parts = [requestsLabel(requests)]
    if connections > 0 {
      parts.append(UninspectedHostsGuide.connectionsLabel(connections))
    }
    parts.append(state)
    return parts.joined(separator: " · ")
  }

  nonisolated static func requestsLabel(_ requests: Int) -> String {
    let count = requests.formatted()
    return requests == 1 ? String(localized: "1 request") : String(localized: "\(count) requests")
  }

  #if DEBUG
  private func openBreakpointQueueForDebugVerification() {
    guard ProcessInfo.processInfo.environment["LENS_BREAKPOINT_QUEUE_AUTO_OPEN"] == "1" else { return }
    let waiting = breakpointEngine.activeInterceptions.sorted { $0.createdAt < $1.createdAt }
    store.send(.queue(.openRequested(orderedIds: waiting.map(\.id))))
  }
  #endif

  private func activeSpaceChanged() {
    ruleDraft = nil
    tools?.activate(spaceID: store.activeSpaceId)
    rebuildProjection()
  }

  private func workspaceAccessChanged(to access: SpaceAccess) {
    guard !access.canPersistWorkspaceChanges else { return }
    ruleDraft = nil
  }

  private var requestCount: Int {
    cachedPageTransactionCount - cachedUninspected.totalCount
  }

  private var listedTransactionCount: Int {
    foldsUninspectedConnections ? requestCount : cachedPageTransactionCount
  }

  private var foldsUninspectedConnections: Bool {
    hostFilter == nil && !store.showsUninspectedConnections
  }

  private var uninspectedSummary: UninspectedSummary? {
    let count = cachedUninspected.matchingCount
    guard count > 0 else { return nil }
    if let hostFilter {
      return .host(InspectedHosts.normalized(hostFilter) ?? hostFilter, count: count)
    }
    return store.showsUninspectedConnections ? .shown(count: count) : .folded(count: count)
  }

  private var showsUninspectedHostsGuide: Bool {
    cachedPageTransactionCount > 0 && cachedUninspected.matchingCount > 0
  }

  @ViewBuilder
  private var emptyStateView: some View {
    if cachedPageTransactionCount == 0 {
      EmptyTrafficView(
        reason: EmptyTraffic(
          proxyStatus: proxyStatus,
          isPaused: trafficStore.isPaused,
          routesMacTraffic: routesMacTraffic,
          isWholeCapture: page.isWholeCapture,
          hasSeenRequests: tools?.hasSeenRequests ?? false,
        ),
        onStartProxy: onStartProxy,
        onResumeCapture: { core.setCapturePaused(false) },
        actions: emptyActions,
      )
    } else {
      ContentUnavailableView {
        Label("No Matching Results", systemImage: "magnifyingglass")
      } description: {
        if cachedUnchecked.count > 0 {
          Text(verbatim: TrafficSearchStatus.uncheckedEmptyState(cachedUnchecked.count))
        } else {
          Text("Try adjusting your search or filters.")
        }
      } actions: {
        Button("Clear Filters") { store.send(.clearFiltersButtonTapped) }
          .buttonStyle(.lensQuiet)
      }
    }
  }

  private var contentSearch: TrafficContentSearch {
    sharedContentSearch ?? ownContentSearch
  }

  @discardableResult
  private func updateContentSearch() -> Bool {
    contentSearch.update(filter: store.filter, capture: trafficStore) { [core] conditions, ids in
      await core.searchMatches(conditions, in: ids)
    }
  }

  private func filterChanged(from old: TrafficFilter) {
    let filter = store.filter
    let isRestored = filter == store.restoredFilter
    if !isRestored, old.searchText.isEmpty, !filter.searchText.isEmpty {
      recordFeatureUse(.search)
    }
    if
      !isRestored,
      filter.scope != .all || filter.statusCodeFilter != .all || !filter.selectedMethods.isEmpty ||
      filter.hostFilter != nil || filter.contentTypeFilter != nil || filter.showOnlyBreakpointed ||
      !filter.rules.isEmpty {
      recordFeatureUse(.filter)
    }
    if updateContentSearch() {
      rebuildProjection()
    }
  }

  private var projectionConfiguration: TrafficListProjection.Configuration {
    var activeFilter = contentSearch.appliedFilter
    if let hostFilter {
      activeFilter.hostFilter = hostFilter
    }
    activeFilter.clientFilter = deviceFilter
    activeFilter.clientAppFilter = appFilter
    return TrafficListProjection.Configuration(
      page: page,
      filter: activeFilter,
      revealsMutedHosts: hostFilter != nil,
      mutedHosts: mutedHosts,
      foldsUninspectedConnections: foldsUninspectedConnections,
      search: contentSearch.answers,
      sortColumn: store.sortColumn,
      sortAscending: store.sortAscending,
    )
  }

  private func rebuildProjection() {
    places.activate(spaceID: store.activeSpaceId)
    let turnsPage = places.isDue(on: page)
    if turnsPage {
      places.leave()
    }
    updateContentSearch()
    _ = contentSearch.takeAnsweredIDs()
    projectedAppliedRevision = contentSearch.appliedRevision
    let transactions = trafficStore.transactions
    let configuration = projectionConfiguration
    let rows = TrafficListProjection.rebuild(
      transactions: transactions,
      configuration: configuration,
    )
    cachedUninspected = TrafficListProjection.uninspectedConnections(
      in: transactions,
      configuration: configuration,
    )
    cachedUnchecked = TrafficListProjection.uncheckedRows(
      transactionByID: trafficStore.transaction(byId:),
      configuration: configuration,
    )
    cachedPageTransactionCount = page.transactionCount(in: trafficStore)
    cachedDevices = trafficStore.clientRoster
    processedListVersion = trafficStore.listVersion
    publishRows(rows)
    if turnsPage {
      pageTurned()
    }
    settleSelection()
  }

  private func settleSelection() {
    openRepeatedRequest()
    selectPendingTransaction()
    keeper.rowsChanged(to: listedRows)
    selectReturnedRequests()
  }

  private func pageTurned() {
    projectionRevision &+= 1
    let place = places.arrive(at: page)
    if let link = store.pendingSelection, trafficStore.transaction(byId: link) != nil {
      tools?.focus(nil)
      keeper.pageTurned(to: listedRows, by: link)
    } else {
      keeper.pageTurned(to: listedRows, place: place)
    }
  }

  private func placeRestored() {
    if places.isDue(on: page) {
      peek?.clear()
      rebuildProjection()
    }
  }

  private func publishRows(_ rows: [HttpTransaction], changedIDs: Set<UUID>? = nil) {
    let listedCount = listedRows.count
    cachedDuplicateCount = rows.count(where: \.isDuplicate)
    cachedNPlusOneCount = rows.count(where: \.isNPlusOne)
    let offset = tools?.update(
      rows,
      capture: trafficStore.transactions,
      changedIDs: changedIDs,
      newestFirst: !store.sortAscending && (store.sortColumn == .time || store.sortColumn == .sequenceNumber),
    )
    if let offset, offset != 0 {
      placement.recount { $0.numbersMoved(by: offset) }
    }
    placement.rowsWillChange(from: listedCount, to: tools?.focusedRows?.count ?? rows.count)
    guard !TrafficListProjection.sameRows(rows, cachedFilteredTransactions) else { return }
    peek?.reconcile(with: tools?.focusedRows ?? rows)
    cachedFilteredTransactions = rows
    projectionRevision &+= 1
  }

  private func captureChanged() {
    updateCoalescer.schedule(delay: .milliseconds(50)) { [self] in
      if placement.holdsRowsBack() {
        captureChanged()
      } else {
        applyPendingTrafficChanges()
      }
    }
  }

  private func applyPendingTrafficChanges() {
    let filterApplied = updateContentSearch()
    let changes = trafficStore.trafficListChanges(since: processedListVersion)
    if changes.requiresFullReload || filterApplied {
      rebuildProjection()
      return
    }

    processedListVersion = changes.version
    project(changes.changedTransactionIDs)
    cachedPageTransactionCount = page.transactionCount(in: trafficStore)
    cachedDevices = trafficStore.clientRoster
  }

  private func applySearchAnswers() {
    let ids = contentSearch.takeAnsweredIDs()
    guard !ids.isEmpty else {
      settleSelection()
      return
    }
    project(ids)
  }

  private func project(_ ids: Set<UUID>) {
    let configuration = projectionConfiguration
    let rows = TrafficListProjection.applying(
      changedTransactionIDs: ids,
      to: cachedFilteredTransactions,
      transactionByID: trafficStore.transaction(byId:),
      configuration: configuration,
    )
    cachedUninspected = TrafficListProjection.applying(
      changedTransactionIDs: ids,
      to: cachedUninspected,
      transactionByID: trafficStore.transaction(byId:),
      configuration: configuration,
    )
    cachedUnchecked = TrafficListProjection.applying(
      changedTransactionIDs: ids,
      to: cachedUnchecked,
      transactionByID: trafficStore.transaction(byId:),
      configuration: configuration,
    )
    publishRows(rows, changedIDs: ids)
    settleSelection()
  }

  private func pendingSelectionChanged() {
    peek?.clear()
    if store.pendingSelection != nil {
      rebuildProjection()
    }
  }

  private func selectPendingTransaction() {
    guard let id = store.pendingSelection else { return }
    tools?.focus(nil)
    let isListed = cachedFilteredTransactions.contains(where: { $0.id == id })
    if !isListed, awaitsSearch(for: id) {
      return
    }
    if isListed, store.isDockOpen, store.selectedTransactionId == id {
      tools?.jump = .init(id: id)
    }
    store.send(.pendingSelectionResolved(isListed: isListed))
    if isListed {
      selection.model.synchronize(with: id)
    }
  }

  private func selectReturnedRequests() {
    guard
      let tools, let returning = tools.returningSelection,
      let request = returning.someRequest, trafficStore.transaction(byId: request) != nil,
      !(returning.rows?.ids ?? [request]).contains(where: awaitsSearch(for:))
    else { return }
    tools.returningSelection = nil
    let returned = TrafficSelection(
      row: returning.row,
      isOpen: returning.isOpen,
      rows: returning.rows,
      comparison: returning.comparison,
    ).shown(in: listedRows.lazy.map(\.id))
    guard
      !returned.isEmpty, store.selectedTransactionId == nil, store.pendingSelection == nil, selection.model.ids.isEmpty
    else { return }
    selection.model = returned.model
    store.send(.listChanged(selected: returned, hidden: nil))
  }

  private func openRepeatedRequest() {
    guard
      let id = store.awaitedRepeat?.id, processedListVersion == trafficStore.listVersion,
      !store.queue.isPresented, let transaction = trafficStore.transaction(byId: id)
    else { return }
    if listedRows.contains(where: { $0.id == id }) {
      store.send(.repeatListed(id))
      if store.selectedTransactionId == id {
        selection.model.synchronize(with: id)
      }
    } else if !awaitsSearch(for: id) {
      let hasEnded = transaction.connectionState == .completed || transaction.connectionState == .failed
      store.send(.repeatHidden(id, isFinal: hasEnded))
    }
  }

  private func awaitsSearch(for id: UUID) -> Bool {
    guard trafficStore.transaction(byId: id) != nil else { return false }
    return contentSearch.appliedRevision != projectedAppliedRevision || contentSearch.awaitsAnswer(for: id)
  }

  private func curlCommandPasted(_ text: String) {
    guard store.access != .unavailable else { return }
    do {
      let curl = try CurlCommandParser.parse(text)
      store.send(.curlPasted(curl))
    } catch {
      curlImportError = error.localizedDescription
    }
  }

  private var filterSummary: String? {
    Self.buildFilterSummary(
      scope: contentSearch.appliedFilter.scope,
      contentTypeFilter: contentSearch.appliedFilter.contentTypeFilter,
    )
  }

  static func buildFilterSummary(
    scope: TrafficScope,
    contentTypeFilter: ContentType?,
  ) -> String? {
    var parts = [String]()

    if scope != .all {
      parts.append(scope.title)
    }

    if let contentType = contentTypeFilter {
      parts.append(contentType.label)
    }

    return parts.isEmpty ? nil : parts.joined(separator: ", ")
  }
}

private struct TrafficListChangeObserver: View {
  let onChange: () -> Void
  @Environment(TrafficStore.self) private var trafficStore

  var body: some View {
    Color.clear
      .onChange(of: trafficStore.listVersion) { onChange() }
  }
}

struct TrafficListEntrance<List: View>: View {
  @ViewBuilder let list: List
  @State private var isOpen = false

  var body: some View {
    if isOpen {
      list
    } else {
      Color.clear.onAppear { isOpen = true }
    }
  }
}

private struct TrafficPlacesObserver: View {
  let places: TrafficPlaces
  let onRestore: () -> Void

  var body: some View {
    Color.clear
      .onChange(of: places.restorations) { onRestore() }
  }
}

private struct TrafficProjectionInputs: Equatable {
  let showsUninspectedConnections: Bool
  let sortColumn: TrafficTableColumnID
  let sortAscending: Bool
  let hostFilter: String?
  let deviceFilter: TrafficClientID?
  let appFilter: TrafficClientApp.ID?
  let mutedHosts: Set<String>
}

private struct TrafficSearchObserver: View {
  let search: TrafficContentSearch
  let onApplied: () -> Void
  let onAnswers: () -> Void

  var body: some View {
    Color.clear
      .onChange(of: search.appliedRevision) { onApplied() }
      .onChange(of: search.answeredRevision) { onAnswers() }
  }
}

extension FocusedValues {
  @Entry public var newCollectionFromSelection: NewCollectionFromSelection?
}

public struct NewCollectionFromSelection: Equatable {
  let ids: Set<UUID>
  let perform: @MainActor () -> Void

  @MainActor
  public func callAsFunction() {
    perform()
  }

  public static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.ids == rhs.ids
  }
}
