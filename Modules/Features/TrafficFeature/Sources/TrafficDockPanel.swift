import AlertUI
import BreakpointInterceptUI
import BreakpointQueueFeature
import ComposableArchitecture
import DesignTokens
import DockUI
import LensFoundation
import MotionUI
import ProxyEngine
import SwiftUI
import TransactionDetailUI
import WorkspaceChromeUI

public enum TrafficDockDetail {
  case transaction(HttpTransaction)
  case comparison(older: HttpTransaction, newer: HttpTransaction)
  case interception(BreakpointInterception)
}

public struct TrafficDockPanel<List: View>: View {
  @Bindable var store: StoreOf<TrafficFeature>
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(BreakpointEngine.self) private var breakpointEngine
  @Environment(TrafficContentSearch.self) private var contentSearch: TrafficContentSearch?
  @Environment(\.duplicateCallContext) private var duplicateCallContext
  @Environment(PageKeyboard.self) private var keyboard: PageKeyboard?

  // SwiftUI: moving the list in or out of a container rebuilds it and loses its scroll position.
  private let resolveDetail: () -> TrafficDockDetail?
  private let comparison: ((HttpTransaction, HttpTransaction) -> AnyView)?
  private let differences: ((HttpTransaction, HttpTransaction) -> AnyView)?
  let spaceTint: Color
  let hasDock: Bool
  let onClose: () -> Void
  @ViewBuilder let list: List

  public init(
    store: StoreOf<TrafficFeature>,
    detail: @autoclosure @escaping () -> TrafficDockDetail?,
    hasDock: Bool = true,
    spaceTint: Color,
    onClose: @escaping () -> Void,
    comparison: ((HttpTransaction, HttpTransaction) -> AnyView)? = nil,
    differences: ((HttpTransaction, HttpTransaction) -> AnyView)? = nil,
    @ViewBuilder list: () -> List,
  ) {
    self.store = store
    resolveDetail = detail
    self.hasDock = hasDock
    self.spaceTint = spaceTint
    self.onClose = onClose
    self.comparison = comparison
    self.differences = differences
    self.list = list()
  }

  @State private var edgeDrag: DockEdgeDrag?
  @State private var phase: DockPhase = .unknown
  @State private var lastPage: DockPage?
  @State private var placement: TrafficListPlacement = .init()
  @State private var peek: TrafficPeek = .init()
  @State private var tools: TrafficTools = .init()
  @State private var breakpointEditorStore: BreakpointQueueEditorStore = .init()
  @State private var transactionDetailTab: DetailTabChoice = {
    #if DEBUG
    if
      ProcessInfo.processInfo.environment["LENS_FIGMA_CAPTURE"] == "1",
      let value = ProcessInfo.processInfo.environment["LENS_FIGMA_DETAIL_TAB"],
      let tab = DetailTab(rawValue: value) {
      return DetailTabChoice(tab)
    }
    #endif
    return DetailTabChoice()
  }()

  @State private var transactionDetailSections: DetailSections = .init()
  @State private var transactionDetailSheets: DetailSheets = .init()

  private func comparisonView(for item: TrafficPeek.Item, detail: TrafficDockDetail?) -> AnyView? {
    guard
      let selected = openedRequest(in: detail), selected.id != item.transaction.id,
      !selected.isUninspectedTunnel, !item.transaction.isUninspectedTunnel,
      [selected, item.transaction].allSatisfy({ $0.connectionState == .completed || $0.connectionState == .failed })
    else { return nil }
    return comparison?(selected, item.transaction)
  }

  private func openedRequest(in detail: TrafficDockDetail?) -> HttpTransaction? {
    switch detail {
    case let .transaction(request): request
    case let .comparison(older, newer): older.id == store.selectedTransactionId ? older : newer
    case .interception, nil: nil
    }
  }

  public var body: some View {
    let detail = resolveDetail()
    GeometryReader { proxy in
      let showDetail = detail != nil
      let height = proxy.size.height
      let cardsHeight = max(height - DockPanelLayout.handleHeight, 0)
      let drag = showDetail && edgeDrag?.isOver == true ? nil : edgeDrag

      let range = DockGeometry.range(
        in: cardsHeight,
        minDock: DockPanelLayout.minDetailHeight,
        minPage: DockPanelLayout.minListHeight,
      )
      let detailHeight = drag?.height ?? range.fitted(cardsHeight * store.dockHeightFraction)
      let covered = min(detailHeight + DockPanelLayout.handleHeight, height)
      let page = DockPage(hasDock: hasDock, landings: store.landings)
      let isOtherPage = lastPage.map { $0 != page } ?? false
      let isMoving = !isOtherPage && phase.isMoving(isOpen: showDetail)

      ZStack(alignment: .bottom) {
        listCard(
          docked: showDetail,
          height: height,
          shape: DockedListShape(
            cornerRadius: DockPanelLayout.cardRadius,
            height: height,
            covered: covered,
            away: showDetail ? 0 : 1,
          ),
          foot: showDetail || isMoving ? covered : 0,
          motion: { setMotion(&$0, isMoving: isMoving, detail: detail) },
        )
        .frame(maxHeight: .infinity, alignment: .top)
        .background {
          Color.clear
            .offset(y: showDetail ? 0 : covered)
            .transaction(value: showDetail) { transaction in
              setMotion(&transaction, isMoving: !isOtherPage, detail: detail)
              if !isOtherPage {
                dockStartsMoving(&transaction, isOpen: showDetail)
              }
            }
        }

        VStack(spacing: 0) {
          PaneEdge(
            .top,
            mark: .grabber,
            length: detailHeight,
            range: range,
            standard: DockGeometry.standardHeight(from: detailHeight, in: cardsHeight, range: range),
            canClose: canDragShut(detail ?? drag?.closedDetail),
            isClosed: !showDetail,
            label: "Resize detail dock",
            identifier: "dockDragHandle",
          ) { change in
            edgeChanged(change, detail: detail, height: detailHeight, range: range, cardsHeight: cardsHeight)
          }
          .frame(height: DockPanelLayout.handleHeight)
          .opacity(showDetail ? 1 : 0)

          ZStack {
            if let shownDetail = detail ?? drag?.closedDetail {
              detailCard(shownDetail, height: detailHeight)
                .opacity(showDetail ? 1 : 0)
                .accessibilityHidden(!showDetail)
                .transition(reduceMotion ? .identity : .opacity)
            }
          }
          .frame(height: detailHeight)
        }
        .geometryGroup()
        .modifier(DockSlide(away: showDetail ? 0 : 1, distance: covered))
        .transaction(value: showDetail) { transaction in
          setMotion(&transaction, isMoving: !isOtherPage, detail: detail)
        }
      }
      .onAppear { phase = showDetail ? .open : .closed }
      .onChange(of: showDetail) {
        if isOtherPage {
          placement.dockArrives()
          phase = showDetail ? .open : .closed
        } else {
          phase = .moving
        }
        if showDetail, edgeDrag?.isOver == true {
          edgeDrag = nil
        }
      }
      .onChange(of: phase) { forgetDragOnceClosed() }
      .onChange(of: page, initial: true) { lastPage = page }
      .onChange(of: covered, initial: true) { placement.dockHeight = covered }
      .disabled(peek.item != nil)
      .allowsHitTesting(peek.item == nil)
      .accessibilityHidden(peek.item != nil)
      .overlay {
        if let item = peek.item {
          TrafficPeekOverlay(peek: peek, item: item, comparison: comparisonView(for: item, detail: detail))
            .environment(\.bodySearchTerms, bodySearchTerms)
            .id(item.id)
            .transition(.identity)
        }
      }
      .coordinateSpace(name: "trafficPeekCanvas")
      .environment(peek)
      .environment(tools)
      .environment(placement)
      .transaction(value: showDetail) { transaction in
        if reduceMotion {
          transaction.animation = nil
        }
      }
    }
    .onChange(of: store.activeSpaceId, initial: true) { _, id in tools.activate(spaceID: id) }
    .onChange(of: breakpointEngine.activeInterceptions.map(\.id), initial: true) { _, activeIds in
      breakpointEditorStore.reconcile(activeIds: Set(activeIds))
    }
    .onExitCommand {
      if peek.item != nil {
        peek.dismiss()
      } else if store.queue.isPresented {
        store.send(.queue(.dismissed), animation: .lensToggle.unlessReduced(reduceMotion))
      } else if detail != nil {
        onClose()
        keyboard?.giveToList()
      }
    }
    .lensAlert(isPresented: $store.repeatError.isPresented) {
      String(localized: "Request Failed")
    } message: {
      store.repeatError ?? ""
    } onPrimary: {
      store.send(.repeatErrorDismissed)
    }
    .detailSheets($transactionDetailSheets, store: store)
  }

  private func setMotion(_ transaction: inout Transaction, isMoving: Bool, detail: TrafficDockDetail?) {
    if !isMoving || reduceMotion {
      transaction.animation = nil
      return
    }
    guard transaction.animation == nil else { return }
    switch detail {
    case .comparison, .transaction: transaction.animation = DetailPresentation.dockSpring
    case .interception, nil: break
    }
  }

  private func dockStartsMoving(_ transaction: inout Transaction, isOpen: Bool) {
    let motion = placement.dockStartsMoving()
    transaction.addAnimationCompletion(criteria: .removed) {
      guard placement.dockStopsMoving(motion) else { return }
      phase = isOpen ? .open : .closed
    }
  }

  private func listCard(
    docked: Bool,
    height: CGFloat,
    shape: DockedListShape,
    foot: CGFloat,
    motion: @escaping (inout Transaction) -> Void,
  ) -> some View {
    list
      .environment(\.dockFoot, foot)
      .frame(height: height, alignment: .top)
      .transaction(value: height) { $0.animation = nil }
      .frame(maxWidth: .infinity)
      .transaction(motion) {
        $0
          .background(docked ? Color.lensBackgroundLower : Color.lensBackgroundDefault, in: shape)
          .clipShape(shape)
          .overlay(shape.strokeBorder(docked ? Color.lensBorderDefault : Color.clear, lineWidth: 0.5))
      }
  }

  private func closeButtonTapped() {
    onClose()
    keyboard?.giveToListOnceFree()
  }

  private func detailCard(_ detail: TrafficDockDetail, height: CGFloat) -> some View {
    Group {
      switch detail {
      case let .transaction(transaction):
        TransactionDetailContent(
          transaction: transaction,
          store: store,
          tab: $transactionDetailTab,
          sections: $transactionDetailSections,
          sheets: $transactionDetailSheets,
          onClose: closeButtonTapped,
        )
        .environment(\.bodySearchTerms, bodySearchTerms)
        .environment(\.bodyReadingPlaces, tools.readingPlaces)
        .onAppear { tools.readingPlaces.textGaveWay = { [weak keyboard] in keyboard?.giveToListOnceFree() } }
        .trafficFields(duplicateCallContext?.isLive == true ? tools : nil, row: transaction)

      case let .comparison(older, newer):
        TrafficComparisonDetail(
          older: older,
          newer: newer,
          headTapped: { tools.jump = .init(id: $0) },
          onClose: closeButtonTapped,
        ) {
          differences?(older, newer)
        }
        .onAppear { keyboard?.giveToListOnceFree() }
        .onChange(of: transactionDetailSheets.isOpen) { keyboard?.giveToListOnceFree() }

      case let .interception(interception):
        BreakpointQueueDetail(
          store: store.scope(state: \.queue, action: \.queue),
          interception: interception,
          editorStore: breakpointEditorStore,
        )
      }
    }
    .frame(maxWidth: .infinity, alignment: .top)
    .frame(height: height, alignment: .top)
    .background(Color.lensBackgroundFloated, in: cardShape)
    .clipShape(cardShape)
    .overlay(cardShape.strokeBorder(spaceTint.opacity(0.45), lineWidth: 1))
  }

  private var bodySearchTerms: BodySearchTerms {
    guard duplicateCallContext?.isLive != false else { return BodySearchTerms() }
    guard let contentSearch else { return BodySearchTerms() }
    return BodySearchTerms(filter: contentSearch.appliedFilter)
  }

  private func canDragShut(_ detail: TrafficDockDetail?) -> Bool {
    switch detail {
    case .comparison, .transaction: true
    case .interception, nil: false
    }
  }

  private func edgeChanged(
    _ change: PaneEdge.Change,
    detail: TrafficDockDetail?,
    height: CGFloat,
    range: PaneRange,
    cardsHeight: CGFloat,
  ) {
    switch change {
    case let .resized(height):
      if let edgeDrag, edgeDrag.closedDetail != nil {
        dockDraggedBack(edgeDrag)
      } else if detail == nil {
        edgeDrag = nil
        return
      }
      edgeDrag = DockEdgeDrag(height: height)

    case .closed:
      guard let detail else { return }
      edgeDrag = DockEdgeDrag(
        height: edgeDrag?.height ?? height,
        closedDetail: detail,
        openedRow: store.selectedTransactionId,
      )
      onClose()

    case .ended:
      if edgeDrag?.closedDetail != nil {
        letGoClosed()
      } else if detail != nil {
        keepHeight { $0 / cardsHeight }
      } else {
        edgeDrag = nil
      }

    case .cancelled:
      edgeDrag = nil

    case .standard:
      keepHeight { DockGeometry.standardFraction(at: $0, in: cardsHeight, range: range) }
    }
  }

  private func dockDraggedBack(_ drag: DockEdgeDrag) {
    guard let row = drag.openedRow else { return }
    let selection = tools.listSelection
    let isListed = tools.listedRows.contains { $0.id == row }
    if case let .comparison(older, newer) = drag.closedDetail {
      let pair = RequestPair(older: older.id, newer: newer.id)
      if selection.ids == pair.ids {
        store.send(.dockDraggedBack(isListed ? row : pair.newer, comparing: pair))
      }
    } else if store.selectedTransactionId == row || selection.ids.count > 1 && isListed {
      store.send(.dockDraggedBack(row, comparing: nil))
    }
  }

  private func keepHeight(as fraction: (CGFloat) -> CGFloat) {
    if let height = edgeDrag?.height, height > 0 {
      store.send(.dockResized(fraction: Double(fraction(height))))
    }
    edgeDrag = nil
  }

  private func letGoClosed() {
    edgeDrag?.isOver = true
    forgetDragOnceClosed()
    keyboard?.giveToListOnceFree()
  }

  private func forgetDragOnceClosed() {
    if phase == .closed, edgeDrag?.isOver == true {
      edgeDrag = nil
    }
  }

  private var cardShape: RoundedRectangle {
    RoundedRectangle(cornerRadius: DockPanelLayout.cardRadius, style: .continuous)
  }
}

private struct DockPage: Equatable {
  let hasDock: Bool
  let landings: Int
}

private enum DockPhase {
  case unknown
  case closed
  case moving
  case open

  func isMoving(isOpen: Bool) -> Bool {
    switch self {
    case .unknown: false
    case .closed: isOpen
    case .moving: true
    case .open: !isOpen
    }
  }
}

private struct DockEdgeDrag {
  var height: CGFloat
  var closedDetail: TrafficDockDetail?
  var openedRow: UUID?
  var isOver = false
}

private struct DockSlide: ViewModifier, Animatable {
  var away: CGFloat
  let distance: CGFloat

  nonisolated var animatableData: CGFloat {
    get { away }
    set { away = newValue }
  }

  func body(content: Content) -> some View {
    content.offset(y: away * distance)
  }
}

private struct DockedListShape: InsettableShape {
  let cornerRadius: CGFloat
  let height: CGFloat
  let covered: CGFloat
  var away: CGFloat
  var inset: CGFloat = 0

  var animatableData: CGFloat {
    get { away }
    set { away = newValue }
  }

  func path(in rect: CGRect) -> Path {
    var rect = rect
    rect.size.height = min(rect.height, max(0, height - covered * (1 - away)))
    return RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
      .inset(by: inset)
      .path(in: rect)
  }

  func inset(by amount: CGFloat) -> DockedListShape {
    var shape = self
    shape.inset += amount
    return shape
  }
}

@MainActor
private enum DockPanelLayout {
  static let handleHeight: CGFloat = 10
  static let cardRadius = AppLayout.CornerRadius.lg
  static let minDetailHeight: CGFloat = 240
  static let minListHeight: CGFloat = 140
}

#if DEBUG
#Preview("Dock · Peek height") {
  TrafficDockPanel(
    store: Store(initialState: TrafficFeature.State()) { TrafficFeature() },
    detail: .transaction(.previewSample),
    spaceTint: Color(appHex: "#3d5bf2") ?? .accentColor,
    onClose: {
    },
  ) {
    Color.lensBackgroundLower.overlay(Text("Traffic List").foregroundStyle(.secondary))
  }
  .frame(width: 940, height: 700)
  .padding()
  .background(Color.lensCanvas)
  .environment(BreakpointEngine())
  .environment(TrafficStore())
}

#Preview("Dock · Expand height") {
  var state = TrafficFeature.State()
  state.$dockHeightFraction.withLock { $0 = DockGeometry.expandFraction }
  return TrafficDockPanel(
    store: Store(initialState: state) { TrafficFeature() },
    detail: .transaction(.previewSample),
    spaceTint: Color(appHex: "#1A8580") ?? .accentColor,
    onClose: {
    },
  ) {
    Color.lensBackgroundLower.overlay(Text("Traffic List").foregroundStyle(.secondary))
  }
  .frame(width: 940, height: 700)
  .padding()
  .background(Color.lensCanvas)
  .environment(BreakpointEngine())
  .environment(TrafficStore())
}
#endif
