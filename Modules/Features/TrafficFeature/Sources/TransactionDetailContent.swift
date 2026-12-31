import AlertUI
import ButtonsUI
import ComposableArchitecture
import DesignTokens
import LensFoundation
import MethodBadgeUI
import ProxyEngine
import Sharing
import SwiftUI
import TabStripUI
import ThemeUI
import TooltipUI
import TransactionDetailUI

public struct TransactionDetailContent: View {
  let transaction: HttpTransaction
  let store: StoreOf<TrafficFeature>
  @Binding var tab: DetailTabChoice
  @Binding var sections: DetailSections
  @Binding var sheets: DetailSheets
  var onClose: (() -> Void)?
  var showsIdentityBar = true

  @Environment(TrafficStore.self) private var trafficStore: TrafficStore?
  @Environment(\.duplicateCallContext) private var duplicateCallContext
  @Environment(BreakpointEngine.self) private var breakpointEngine: BreakpointEngine?
  @Environment(\.lensChatActions) private var chat

  private func showFirstCall(_ id: UUID) {
    if duplicateCallContext?.isLive == false {
      store.send(.selectionChanged(id))
    } else {
      store.send(.showFirstCallTapped(id))
    }
  }

  public init(
    transaction: HttpTransaction,
    store: StoreOf<TrafficFeature>,
    tab: Binding<DetailTabChoice>,
    sections: Binding<DetailSections>,
    sheets: Binding<DetailSheets>,
    onClose: (() -> Void)? = nil,
    showsIdentityBar: Bool = true,
  ) {
    self.transaction = transaction
    self.store = store
    _tab = tab
    _sections = sections
    _sheets = sheets
    self.onClose = onClose
    self.showsIdentityBar = showsIdentityBar
  }

  @Environment(ThemeManager.self) private var theme: ThemeManager?
  @Environment(\.lensThemePalette) private var palette
  @Environment(\.trafficBodyLoader) private var bodies
  @Environment(\.inspectedHosts) private var inspectedHosts
  @Shared(.appStorage(TrafficPreferenceKey.detailSideBySide)) private var prefersSideBySide = true

  @State private var isNarrow = false

  private var sideBySide: Bool {
    showsIdentityBar && prefersSideBySide
  }

  private var shownTab: DetailTab {
    tab[isWebSocket: transaction.isWebSocket, sideBySide: sideBySide]
  }

  public var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if showsIdentityBar {
        identityBar

        Divider()
      }

      if let duplicateOf = transaction.duplicateOf {
        DuplicateCallNotice(
          transaction: transaction,
          original: duplicateCallContext.map { $0.call(duplicateOf) }
            ?? trafficStore?.existingTransaction(byId: duplicateOf),
          onShow: { showFirstCall(duplicateOf) },
        )
        Divider()
      }
      if let group = transaction.nPlusOneGroup {
        NPlusOneNotice(
          transaction: transaction,
          calls: duplicateCallContext.map { $0.nPlusOne(group) }
            ?? (trafficStore?.nPlusOneCalls(in: group) ?? []),
          onShow: { showFirstCall($0) },
        )
        Divider()
      }

      tabStrip

      Divider()

      tabBody
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
    .environment(\.saveAsVariable, SaveAsVariableAction(saveAsVariable))
    .onChange(of: transaction.id, initial: true) { $sections.update(for: transaction) }
  }

  private func saveAsVariable(_ selection: TrafficValueSelection) {
    sheets.variable = Store(
      initialState: SaveTrafficVariable.State(
        pick: TrafficVariablePick(selection, in: transaction),
        spaceID: store.activeSpaceId,
        canEditSources: store.access.canPersistWorkspaceChanges,
      )
    ) {
      SaveTrafficVariable()
    }
  }

  private var identityBar: some View {
    HStack(spacing: AppLayout.Padding.sm) {
      requestIdentity
      if let status = RequestStatus(transaction, isPaused: breakpointEngine?.holds(transaction) == true) {
        RequestStatusPill(status: status, isCompact: isCompact)
          .layoutPriority(1)
      }
      trailingActions
        .fixedSize()
    }
    .padding(.horizontal, AppLayout.Padding.md)
    .padding(.vertical, AppLayout.Padding.sm)
    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
    .onGeometryChange(for: Bool.self) { $0.size.width < Self.compactWidth } action: { isNarrow = $0 }
  }

  private static let compactWidth: CGFloat = 800

  private var isCompact: Bool {
    isNarrow || chat != nil
  }

  private var requestIdentity: some View {
    HStack(spacing: AppLayout.Padding.sm) {
      MethodBadge(method: transaction.isWebSocket ? "WS" : transaction.method)
        .fixedSize()
      HStack(spacing: AppLayout.Padding.xs) {
        VStack(alignment: .leading, spacing: 2) {
          Text(pathText).font(.appBody.weight(.semibold))
          Text(transaction.url.host(percentEncoded: false) ?? transaction.host)
            .font(.appCaption)
            .foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .truncationMode(.middle)
        .lensTooltip(verbatim: transaction.url.absoluteString)

        copyMenu
      }
      .frame(minWidth: 100, maxWidth: .infinity, alignment: .leading)
    }
    .contentShape(Rectangle())
    .contextMenu { copyItems }
  }

  @ViewBuilder
  private var copyItems: some View {
    Button("Copy URL", systemImage: "doc.on.doc") { TransactionCopyService.copyURL(transaction) }
    Button("Copy Method and Path", systemImage: "chevron.left.forwardslash.chevron.right") {
      TransactionCopyService.copyMethodAndPath(transaction)
    }
    if !transaction.isUninspectedTunnel {
      Button("Copy Method and Path with :id", systemImage: "number") {
        TransactionCopyService.copyMethodAndPathPattern(transaction)
      }
    }
    Button("Copy as cURL", systemImage: "terminal") { bodies.then(transaction, TransactionCopyService.copyCURL) }
  }

  private var copyMenu: some View {
    Menu {
      copyItems
    } label: {
      Image(systemName: "doc.on.doc")
        .font(.system(size: AppLayout.IconSize.sm))
        .foregroundStyle(.secondary)
        .frame(width: 22, height: 22)
        .contentShape(Rectangle())
    }
    .menuStyle(.button)
    .buttonStyle(.plain)
    .menuIndicator(.hidden)
    .fixedSize()
    .hoverHighlight()
    .lensTooltip("Copy")
    .accessibilityLabel("Copy request")
    .accessibilityIdentifier("transactionCopyMenu")
  }

  private var pathText: String {
    let path = transaction.url.path
    let query = transaction.url.query.map { "?\($0)" } ?? ""
    return (path.isEmpty ? "/" : path) + query
  }

  private var trailingActions: some View {
    HStack(spacing: AppLayout.Padding.xs) {
      if let chat, transaction.connectionState == .completed, !transaction.isUninspectedTunnel {
        Button("Attach request", systemImage: "paperclip") {
          chat.perform(transaction.id, .attach)
        }
        .buttonStyle(.lensQuiet)
        .lensTooltip("Attach request")
        .accessibilityIdentifier("transactionChatAttach")
        .disabled(!chat.canSend)

        if !transaction.isWebSocket, store.access != .unavailable {
          Button("Mock once", systemImage: "square.3.layers.3d") {
            chat.perform(transaction.id, .mockOnce)
          }
          .buttonStyle(.lensQuiet)
          .allowsWindowActivationEvents(false)
          .lensTooltip("Mock once")
          .accessibilityIdentifier("transactionChatMock")
          .disabled(!chat.canSend)
        }
      }

      if transaction.isUninspectedTunnel, let host = transaction.url.host(percentEncoded: false) {
        Button {
          inspectedHosts.add(host)
        } label: {
          Label("Inspect Host", systemImage: "lock.open")
        }
        .buttonStyle(.lensQuiet)
        .allowsWindowActivationEvents(false)
        .disabled(!inspectedHosts.canAdd(host))
        .lensTooltip(inspectedHosts.explanation(for: host))
        .accessibilityIdentifier("transactionInspectHost")
      }

      if store.access != .unavailable, transaction.canBeRepeated {
        Button {
          let space = store.activeSpaceId
          bodies.then(transaction) { openInCollections($0, space: space, store: store) }
        } label: {
          Label("Open in Collections", systemImage: "folder")
        }
        .buttonStyle(.lensQuiet)
        .lensTooltip("Open in Collections")
        .accessibilityIdentifier("transactionOpenInCollections")
      }

      Button {
        bodies.then(transaction) { store.send(.editAndRepeatButtonTapped(RepeatableRequest(from: $0))) }
      } label: {
        Label("Edit and Repeat", systemImage: "square.and.pencil")
      }
      .buttonStyle(.lensQuiet)
      .disabled(!transaction.canBeRepeated)
      .lensTooltip("Edit and Repeat", shortcut: "⌘E")
      .accessibilityIdentifier("transactionEditRepeat")

      TransactionRuleMenu(
        transaction: transaction,
        access: store.access,
        spaceId: store.activeSpaceId,
        draft: $sheets.ruleDraft,
      )
      .menuStyle(.button)
      .buttonStyle(.lensQuiet)
      .fixedSize()
      .lensTooltip(transaction.method == "CONNECT"
        ? "Rules apply to HTTP requests inside the tunnel, not the CONNECT tunnel itself"
        : "Create a rule using this request's URL and method")

      moreMenu

      closeButton
    }
    .labelStyle(DockActionLabelStyle(compact: isCompact))
  }

  private struct DockActionLabelStyle: LabelStyle {
    let compact: Bool

    @ViewBuilder
    func makeBody(configuration: Configuration) -> some View {
      if compact {
        Label(configuration).labelStyle(.iconOnly)
      } else {
        Label(configuration).labelStyle(.automatic)
      }
    }
  }

  private var closeButton: some View {
    Button {
      onClose?()
    } label: {
      Image(systemName: "xmark")
        .font(.system(size: AppLayout.IconSize.sm, weight: .medium))
        .foregroundStyle(.secondary)
        .frame(width: 22, height: 22)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .hoverHighlight()
    .lensTooltip("Close")
    .accessibilityLabel("Close request details")
  }

  private var moreMenu: some View {
    Menu {
      let repeatItem = store.repeatItem
      copyItems
      Divider()
      Button(catalogText(repeatItem.title), systemImage: "arrow.clockwise") {
        let origin = duplicateCallContext?.isLive == false ? RepeatOrigin.session : .menu(openedRow: transaction.id)
        bodies.then(transaction) { store.send(.repeatButtonTapped(RepeatableRequest(from: $0), from: origin)) }
      }
      .disabled(!transaction.canBeRepeated || !repeatItem.isReady)
      if store.access.canPersistWorkspaceChanges {
        Button("Save to Collection", systemImage: "square.and.arrow.down") {
          bodies.then(transaction) { store.send(.saveRequestButtonTapped(RepeatableRequest(from: $0))) }
        }
      }
    } label: {
      Image(systemName: "ellipsis")
        .font(.system(size: AppLayout.IconSize.sm, weight: .medium))
        .foregroundStyle(.secondary)
        .frame(width: 22, height: 22)
        .contentShape(Rectangle())
    }
    .menuStyle(.button)
    .buttonStyle(.plain)
    .menuIndicator(.hidden)
    .fixedSize()
    .hoverHighlight()
    .lensTooltip("Copy or repeat request")
    .accessibilityLabel("More request actions")
  }

  private var tabStrip: some View {
    let tabs = DetailTab.visible(isWebSocket: transaction.isWebSocket, sideBySide: sideBySide)
    return DetailTabRow(
      numbers: showsIdentityBar ? DetailNumbers(transaction) : nil,
      titles: tabs.map { tabTitle($0) },
    ) {
      LensTabStrip(
        items: tabs,
        selection: $tab[isWebSocket: transaction.isWebSocket, sideBySide: sideBySide],
        title: tabTitle,
      )
    } buttons: {
      if showsIdentityBar {
        stripButtons
      }
    }
  }

  private var stripButtons: some View {
    HStack(spacing: AppLayout.Padding.sm) {
      if !transaction.appliedRules.isEmpty {
        AppliedRulesButton(rules: transaction.appliedRules)
      }
      sideBySideButton
    }
  }

  private func tabTitle(_ item: DetailTab) -> String {
    switch item {
    case .request: showsIdentityBar ? String(localized: "Request") : String(localized: "Actual Request")

    case .response: String(localized: "Response")

    case .requestAndResponse: String(localized: "Request and Response")

    case .messages: String(localized: "Messages (\(String(transaction.webSocketMessageCount)))")

    case .timeline: String(localized: "Timeline")
    }
  }

  private var sideBySideButton: some View {
    Button {
      sideBySideButtonTapped()
    } label: {
      Image(systemName: "rectangle.split.2x1")
        .font(.system(size: AppLayout.IconSize.sm, weight: .medium))
        .foregroundStyle(
          sideBySide ? AnyShapeStyle(theme?.palette.fillAccent ?? palette.fillAccent) : AnyShapeStyle(.secondary)
        )
        .frame(width: 22, height: 22)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .hoverHighlight()
    .lensTooltip("Show request and response side by side")
    .accessibilityLabel("Show request and response side by side")
    .accessibilityAddTraits(sideBySide ? .isSelected : [])
    .accessibilityIdentifier("transactionSideBySide")
  }

  private func sideBySideButtonTapped() {
    $prefersSideBySide.withLock { $0.toggle() }
    if sideBySide {
      tab[isWebSocket: transaction.isWebSocket, sideBySide: sideBySide] = .requestAndResponse
    }
  }

  @ViewBuilder
  private var tabBody: some View {
    switch shownTab {
    case .request:
      RequestPane(transaction: transaction, sections: $sections)

    case .response:
      responsePane(compact: false)

    case .requestAndResponse:
      TransactionSideBySidePane(transaction: transaction, sections: $sections) {
        responsePane(compact: true)
      }

    case .messages:
      WebSocketMessagesView(transaction: transaction)
        .id(transaction.id)

    case .timeline:
      TimelinePane(transaction: transaction)
    }
  }

  @ViewBuilder
  private func responsePane(compact: Bool) -> some View {
    if transaction.isUninspectedTunnel, transaction.connectionState != .failed {
      UninspectedConnectionNotice(host: transaction.url.host(percentEncoded: false))
    } else {
      ResponsePane(transaction: transaction, sections: $sections, compact: compact)
    }
  }
}

public enum DetailTab: String, Identifiable, CaseIterable, Sendable {
  case request
  case response
  case requestAndResponse
  case messages
  case timeline

  public var id: String {
    rawValue
  }

  public static func visible(isWebSocket: Bool, sideBySide: Bool) -> [DetailTab] {
    var tabs: [DetailTab] = sideBySide ? [.requestAndResponse] : [.request, .response]
    if isWebSocket {
      tabs.append(.messages)
    }
    tabs.append(.timeline)
    return tabs
  }

  public func resolved(isWebSocket: Bool, sideBySide: Bool) -> DetailTab {
    switch self {
    case .request, .response:
      sideBySide ? .requestAndResponse : self

    case .requestAndResponse:
      sideBySide ? self : .response

    case .messages:
      isWebSocket ? self : DetailTab.response.resolved(isWebSocket: false, sideBySide: sideBySide)

    case .timeline:
      self
    }
  }
}

public struct DetailTabChoice: Equatable, Sendable {
  private var webSocketTab: DetailTab = .messages
  private var requestTab: DetailTab = .response
  private var isOnTimeline = false

  public init(_ tab: DetailTab = .response) {
    self.tab = tab
  }

  public var tab: DetailTab {
    get { isOnTimeline ? .timeline : requestTab }
    set {
      isOnTimeline = newValue == .timeline
      if !isOnTimeline {
        requestTab = newValue
      }
    }
  }

  subscript(isWebSocket isWebSocket: Bool, sideBySide sideBySide: Bool) -> DetailTab {
    get {
      let chosen = isWebSocket && !isOnTimeline ? webSocketTab : tab
      return chosen.resolved(isWebSocket: isWebSocket, sideBySide: sideBySide)
    }
    set {
      if isWebSocket, newValue != .timeline {
        isOnTimeline = false
        webSocketTab = newValue
      } else {
        tab = newValue
      }
    }
  }
}
