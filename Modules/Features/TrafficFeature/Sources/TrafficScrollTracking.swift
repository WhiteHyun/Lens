import DesignTokens
import DockUI
import MotionUI
import ProxyEngine
import SwiftUI

extension EnvironmentValues {
  @Entry var dockFoot: CGFloat = 0
}

extension View {
  public func clearsDock() -> some View {
    modifier(DockClearance())
  }
}

private struct DockClearance: ViewModifier {
  @Environment(\.dockFoot) private var foot

  func body(content: Content) -> some View {
    content.transaction { $0.animation = nil } body: { $0.safeAreaPadding(.bottom, foot) }
  }
}

// SwiftUI: says nothing when a row comes back where it stood last time.
struct TrafficRowPlaceReport: ViewModifier {
  private struct Report: Equatable {
    let place: TrafficRowPlace
    let coming: Int
  }

  let row: UUID
  let isNeeded: Bool
  let placement: TrafficListPlacement
  @State private var comings = 0

  func body(content: Content) -> some View {
    content
      .onGeometryChange(for: Report?.self) { [isNeeded, comings] proxy in
        guard isNeeded else { return nil }
        let frame = proxy.frame(in: .scrollView)
        return Report(place: TrafficRowPlace(top: frame.minY, height: frame.height), coming: comings)
      } action: {
        placement.report($0?.place, of: row)
      }
      .onAppear {
        if isNeeded {
          comings += 1
        }
      }
      .onDisappear { placement.report(nil, of: row) }
  }
}

struct TrafficScrollTracking: ViewModifier {
  let rows: [HttpTransaction]
  let revision: Int
  let openedRow: UUID?
  let cursorRow: UUID?
  let sort: TrafficSort
  let tools: TrafficTools?
  let placement: TrafficListPlacement
  let moveSelection: (Int, Bool, UUID?) -> UUID?
  let moveSelectionToEdge: (VerticalEdge, Bool) -> UUID?
  // SwiftUI: an offset set once the list is on screen can fall back to the top under the pointer.
  @State var position: ScrollPosition
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  func body(content: Content) -> some View {
    content
      .scrollPosition($position, anchor: .top)
      .clearsDock()
      .onScrollTargetVisibilityChange(idType: UUID.self, threshold: 0.96) { placement.report(fullyVisible: $0) }
      .onScrollGeometryChange(for: TrafficListReading.self) {
        TrafficListReading($0)
      } action: {
        readingChanged(from: $0, to: $1)
      }
      .onScrollPhaseChange { phaseChanged(to: $1) }
      .onAppear { appeared() }
      .onDisappear { disappeared() }
      .onChange(of: openedRow) { openedRowChanged() }
      .onChange(of: revision) { rowsChanged() }
      .onChange(of: sort) { placement.recount { $0.sortChanged(latest: latest) } }
      .onChange(of: tools?.jump?.token) { jumped() }
      .overlay(alignment: .top) {
        if let tools {
          TrafficArrivals(tools: tools, placement: placement, sort: sort, newestButtonTapped: goToNewest)
        }
      }
      .onKeyPress(keys: [.upArrow, .downArrow]) { arrowPressed($0) }
      .onKeyPress(keys: [.home, .end, .pageUp, .pageDown]) { farKeyPressed($0) }
  }

  private var latest: Int {
    tools?.highWater ?? 0
  }

  private func openedRowChanged() {
    land()
    guard openedRow != placement.openedRow else { return }
    if let openedRow {
      requestOpened(openedRow)
    } else {
      requestClosed()
    }
  }

  private func requestOpened(_ row: UUID) {
    placement.openedRow = row
    placement.follow {
      $0.requestOpened(latest: latest)
      if rows.first?.id == row {
        $0.newestOpened(latest: latest)
      }
    }
    placement.scroller.stop()
    bringInSight(row)
  }

  private func bringInSight(_ row: UUID) {
    placement.keepsOpenedRowInSight = true
    placement.afterLayout {
      let room = placement.reading.room
      guard let place = placement.placeUnderDock(of: row) else {
        let height = placement.rowHeight
        put(row, at: TrafficRowPlace(top: max(0, (room - height) / 2), height: height))
        return
      }
      let distance = place.distanceToSight(in: room)
      if distance != 0, reduceMotion {
        putWithDock(row, at: place.moved(byScrolling: distance).anchor(in: room))
      } else if distance != 0 {
        go(to: .distance(distance), along: DockMotion.curve)
      } else if position.edge != nil {
        put(row, at: place)
      }
    }
  }

  private func requestClosed() {
    placement.openedRow = nil
    placement.keepsOpenedRowInSight = false
    placement.scroller.stop()
    if placement.follow({ $0.requestClosed() }) {
      goToNewest()
      return
    }
    guard !reduceMotion else { return }
    placement.afterLayout { go(to: .end, along: DockMotion.curve) }
  }

  private func jumped() {
    if let id = tools?.jump?.id, id == placement.openedRow {
      bringInSight(id)
    }
  }

  private func goToNewest() {
    placement.follow { $0.wentToNewest() }
    placement.scroller.stop()
    placement.afterLayout {
      guard placement.scroller.offset > 1, !reduceMotion else {
        position.scrollTo(edge: .top)
        return
      }
      glide(to: .top)
    }
  }

  private static let glide: Spring = .smooth(duration: 0.35)
  private static let roomsToGlideOver: CGFloat = 2

  private func glide(to end: TrafficListScroller.Goal) {
    let way = placement.scroller.distance(to: end)
    let last = Self.roomsToGlideOver * placement.reading.room
    placement.step(by: way < 0 ? min(0, way + last) : max(0, way - last))
    go(to: end, along: Self.glide)
  }

  private func go(to goal: TrafficListScroller.Goal, along spring: Spring) {
    placement.scroller.go(to: goal, along: reduceMotion ? nil : spring)
  }

  private func put(_ row: UUID, at place: TrafficRowPlace) {
    position.scrollTo(id: row, anchor: place.anchor(in: placement.reading.room))
    placement.afterLayout { placement.scroller.hold() }
  }

  private func putWithDock(_ row: UUID, at anchor: UnitPoint) {
    position.scrollTo(id: row, anchor: anchor)
    placement.afterDock {
      if !placement.isScrolling {
        placement.scroller.hold()
      }
    }
  }

  private func rowsChanged() {
    guard !land() else {
      openedRowChanged()
      return
    }
    guard
      !placement.hasPlan, !placement.following.isLive, placement.keepsOpenedRowInSight,
      let row = placement.openedRow, let before = placement.placeUnderDock(of: row)
    else { return }
    placement.afterLayout {
      let room = placement.reading.room
      guard
        placement.place(of: row)?.isInSight(in: room) != true,
        rows.contains(where: { $0.id == row })
      else { return }
      put(row, at: before.moved(byScrolling: before.distanceToSight(in: room)))
    }
  }

  private func keepOpenedRowInSight() {
    guard
      placement.reading.room > 0,
      placement.keepsOpenedRowInSight, !placement.following.isLive, !placement.isRowPressed,
      let row = placement.openedRow, let place = placement.placeUnderDock(of: row)
    else { return }
    placement.step(by: place.distanceToSight(in: placement.reading.room))
  }

  private func readingChanged(from old: TrafficListReading, to new: TrafficListReading) {
    placement.report(new)
    if new.room != old.room {
      roomChanged()
    }
    if new.isAtTop != old.isAtTop || new.isJustOffTop != old.isJustOffTop {
      if placement.missesTop {
        topMissed()
      } else {
        topCrossed()
      }
    }
  }

  private func roomChanged() {
    if !placement.isDockMoving, !placement.hasPlan, !placement.scroller.isGliding {
      keepOpenedRowInSight()
    }
  }

  private func topCrossed() {
    guard !placement.scroller.isMovingByItself else { return }
    guard placement.isScrolling || !placement.following.isHeld else { return }
    placement.follow { $0.scrolled(toNewest: placement.reading.isAtTop, latest: latest) }
    if !placement.isScrolling {
      keepToNewest()
    }
  }

  private func topMissed() {
    guard !placement.hasPlan else { return }
    placement.afterLayout {
      if placement.missesTop {
        placement.step(by: -placement.scroller.offset)
      }
    }
  }

  private func phaseChanged(to phase: ScrollPhase) {
    guard phase != .idle || placement.isScrolling else { return }
    placement.isScrolling = phase != .idle
    guard phase == .idle, !placement.scroller.isGliding else { return }
    if placement.scroller.rest() {
      keepOpenedRowInSight()
    } else {
      placement.follow { $0.scrolled(toNewest: placement.reading.isAtTop, latest: latest) }
      placement.keepsOpenedRowInSight = placement.openedRow
        .flatMap { placement.place(of: $0) }?
        .isInSight(in: placement.reading.room) ?? false
    }
    keepToNewest()
  }

  private func keepToNewest() {
    if placement.following.isLive, position.edge != .top {
      position.scrollTo(edge: .top)
    }
  }

  private func arrowPressed(_ key: KeyPress) -> KeyPress.Result {
    guard !placement.belongsToRow(key.key) else { return .ignored }
    let isUp = key.key == .upArrow
    if key.modifiers.contains(.command) {
      return edgePressed(isUp ? .top : .bottom, key)
    }
    let isExtending = key.modifiers.contains(.shift)
    let wasOpen = placement.openedRow != nil
    let from = cursorRow
    let start = placement.startRow(in: rows.lazy.map(\.id))
    guard let row = moveSelection(isUp ? -1 : 1, isExtending, start) else { return .handled }
    guard wasOpen && !placement.following.isLive || isExtending else { return .handled }
    if !isExtending {
      placement.openedRow = row
      placement.keepsOpenedRowInSight = true
    }
    if let from, from != row, let place = placement.place(of: from) {
      let height = place.height - markerLineHeight(at: from) + markerLineHeight(at: row)
      keepUp(with: row, at: TrafficRowPlace(top: isUp ? place.top - height : place.bottom, height: height))
    } else if !placement.fullyVisible.contains(row) {
      bringInSight(row)
    }
    return .handled
  }

  private func farKeyPressed(_ key: KeyPress) -> KeyPress.Result {
    guard !placement.belongsToRow(key.key) else { return .ignored }
    return switch key.key {
    case .home: edgePressed(.top, key)
    case .end: edgePressed(.bottom, key)
    default: pagePressed(isUp: key.key == .pageUp)
    }
  }

  private func edgePressed(_ edge: VerticalEdge, _ key: KeyPress) -> KeyPress.Result {
    let isExtending = key.modifiers.contains(.shift)
    guard key.phase == .down, let row = moveSelectionToEdge(edge, isExtending) else { return .handled }
    if edge == .top, !isExtending {
      placement.follow { $0.newestOpened(latest: latest) }
    }
    guard !placement.fullyVisible.contains(row) || placement.scroller.isUnderWay else { return .handled }
    if !isExtending {
      placement.openedRow = row
    }
    if edge == .bottom || isExtending {
      placement.follow { $0.scrolled(toNewest: false, latest: latest) }
    }
    placement.keepsOpenedRowInSight = placement.openedRow == row
    placement.scroller.stop()
    placement.afterLayout { showEnd(edge, at: row) }
    return .handled
  }

  private func showEnd(_ edge: VerticalEdge, at row: UUID) {
    guard goesAtOnce else {
      glide(to: edge == .top ? .top : .last)
      return
    }
    putWithDock(row, at: edge == .top ? .top : .bottom)
  }

  private func pagePressed(isUp: Bool) -> KeyPress.Result {
    let page = max(placement.reading.room - placement.rowHeight, placement.rowHeight)
    if placement.scroller.turnPage(by: isUp ? -page : page, along: goesAtOnce ? nil : Self.glide) {
      placement.follow { $0.scrolled(toNewest: false, latest: latest) }
      placement.keepsOpenedRowInSight = false
    }
    return .handled
  }

  private var goesAtOnce: Bool {
    reduceMotion || placement.isDockMoving
  }

  private func markerLineHeight(at row: UUID) -> CGFloat {
    tools?.markerLineHeight(at: row, in: sort) ?? 0
  }

  private func keepUp(with row: UUID, at place: TrafficRowPlace) {
    placement.report(place, of: row)
    let scroller = placement.scroller
    let isNewest = rows.first?.id == row
    let distance = isNewest
      ? -scroller.offset - scroller.remaining
      : place.moved(byScrolling: scroller.remaining).distanceToSight(in: placement.reading.room)
    if distance != 0 {
      placement.follow { $0.scrolled(toNewest: false, latest: latest) }
      placement.keepsOpenedRowInSight = placement.openedRow == row
      if scroller.isGliding {
        scroller.extendGlide(by: distance)
      } else {
        placement.step(by: distance)
      }
    }
    if isNewest, placement.openedRow == row {
      placement.follow { $0.newestOpened(latest: latest) }
    }
  }

  private func appeared() {
    placement.listCame()
    if let landing = placement.takeLanding() {
      landed(at: landing)
    }
    openedRowChanged()
  }

  private func disappeared() {
    placement.listLeft(showing: rows.lazy.map(\.id))
  }

  @discardableResult
  private func land() -> Bool {
    guard let landing = placement.takeLanding() else { return false }
    position = placement.position(of: landing)
    landed(at: landing)
    return true
  }

  private func landed(at landing: TrafficListLanding) {
    guard landing.row != nil else { return }
    placement.onceLaidOut { position = placement.position(of: landing) }
    placement.afterLayout {
      guard !placement.reading.isAtTop || placement.following.isHeld else {
        topCrossed()
        return
      }
      placement.afterDock {
        if !placement.isScrolling {
          placement.scroller.hold()
        }
      }
    }
  }
}

private struct TrafficArrivals: View {
  let tools: TrafficTools
  let placement: TrafficListPlacement
  let sort: TrafficSort
  let newestButtonTapped: () -> Void
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    let arrivals = arrivals
    ZStack(alignment: .top) {
      if let arrivals {
        count(arrivals)
          .transition(.offset(y: -AppLayout.Padding.sm).combined(with: .opacity))
      }
    }
    .animation(.lensToggle.unlessReduced(reduceMotion), value: arrivals == nil)
    .onChange(of: tools.highWater) { _, latest in
      placement.follow { $0.captureChanged(latest: latest) }
    }
  }

  private var arrivals: TrafficArrivalSummary? {
    guard
      !sort.ascending, sort.column == .time || sort.column == .sequenceNumber,
      let since = placement.following.since, tools.highWater > since
    else { return nil }
    let arrivals = TrafficArrivalSummary(rows: tools.listedRows, after: since)
    return arrivals.count > 0 ? arrivals : nil
  }

  private func count(_ arrivals: TrafficArrivalSummary) -> some View {
    HStack(spacing: AppLayout.Padding.sm) {
      let requestLabel: LocalizedStringKey = arrivals.count == 1 ? "1 new request" : "\(arrivals.count) new requests"
      Button(requestLabel, systemImage: "arrow.up", action: newestButtonTapped)
        .accessibilityIdentifier("jumpToNewestTraffic")
      if let id = arrivals.firstError {
        let errorLabel: LocalizedStringKey = arrivals.errors == 1 ? "1 error" : "\(arrivals.errors) errors"
        Button(errorLabel) { tools.jump = .init(id: id) }
          .foregroundStyle(.red)
      }
    }
    .font(.appCaption.weight(.medium))
    .buttonStyle(.borderless)
    .padding(AppLayout.Padding.sm)
    .background(Color.lensBackgroundFloated, in: .rect(cornerRadius: AppLayout.CornerRadius.lg))
    .overlay { RoundedRectangle(cornerRadius: AppLayout.CornerRadius.lg).strokeBorder(Color.lensBorderDefault) }
    .padding(.top, placement.countTop)
    .animation(.lensToggle.unlessReduced(reduceMotion), value: placement.countTop)
  }
}
