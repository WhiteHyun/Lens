import AppKit
import BreakpointInterceptUI
import BreakpointQueueFeature
import ButtonsUI
import ComposableArchitecture
import DesignTokens
import LensFoundation
import ProxyEngine
import SwiftUI
import ThemeUI
import TooltipUI
import TransactionDetailUI
import UniformTypeIdentifiers
import WorkspaceChromeUI

extension HighlightColor {
  var highlightLabel: LocalizedStringResource {
    switch self {
    case .red: "Red"
    case .orange: "Orange"
    case .yellow: "Yellow"
    case .green: "Green"
    case .blue: "Blue"
    case .purple: "Purple"
    case .gray: "Gray"
    }
  }
}

public typealias ChatRequestDrag = CapturedRequestDrag

public struct ChatRequestActions: Sendable {
  public enum Action: Sendable { case attach, mockOnce }

  let canSend: Bool
  let perform: @MainActor @Sendable (UUID, Action) -> Void

  public init(canSend: Bool, perform: @escaping @MainActor @Sendable (UUID, Action) -> Void) {
    self.canSend = canSend
    self.perform = perform
  }
}

extension EnvironmentValues {
  @Entry public var lensChatActions: ChatRequestActions?
}

private struct CapturedRequestDragSource: ViewModifier {
  @Environment(\.lensChatActions) private var chat
  let transaction: HttpTransaction
  let ids: [UUID]
  let spaceID: UUID
  let canSave: Bool

  func body(content: Content) -> some View {
    if !transaction.isUninspectedTunnel, canSave || (chat?.canSend == true && transaction.connectionState == .completed) {
      content.draggable(CapturedRequestDrag(id: transaction.id, ids: ids, spaceID: spaceID)) {
        HStack(spacing: AppLayout.Padding.sm) {
          Image(systemName: "doc.on.doc")
          Text(TrafficTransactionRow.pathLabel(transaction)).lineLimit(1).truncationMode(.middle)
          if ids.count > 1 {
            Text(verbatim: "×\(ids.count)").monospacedDigit()
          }
        }
        .font(.appBody)
        .padding(AppLayout.Padding.sm)
        .frame(maxWidth: 220)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
      }
    } else {
      content
    }
  }
}

struct TrafficListSelectionModel: Equatable {
  enum Behavior {
    case replace
    case toggle
    case extend(additive: Bool)

    init?(_ modifiers: EventModifiers) {
      switch (modifiers.contains(.command), modifiers.contains(.shift)) {
      case (false, false): self = .replace
      case (true, false): self = .toggle
      case (true, true): self = .extend(additive: true)
      case (false, true): return nil
      }
    }
  }

  private(set) var ids: Set<UUID> = []
  private(set) var anchorID: UUID?
  private(set) var cursorID: UUID?

  func multipleRows(in rows: [HttpTransaction]) -> [HttpTransaction] {
    ids.count > 1 ? rows.filter { ids.contains($0.id) } : []
  }

  func menuTargets(for row: HttpTransaction, multiple: [HttpTransaction]) -> [HttpTransaction] {
    ids.contains(row.id) && !multiple.isEmpty ? multiple : [row]
  }

  mutating func synchronize(with id: UUID?) {
    ids = id.map { [$0] } ?? []
    anchorID = id
    cursorID = id
  }

  mutating func selectAll<IDs: RandomAccessCollection>(_ orderedIDs: IDs, start: UUID?) where IDs.Element == UUID {
    ids = Set(orderedIDs)
    let cursor = [cursorID, start].lazy.compactMap(\.self).first(where: ids.contains)
    cursorID = cursor ?? orderedIDs.first
    anchorID = cursorID
  }

  mutating func select<IDs: RandomAccessCollection>(
    _ id: UUID,
    behavior: Behavior,
    orderedIDs: IDs,
  ) where IDs.Element == UUID {
    switch behavior {
    case .replace:
      ids = [id]
      anchorID = id

    case .toggle:
      if ids.contains(id) {
        ids.remove(id)
      } else {
        ids.insert(id)
      }
      anchorID = id

    case let .extend(additive):
      let anchor = anchorID ?? cursorID ?? id
      guard
        let anchorIndex = orderedIDs.firstIndex(of: anchor),
        let targetIndex = orderedIDs.firstIndex(of: id)
      else {
        ids = [id]
        anchorID = id
        cursorID = id
        return
      }

      let anchorOffset = orderedIDs.distance(from: orderedIDs.startIndex, to: anchorIndex)
      let targetOffset = orderedIDs.distance(from: orderedIDs.startIndex, to: targetIndex)
      let lowerOffset = min(anchorOffset, targetOffset)
      let upperOffset = max(anchorOffset, targetOffset)
      let lowerIndex = orderedIDs.index(orderedIDs.startIndex, offsetBy: lowerOffset)
      let upperIndex = orderedIDs.index(orderedIDs.startIndex, offsetBy: upperOffset + 1)
      let rangeIDs = Set(orderedIDs[lowerIndex ..< upperIndex])
      ids = additive ? ids.union(rangeIDs) : rangeIDs
      anchorID = anchor
    }

    cursorID = id
  }

  mutating func press<IDs: RandomAccessCollection>(
    _ id: UUID,
    behavior: Behavior,
    orderedIDs: IDs,
  ) where IDs.Element == UUID {
    if case .replace = behavior, ids.count > 1, ids.contains(id) {
      return
    }
    select(id, behavior: behavior, orderedIDs: orderedIDs)
  }

  @discardableResult
  mutating func prune(toListed listedIDs: some Sequence<UUID>) -> Bool {
    guard !ids.isEmpty else { return false }
    var listed = Set<UUID>()
    var topmost: UUID?
    for id in listedIDs where ids.contains(id) {
      if topmost == nil {
        topmost = id
      }
      listed.insert(id)
      if listed.count == ids.count {
        return false
      }
    }
    ids = listed
    if let anchorID, !listed.contains(anchorID) {
      self.anchorID = topmost
    }
    if let cursorID, !listed.contains(cursorID) {
      self.cursorID = topmost
    }
    return true
  }

  mutating func move<IDs: RandomAccessCollection>(
    by offset: Int,
    extending: Bool,
    orderedIDs: IDs,
    fallbackID: @autoclosure () -> UUID?,
  ) -> UUID? where IDs.Element == UUID {
    guard !orderedIDs.isEmpty else { return nil }

    let targetID: UUID
    if let currentID = cursorID ?? ids.first, let currentIndex = orderedIDs.firstIndex(of: currentID) {
      let targetIndex: IDs.Index
      if offset < 0 {
        targetIndex = currentIndex == orderedIDs.startIndex
          ? currentIndex
          : orderedIDs.index(before: currentIndex)
      } else {
        let nextIndex = orderedIDs.index(after: currentIndex)
        targetIndex = nextIndex == orderedIDs.endIndex ? currentIndex : nextIndex
      }
      targetID = orderedIDs[targetIndex]
    } else if let fallbackID = fallbackID(), orderedIDs.contains(fallbackID) {
      targetID = fallbackID
    } else if offset < 0 {
      targetID = orderedIDs[orderedIDs.index(before: orderedIDs.endIndex)]
    } else {
      targetID = orderedIDs[orderedIDs.startIndex]
    }

    select(
      targetID,
      behavior: extending ? .extend(additive: false) : .replace,
      orderedIDs: orderedIDs,
    )
    return targetID
  }

  mutating func move<IDs: RandomAccessCollection>(
    to edge: VerticalEdge,
    extending: Bool,
    orderedIDs: IDs,
  ) -> UUID? where IDs.Element == UUID {
    guard let id = edge == .top ? orderedIDs.first : orderedIDs.last else { return nil }
    select(id, behavior: extending ? .extend(additive: false) : .replace, orderedIDs: orderedIDs)
    return id
  }
}

struct TrafficListContentView: View {
  let transactions: [HttpTransaction]
  let saveSegment: ((Set<UUID>, String) -> Void)?
  let totalTransactionCount: Int
  var filterSummary: String?
  var uninspected: UninspectedSummary?
  let projectionRevision: Int
  var devices: TrafficClientRoster?
  let store: StoreOf<TrafficFeature>
  let placement: TrafficListPlacement
  let listSelection: TrafficListSelection
  @Binding var ruleDraft: TransactionRuleDraft?
  var links: TrafficPageLinks?

  @Environment(TrafficStore.self) private var trafficStore
  @Environment(\.trafficBodyLoader) private var bodies
  @Environment(TrafficPeek.self) private var peek: TrafficPeek?
  @Environment(TrafficTools.self) private var tools: TrafficTools?
  @FocusState private var isListFocused: Bool
  @AppStorage(TrafficColumns.storageKey) private var columns: TrafficColumns = .default
  @AppStorage(TrafficListAppearance.alternatesRowsKey) private var alternatesRows = true
  @State private var listWidthStep = Int.max / 16
  @State private var scrollbarWidth: CGFloat = 0
  @State private var scrollerStyle: NSScroller.Style = NSScroller.preferredScrollerStyle

  private var selection: TrafficListSelectionModel {
    get { listSelection.model }
    nonmutating set { listSelection.model = newValue }
  }

  private var usesCompactColumns: Bool {
    CGFloat(listWidthStep) * Self.widthStep - barRoom < compactBelow
  }

  private nonisolated static let widthStep: CGFloat = 8

  private var selectedTransactionId: UUID? {
    store.selectedTransactionId
  }

  private var openedRow: UUID? {
    store.isDockOpen ? store.selectedTransactionId : nil
  }

  private var sort: TrafficSort {
    TrafficSort(column: store.sortColumn, ascending: store.sortAscending)
  }

  private var canPersistWorkspaceChanges: Bool {
    store.access.canPersistWorkspaceChanges
  }

  var body: some View {
    VStack(spacing: 0) {
      TrafficColumnHeader(
        compact: usesCompactColumns,
        showsDevice: devices != nil,
        columns: $columns,
        sort: sort,
        onSort: { store.send(.sortChosen($0.column, ascending: $0.ascending)) },
      ) { headerAccessory }
        .padding(.trailing, barRoom)
      Divider()
      if let uninspected {
        UninspectedConnectionsBar(summary: uninspected) {
          store.send(.uninspectedConnectionsButtonTapped)
        }
      }
      list
    }
    .environment(\.trafficColumnLimit, smartColumnLimit)
    .onGeometryChange(for: Int.self) { proxy in
      Int(proxy.size.width / Self.widthStep)
    } action: { listWidthStep = $0 }
    .modifier(TrafficSelectionSync(store: store, selection: listSelection, tools: tools))
    .focusedValue(\.newCollectionFromSelection, newCollectionFromSelectionAction)
  }

  private var barRoom: CGFloat {
    max(scrollbarWidth, TrafficColumns.barWidth(of: scrollerStyle))
  }

  private var compactBelow: CGFloat {
    let extra = CGFloat(tools?.columns.count ?? 0) * (TrafficSmartCells.width + TrafficColumns.spacing)
    return columns.compactBelow(showsDevice: devices != nil, extra: extra)
  }

  private var smartColumnLimit: Int {
    guard let tools, !tools.columns.isEmpty else { return 0 }
    let fixed = columns.visible(showsDevice: devices != nil, compact: true).reduce(TrafficColumns.methodWidth) {
      $0 + ($1 == .device ? TrafficColumnLayout.deviceCompact : columns.width($1)) + TrafficColumns.spacing
    }
    let available = CGFloat(listWidthStep) * Self.widthStep - barRoom - fixed
      - 2 * AppLayout.Padding.md - TrafficColumns.spacing - TrafficColumns.minimumPathWidth / 2
    return max(0, Int(available / (TrafficSmartCells.width + TrafficColumns.spacing)))
  }

  private var newCollectionFromSelectionAction: NewCollectionFromSelection? {
    let ids = selection.ids
    guard canPersistWorkspaceChanges, canCollect(ids) else { return nil }
    return NewCollectionFromSelection(ids: ids) { newCollectionFromSelection(ids) }
  }

  private func canCollect(_ ids: Set<UUID>) -> Bool {
    ids.contains { trafficStore.untrackedTransaction(byId: $0)?.isUninspectedTunnel == false }
  }

  @ViewBuilder
  private var headerAccessory: some View {
    if transactions.count < totalTransactionCount || filterSummary != nil {
      HStack(spacing: AppLayout.Padding.xs) {
        if transactions.count < totalTransactionCount {
          Text(verbatim: "· \(requestCountLabel)")
            .lineLimit(1)
        }
        if let filterSummary {
          Text(verbatim: "· \(filterSummary)")
            .lineLimit(1)
            .truncationMode(.tail)
        }
      }
      .textCase(nil)
    }
  }

  private var requestCountLabel: String {
    transactions.count < totalTransactionCount
      ? String(localized: "\(String(transactions.count)) / \(String(totalTransactionCount)) requests")
      : String(localized: "\(String(totalTransactionCount)) requests")
  }

  private var list: some View {
    let multiple = selection.multipleRows(in: transactions)
    let dragIDs = multiple.map(\.id)
    let stripes = alternatesRows ? TrafficRowStripes(rowCount: transactions.count, sort: sort) : nil
    let inline = tools?.showsMarkerLines(in: sort) == true
    let waiting = inline ? tools?.waitingMarker : nil
    let opened = openedRow
    return ScrollView {
      LazyVStack(spacing: 0) {
        if let tools, let waiting, !sort.ascending {
          TrafficMarkerLine(tools: tools, marker: waiting, count: 0, ascending: false, save: nil)
        }
        ForEach(transactions.enumerated(), id: \.element.id) { index, transaction in
          let row = transactionRow(
            transaction,
            isShaded: stripes?.isShaded(at: index) ?? false,
            multiple: multiple,
            dragIDs: dragIDs,
          )
          VStack(spacing: 0) {
            if inline, let tools, let entry = tools.layout.entries[transaction.id], tools.markers.indices.contains(entry.index) {
              let marker = tools.markers[entry.index]
              let line = TrafficMarkerLine(
                tools: tools,
                marker: marker,
                count: entry.count,
                ascending: sort.ascending,
                save: saveSegment,
              )
              if sort.ascending {
                line
              }
              row
              if !sort.ascending {
                line
              }
            } else {
              row.overlay(alignment: sort.ascending ? .top : .bottom) {
                if inline, let tools {
                  TrafficMarkerGap(tools: tools, row: transaction, ascending: sort.ascending)
                }
              }
            }
          }
          .modifier(TrafficRowPlaceReport(
            row: transaction.id,
            isNeeded: transaction.id == opened || transaction.id == selection.cursorID,
            placement: placement,
          ))
        }
        if let tools, let waiting, sort.ascending {
          TrafficMarkerLine(tools: tools, marker: waiting, count: 0, ascending: true, save: nil)
        }
      }
      .padding(.trailing, barRoom - scrollbarWidth)
      .frame(maxWidth: .infinity, alignment: .topLeading)
      .scrollTargetLayout()
      .background { TrafficListScrollerAnchor(scroller: placement.scroller) }
    }
    .focusable()
    .holdsKeyboard($isListFocused)
    .focusEffectDisabled()
    .onChange(of: peek?.item?.id) { old, new in
      if old != nil, new == nil {
        isListFocused = true
      }
    }
    .onChange(of: store.queue.timesClosedByHand) { queueClosedByHand() }
    .onScrollGeometryChange(for: CGFloat.self) { geometry in
      TrafficColumns.scrollbarWidth(container: geometry.containerSize.width, content: geometry.contentSize.width)
    } action: { _, width in
      scrollbarWidth = width
    }
    .onReceive(NotificationCenter.default.publisher(for: NSScroller.preferredScrollerStyleDidChangeNotification)) { _ in
      scrollerStyle = NSScroller.preferredScrollerStyle
    }
    .accessibilityLabel("Traffic requests")
    .modifier(TrafficScrollTracking(
      rows: transactions,
      revision: projectionRevision,
      openedRow: openedRow,
      cursorRow: selection.cursorID,
      sort: sort,
      tools: tools,
      placement: placement,
      moveSelection: arrowPressed,
      moveSelectionToEdge: moveSelection,
      position: placement.start,
    ))
    .onChange(of: tools?.jump?.token) {
      guard let id = tools?.jump?.id, transactions.contains(where: { $0.id == id }) else { return }
      transactionRowTapped(id, behavior: .replace)
    }
    .modifier(TrafficListKeys(
      rows: transactions,
      store: store,
      placement: placement,
      selection: listSelection,
      selectionChanged: selectionChanged,
    ))
    .modifier(TrafficPairSelection(store: store, placement: placement, selection: listSelection))
    .pageList(.allTraffic, isActive: !store.queue.isPresented, focus: $isListFocused, enter: listEntered)
  }

  private func transactionRow(
    _ transaction: HttpTransaction,
    isShaded: Bool,
    multiple: [HttpTransaction],
    dragIDs: [UUID],
  ) -> some View {
    let isSelected = selection.ids.contains(transaction.id)
    let sender = devices?.label(for: transaction)
    return TrafficTransactionRow(
      transaction: transaction,
      compact: usesCompactColumns,
      client: sender,
      columns: columns,
    )
    .padding(.horizontal, AppLayout.Padding.md)
    .padding(.vertical, 4)
    .frame(maxWidth: .infinity, alignment: .leading)
    .contentShape(Rectangle())
    .background {
      TrafficRowBackground(
        transaction: transaction,
        isSelected: isSelected,
        isListFocused: isListFocused,
        isShaded: isShaded,
      )
    }
    .overlay(alignment: .bottom) {
      if !alternatesRows {
        Divider().allowsHitTesting(false)
      }
    }
    .onPress { rowPressed(transaction.id, $0) } clicked: { rowClicked(transaction, $0) } ended: { placement.rowLetGo() }
    .modifier(CapturedRequestDragSource(
      transaction: transaction,
      ids: isSelected && !dragIDs.isEmpty ? dragIDs : [transaction.id],
      spaceID: store.activeSpaceId,
      canSave: store.access.canPersistWorkspaceChanges,
    ))
    .contextMenu {
      TrafficRowMenu(
        transaction: transaction,
        targets: selection.menuTargets(for: transaction, multiple: multiple),
        sender: sender,
        links: links,
        store: store,
        selection: listSelection,
        ruleDraft: $ruleDraft,
      )
    }
    .accessibilityAddTraits(isSelected ? .isSelected : [])
    .accessibilityAction { transactionRowTapped(transaction.id, behavior: .replace) }
    .accessibilityAction(named: "Start Marker Here") { tools?.addMarker(startingAt: transaction) }
    .accessibilityAction(named: "Preview") { peek?.present(transaction, at: nil) }
    .modifier(CompareRowAction(rows: multiple, row: transaction.id, isSelected: isSelected, store: store))
  }

  private func rowPressed(_ id: UUID, _ press: Press) {
    placement.rowPressed()
    guard let behavior = TrafficListSelectionModel.Behavior(press.modifiers) else { return }
    isListFocused = true
    selection.press(id, behavior: behavior, orderedIDs: transactions.lazy.map(\.id))
    selectionChangedInPlace()
  }

  private func rowClicked(_ transaction: HttpTransaction, _ press: Press) {
    switch TrafficListSelectionModel.Behavior(press.modifiers) {
    case .replace:
      if !store.isDockOpen {
        SecondClickGuard.shared.start()
      }
      transactionRowTapped(transaction.id, behavior: .replace)

    case .toggle, .extend:
      selectionChanged(to: selection.ids)

    case nil:
      peek?.present(transaction, at: press.location(in: .named("trafficPeekCanvas")))
    }
  }

  private func transactionRowTapped(_ id: UUID, behavior: TrafficListSelectionModel.Behavior) {
    isListFocused = true
    selection.select(
      id,
      behavior: behavior,
      orderedIDs: transactions.lazy.map(\.id),
    )
    selectionChanged(to: selection.ids)
  }

  private func queueClosedByHand() {
    guard !store.queue.isPresented, !NSApp.isWritingMessage else { return }
    isListFocused = true
  }

  private func arrowPressed(by offset: Int, extending: Bool, from start: UUID?) -> UUID? {
    guard let next = listSelection.deletedPlace?.row(by: offset, in: transactions.lazy.map(\.id)) else {
      return moveSelection(by: offset, extending: extending, from: start)
    }
    selection.synchronize(with: next)
    selectionChanged(to: selection.ids)
    return next
  }

  private func moveSelection(by offset: Int, extending: Bool, from start: UUID?) -> UUID? {
    let row = selection.move(
      by: offset,
      extending: extending,
      orderedIDs: transactions.lazy.map(\.id),
      fallbackID: start,
    )
    if row != nil {
      selectionChanged(to: selection.ids)
    }
    return row
  }

  private func moveSelection(to edge: VerticalEdge, extending: Bool) -> UUID? {
    let row = selection.move(to: edge, extending: extending, orderedIDs: transactions.lazy.map(\.id))
    if row != nil {
      selectionChanged(to: selection.ids)
    }
    return row
  }

  private func listEntered() {
    if selection.ids.isEmpty {
      _ = moveSelection(by: 1, extending: false, from: placement.startRow(in: transactions.lazy.map(\.id)))
    }
  }

  private func selectionChanged(to ids: Set<UUID>) {
    if
      ids.count == 1,
      ids.first != selectedTransactionId || !store.isDockOpen || store.selectedPair != nil ||
      store.hiddenSelection != nil {
      store.send(.selectionChanged(ids.first))
    } else if ids.isEmpty, selectedTransactionId != nil {
      store.send(.selectionChanged(nil), animation: DetailPresentation.dockSpring)
    } else if ids.count > 1, selectedTransactionId != nil, !store.isDockOpen {
      store.send(.selectionChanged(nil))
    } else if ids.count > 1 {
      store.send(.severalRowsSelected)
    }
  }

  private func selectionChangedInPlace() {
    guard !store.isDockOpen, selection.ids.count == 1, let id = selection.ids.first else {
      return selectionChanged(to: selection.ids)
    }
    if id != selectedTransactionId {
      store.send(.selectedWithoutOpening(id))
    }
  }

  private func newCollectionFromSelection(_ ids: Set<UUID>) {
    saveCollection(transactions.filter { ids.contains($0.id) }, bodies: bodies, store: store)
  }
}

private struct TrafficSelectionSync: ViewModifier {
  private struct Detail: Equatable {
    let row: UUID?
    let isOpen: Bool
    let landings: Int
    let selection: TrafficListSelectionModel

    init(_ store: StoreOf<TrafficFeature>, selection: TrafficListSelectionModel) {
      row = store.selectedTransactionId
      isOpen = store.isDockOpen
      landings = store.landings
      self.selection = selection
    }
  }

  let store: StoreOf<TrafficFeature>
  let selection: TrafficListSelection
  let tools: TrafficTools?

  func body(content: Content) -> some View {
    content
      .onAppear {
        if selection.model.ids.isEmpty {
          selection.model.synchronize(with: store.selectedTransactionId)
        }
      }
      .onDisappear { tools?.listSelection = .init() }
      .onChange(of: selection.model, initial: true) { tools?.listSelection = selection.model }
      .onChange(of: Detail(store, selection: selection.model), detailChanged)
  }

  private func detailChanged(from old: Detail, to new: Detail) {
    guard new.row != old.row || new.isOpen != old.isOpen else { return }
    guard new.landings == old.landings else { return }
    if let pair = store.comparison, pair.ids == new.selection.ids {
      return
    }
    if new.selection.ids.count > 1 {
      guard new.selection == old.selection else { return }
      if !new.isOpen, !old.isOpen || new.row == old.row {
        if new.row != nil {
          store.send(.selectionChanged(nil))
        }
        return
      }
      if new.isOpen, !old.isOpen {
        return
      }
    }
    let ids: Set<UUID> = new.row.map { [$0] } ?? []
    if selection.model.ids != ids {
      selection.model.synchronize(with: new.row)
    }
  }
}

struct TrafficRowBackground: View {
  static let stripWidth: CGFloat = 3

  let transaction: HttpTransaction
  let isSelected: Bool
  let isListFocused: Bool
  let isShaded: Bool

  var body: some View {
    let highlight = transaction.highlightColor?.color
    fill(highlight)
      .overlay(alignment: .leading) {
        if let highlight {
          highlight.frame(width: Self.stripWidth)
        }
      }
  }

  @ViewBuilder
  private func fill(_ highlight: Color?) -> some View {
    if isSelected {
      Color.accentColor.opacity(isListFocused ? 0.18 : 0.1)
    } else if let highlight {
      highlight.opacity(0.14)
        .background {
          if isShaded {
            TrafficRowStripes.shade
          }
        }
    } else if isShaded {
      TrafficRowStripes.shade
    }
  }
}

struct TrafficRowMenu: View {
  let transaction: HttpTransaction
  let targets: [HttpTransaction]
  let sender: TrafficClient?
  let links: TrafficPageLinks?
  let store: StoreOf<TrafficFeature>
  let selection: TrafficListSelection
  @Binding var ruleDraft: TransactionRuleDraft?
  @Environment(TrafficPeek.self) private var peek: TrafficPeek?
  @Environment(TrafficTools.self) private var tools: TrafficTools?
  @Environment(TrafficUndo.self) private var trafficUndo: TrafficUndo?
  @Environment(\.inspectedHosts) private var inspectedHosts
  @Environment(\.trafficBodyLoader) private var bodies

  var body: some View {
    CompareMenuItem(rows: targets, clicked: transaction, store: store)
    openingItems
    copyItems
    Divider()
    sendingItems
    Divider()
    rowItems
    Divider()
    if let links {
      TrafficPageItems(request: transaction, sender: sender, links: links)
      Divider()
    }
    if let tools {
      diagnosticItems(tools)
      Divider()
    }
    Button(
      isForSeveral ? "Delete \(targets.count.formatted()) Requests" : "Delete",
      role: .destructive,
      action: deleteButtonTapped,
    )
    .disabled(trafficUndo == nil)
  }

  @ViewBuilder
  private var openingItems: some View {
    let tunnelHost = transaction.isUninspectedTunnel ? transaction.url.host(percentEncoded: false) : nil
    if let peek {
      Button("Preview") { peek.present(transaction, at: nil) }
        .disabled(isForSeveral)
    }
    if let tunnelHost {
      Button("Inspect This Host") { inspectedHosts.add(tunnelHost) }
        .disabled(isForSeveral || !inspectedHosts.canAdd(tunnelHost))
    }
    if peek != nil || tunnelHost != nil {
      Divider()
    }
  }

  @ViewBuilder
  private var copyItems: some View {
    TransactionCopyItems(targets) { bodies.then($0, $1) }
    Menu(isForSeveral ? "Copy \(targets.count.formatted()) Requests as" : "Copy as") {
      Group {
        Button("Request Headers") { TransactionCopyService.copyRequestHeaders(transaction) }
        Button("Request Cookies") { TransactionCopyService.copyRequestCookies(transaction) }
        Button("Request Body") {
          bodies.then(transaction) { transaction in
            Task { await TransactionCopyService.copyRequestBody(transaction) }
          }
        }
        .disabled(transaction.bodiesLoaded ? transaction.requestBody == nil : !transaction.hasRequestBody)
        Divider()
        Button("Response Headers") { TransactionCopyService.copyResponseHeaders(transaction) }
          .disabled(transaction.responseHeaders == nil)
        Button("Response Set-Cookie") { TransactionCopyService.copyResponseCookies(transaction) }
          .disabled(transaction.responseHeaders == nil)
        Button("Response Body") {
          bodies.then(transaction) { transaction in
            Task { await TransactionCopyService.copyResponseBody(transaction) }
          }
        }
        .disabled(transaction.bodiesLoaded ? transaction.responseBody == nil : !transaction.hasResponseBody)
      }
      .disabled(isForSeveral)
      Divider()
      Button("Markdown Table") { TransactionCopyService.copyAsMarkdownTable(targets) }
      Button("CSV") { TransactionCopyService.copyAsCSV(targets) }
    }
  }

  @ViewBuilder
  private var sendingItems: some View {
    TransactionSendingItems(
      targets,
      store: store,
      origin: { .menu(openedRow: store.selectedTransactionId) },
      withBodies: { bodies.then($0, $1) },
    )
    if store.access.canPersistWorkspaceChanges, targets.contains(where: { !$0.isUninspectedTunnel }) {
      Button("New Collection from Selection") {
        saveCollection(targets, bodies: bodies, store: store)
      }
      .keyboardShortcut("n", modifiers: [.command, .control])
    }
  }

  @ViewBuilder
  private var rowItems: some View {
    if store.access.canPersistWorkspaceChanges {
      if isForSeveral {
        Button("Create Rule") {
        }
        .disabled(true)
      } else {
        TransactionRuleMenu(
          transaction: transaction,
          access: store.access,
          spaceId: store.activeSpaceId,
          showsIcons: false,
          draft: $ruleDraft,
        )
        .labelStyle(.titleOnly)
      }
    }
    TrafficHighlightMenu(transactions: targets)
    if let tools {
      Button("Start Marker Here") { tools.addMarker(startingAt: transaction) }
        .disabled(isForSeveral)
    }
  }

  @ViewBuilder
  private func diagnosticItems(_ tools: TrafficTools) -> some View {
    Button("Why This Rule?") { tools.destination = .rules(transaction) }
      .disabled(isForSeveral)
    Button("Debug Snapshot…") { tools.destination = .report(transaction) }
      .disabled(isForSeveral)
  }

  private var isForSeveral: Bool {
    targets.count > 1
  }

  private func deleteButtonTapped() {
    let ids = Set(targets.map(\.id))
    selection.willDelete(ids, from: (tools?.listedRows ?? []).lazy.map(\.id))
    trafficUndo?.delete(ids)
  }
}

@MainActor
private func saveCollection(
  _ targets: [HttpTransaction],
  bodies: TrafficBodyLoader,
  store: StoreOf<TrafficFeature>,
) {
  let selected = targets.filter { !$0.isUninspectedTunnel }
  Task {
    let requests = await bodies.load(selected).map(RepeatableRequest.init(from:))
    store.send(.newCollectionFromSelectionTapped(requests))
  }
}
