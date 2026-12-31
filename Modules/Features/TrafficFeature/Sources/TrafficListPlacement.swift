import AppKit
import DesignTokens
import SwiftUI

struct TrafficRowPlace: Equatable {
  var top: CGFloat
  var height: CGFloat

  private static let tolerance: CGFloat = 0.5

  var bottom: CGFloat {
    top + height
  }

  func isInSight(in room: CGFloat) -> Bool {
    top > -Self.tolerance && bottom < room + Self.tolerance
  }

  func distanceToSight(in room: CGFloat) -> CGFloat {
    isInSight(in: room) ? 0 : top - max(0, min(top, room - height))
  }

  func moved(byScrolling distance: CGFloat) -> TrafficRowPlace {
    TrafficRowPlace(top: top - distance, height: height)
  }

  func anchor(in room: CGFloat) -> UnitPoint {
    let spare = room - height
    return UnitPoint(x: 0, y: spare > 1 ? top / spare : 0)
  }
}

struct TrafficFollowing: Equatable {
  private enum Pace: Equatable {
    case live
    case held(since: Int)
    case away(since: Int)
  }

  private var pace: Pace = .live

  var isLive: Bool {
    pace == .live
  }

  var isHeld: Bool {
    if case .held = pace {
      return true
    }
    return false
  }

  var since: Int? {
    switch pace {
    case .live: nil
    case let .held(since), let .away(since): since
    }
  }

  mutating func requestOpened(latest: Int) {
    if isLive {
      pace = .held(since: latest)
    }
  }

  mutating func requestClosed() -> Bool {
    guard isHeld else { return false }
    pace = .live
    return true
  }

  mutating func wentToNewest() {
    pace = .live
  }

  mutating func newestOpened(latest: Int) {
    pace = .held(since: latest)
  }

  mutating func scrolled(toNewest: Bool, latest: Int) {
    if !toNewest {
      pace = .away(since: since ?? latest)
    } else if pace != .held(since: latest) {
      pace = .live
    }
  }

  mutating func sortChanged(latest: Int) {
    restartCount(at: latest)
  }

  mutating func captureChanged(latest: Int) {
    if let since, latest < since {
      restartCount(at: latest)
    }
  }

  mutating func numbersMoved(by offset: Int) {
    if let since {
      restartCount(at: since + offset)
    }
  }

  private mutating func restartCount(at latest: Int) {
    switch pace {
    case .live: break
    case .held: pace = .held(since: latest)
    case .away: pace = .away(since: latest)
    }
  }
}

struct TrafficListReading: Equatable {
  var room: CGFloat = 0
  var isAtTop = true
  var isJustOffTop = false
}

extension TrafficListReading {
  init(_ geometry: ScrollGeometry) {
    let offset = geometry.contentOffset.y + geometry.contentInsets.top
    self.init(room: geometry.containerSize.height, isAtTop: offset <= 1, isJustOffTop: offset > 0 && offset < 25)
  }
}

struct TrafficListLanding: Equatable {
  var openedRow: UUID?
  var following: TrafficFollowing = .init()
  var keepsOpenedRowInSight = false
  var row: UUID?
  var anchor: UnitPoint = .top
}

extension TrafficListLanding {
  func position(in room: CGFloat, whileLaidOutIn laidOut: CGFloat) -> ScrollPosition {
    guard let row else { return ScrollPosition(idType: UUID.self, edge: .top) }
    let height = TrafficListPlacement.plainRowHeight
    guard room > height, laidOut > height else { return ScrollPosition(id: row, anchor: anchor) }
    let share = (room - height) / (laidOut - height)
    return ScrollPosition(id: row, anchor: UnitPoint(x: anchor.x, y: anchor.y * share))
  }

  static func opening(
    _ row: UUID,
    at anchor: UnitPoint?,
    from following: TrafficFollowing = .init(),
    latest: Int,
  ) -> TrafficListLanding {
    var following = following
    following.requestOpened(latest: latest)
    return TrafficListLanding(
      openedRow: row,
      following: following,
      keepsOpenedRowInSight: true,
      row: row,
      anchor: anchor ?? .leading,
    )
  }

  static func scrolled(to row: UUID, at anchor: UnitPoint?, latest: Int) -> TrafficListLanding {
    var following = TrafficFollowing()
    following.scrolled(toNewest: false, latest: latest)
    return TrafficListLanding(following: following, row: row, anchor: anchor ?? .leading)
  }
}

@MainActor
@Observable
final class TrafficListPlacement {
  struct Standing: Equatable {
    var following: TrafficFollowing = .init()
    var firstRow: UUID?
    var keepsOpenedRowInSight = false
    var openedAt: UnitPoint?
  }

  private(set) var following: TrafficFollowing = .init()
  private(set) var countTop: CGFloat = countInset

  @ObservationIgnored let scroller: TrafficListScroller = .init()
  @ObservationIgnored private(set) var reading: TrafficListReading = .init()
  @ObservationIgnored private(set) var fullyVisible: [UUID] = []
  @ObservationIgnored var openedRow: UUID? {
    didSet {
      if openedRow != oldValue {
        covered = nil
      }
    }
  }

  @ObservationIgnored var keepsOpenedRowInSight = false
  @ObservationIgnored var isScrolling = false {
    didSet {
      if isMovedByReader {
        covered = nil
      }
    }
  }

  @ObservationIgnored var isButtonDown: @MainActor () -> Bool = { NSEvent.pressedMouseButtons & 1 != 0 }
  var expectsSecondClick: Bool {
    lastPress.map { $0.duration(to: .now) < .seconds(NSEvent.doubleClickInterval) } ?? false
  }

  @ObservationIgnored private var lastPress: ContinuousClock.Instant?
  @ObservationIgnored private var press: Task<Void, Never>?
  @ObservationIgnored private var places: [UUID: TrafficRowPlace] = [:]
  @ObservationIgnored private var covered: (row: UUID, place: TrafficRowPlace)?
  @ObservationIgnored private var dockMotion: Int?
  @ObservationIgnored private var dockMotions = 0
  @ObservationIgnored private var plans = 0
  @ObservationIgnored private var plan: (@MainActor () -> Void)?
  @ObservationIgnored private var planForDock: (@MainActor () -> Void)?
  @ObservationIgnored private var correction: (@MainActor () -> Void)?
  @ObservationIgnored private var heldBackSince: ContinuousClock.Instant?
  @ObservationIgnored private var lastOpened: (row: UUID, anchor: UnitPoint?, following: TrafficFollowing)?
  @ObservationIgnored private var landing: TrafficListLanding?
  @ObservationIgnored private var listHeight: CGFloat = 0
  @ObservationIgnored var dockHeight: CGFloat = 0
  @ObservationIgnored private var lastStanding: Standing?

  @discardableResult
  func follow<Result>(_ change: (inout TrafficFollowing) -> Result) -> Result {
    var following = following
    let result = change(&following)
    if following != self.following {
      self.following = following
      if !following.isHeld {
        moveCount(to: Self.countInset)
      }
    }
    return result
  }

  func recount(_ change: (inout TrafficFollowing) -> Void) {
    follow(change)
    if var last = lastOpened {
      change(&last.following)
      lastOpened = last
    }
  }

  func report(_ reading: TrafficListReading) {
    if let height = scroller.scrollView?.frame.height, height > 0 {
      listHeight = height
    }
    let isFirst = self.reading.room <= 0
    self.reading = reading
    if isFirst, hasPlan {
      runPlanNextTurn()
    }
  }

  func report(fullyVisible rows: [UUID]) {
    if !rows.isEmpty {
      fullyVisible = rows
    }
  }

  func rowsWillChange(from old: Int, to new: Int) {
    if let openedRow, landing == nil {
      remember(openedRow, at: openedAt, following: following)
    }
    scroller.rowsWillChange(from: old, to: new)
  }

  func report(_ place: TrafficRowPlace?, of row: UUID) {
    if place != nil, covered?.row == row {
      covered = nil
    } else if place == nil, row == openedRow, staysInSight, let last = places[row] {
      covered = (row, last)
    }
    places[row] = place
    if let place, row == openedRow, following.isHeld, !isMovedByReader {
      moveCount(to: Self.countTop(clearOf: place))
    }
  }

  func place(of row: UUID) -> TrafficRowPlace? {
    places[row]
  }

  func placeUnderDock(of row: UUID) -> TrafficRowPlace? {
    guard let covered, covered.row == row, !covered.place.isInSight(in: reading.room) else { return places[row] }
    return covered.place
  }

  private var isMovedByReader: Bool {
    isScrolling && !scroller.isMovingByItself
  }

  private var staysInSight: Bool {
    keepsOpenedRowInSight && !following.isLive && !isMovedByReader
  }

  func startRow(in listed: some RandomAccessCollection<UUID>) -> UUID? {
    guard !following.isLive, let index = indexAtTop(of: listed) else { return nil }
    return listed[listed.index(listed.startIndex, offsetBy: index)]
  }

  private func indexAtTop(of listed: some RandomAccessCollection<UUID>) -> Int? {
    let inSight = Set(fullyVisible)
    let named = listed.firstIndex(where: inSight.contains).map { listed.distance(from: listed.startIndex, to: $0) }
    return scroller.indexAtTop(ofRows: listed.count, named: named)
  }

  nonisolated static let plainRowHeight: CGFloat = 25

  var rowHeight: CGFloat {
    places.values.first?.height ?? Self.plainRowHeight
  }

  var missesTop: Bool {
    following.isLive && !isScrolling && !scroller.isMovingByItself && reading.isJustOffTop
  }

  func belongsToRow(_ key: KeyEquivalent) -> Bool {
    guard let list = scroller.scrollView, let holder = list.window?.firstResponder as? NSView else { return false }
    return holder is NSText || (key == .space && holder.isDescendant(of: list))
  }

  private static let countInset = AppLayout.Padding.sm
  private static let countHeight: CGFloat = 30

  static func countTop(clearOf place: TrafficRowPlace) -> CGFloat {
    let isCovered = place.bottom > countInset && place.top < countInset + countHeight
    return isCovered ? place.bottom + AppLayout.Padding.xs : countInset
  }

  private func moveCount(to top: CGFloat) {
    if countTop != top {
      countTop = top
    }
  }

  func step(by distance: CGFloat) {
    let moved = scroller.step(by: distance)
    places = places.mapValues { $0.moved(byScrolling: moved) }
    covered?.place.top -= moved
  }

  var hasPlan: Bool {
    plan != nil
  }

  func afterLayout(_ plan: @escaping @MainActor () -> Void) {
    plans += 1
    planForDock = nil
    self.plan = plan
    runPlanNextTurn()
  }

  func onceLaidOut(_ correction: @escaping @MainActor () -> Void) {
    self.correction = correction
  }

  func afterDock(_ plan: @escaping @MainActor () -> Void) {
    if isDockMoving {
      planForDock = plan
    } else {
      afterLayout(plan)
    }
  }

  private func dockArrived() {
    dockMotion = nil
    if let planForDock {
      afterLayout(planForDock)
    }
  }

  private func runPlanNextTurn() {
    let number = plans
    DispatchQueue.main.async { [self] in
      guard number == plans, hasPlan, !isRowPressed else { return }
      scroller.layOut()
      guard number == plans, reading.room > 0, let plan else { return }
      if let correction {
        self.correction = nil
        correction()
        scroller.layOut()
      }
      self.plan = nil
      plan()
    }
  }

  var isRowPressed: Bool {
    press != nil
  }

  func rowPressed() {
    lastPress = .now
    press?.cancel()
    scroller.isPaused = true
    press = Task {
      while isButtonDown() {
        try? await Task.sleep(for: .milliseconds(20))
        guard !Task.isCancelled else { return }
      }
      rowLetGo()
    }
  }

  func rowLetGo() {
    guard isRowPressed, !isButtonDown() else { return }
    endPress()
    if hasPlan {
      runPlanNextTurn()
    }
  }

  private func endPress() {
    press?.cancel()
    press = nil
    scroller.isPaused = false
  }

  var isDockMoving: Bool {
    dockMotion != nil
  }

  func dockStartsMoving() -> Int {
    dockMotions += 1
    dockMotion = dockMotions
    return dockMotions
  }

  func dockArrives() {
    dockArrived()
  }

  func dockStopsMoving(_ motion: Int) -> Bool {
    guard motion == dockMotion else { return false }
    dockArrived()
    return true
  }

  func holdsRowsBack(at now: ContinuousClock.Instant = .now) -> Bool {
    guard !isRowPressed else {
      heldBackSince = nil
      return true
    }
    guard isDockMoving || hasPlan || scroller.isUnderWay || isScrolling else {
      heldBackSince = nil
      return false
    }
    let since = heldBackSince ?? now
    guard since.duration(to: now) < .seconds(1) else {
      heldBackSince = nil
      return false
    }
    heldBackSince = since
    return true
  }

  func standing(in listed: some RandomAccessCollection<UUID>) -> Standing {
    lastStanding ?? Standing(
      following: following,
      firstRow: startRow(in: listed),
      keepsOpenedRowInSight: keepsOpenedRowInSight,
      openedAt: openedAt,
    )
  }

  var openedAt: UnitPoint? {
    guard let place = openedRow.flatMap(place(of:)), place.isInSight(in: reading.room) else { return nil }
    return place.anchor(in: reading.room)
  }

  func remember(_ openedRow: UUID, at anchor: UnitPoint?, following: TrafficFollowing) {
    lastOpened = (openedRow, anchor, following)
  }

  func lastAnchor(ofOpenedRow row: UUID) -> UnitPoint? {
    lastOpened?.row == row ? lastOpened?.anchor : nil
  }

  func lastFollowing(ofOpenedRow row: UUID) -> TrafficFollowing? {
    lastOpened?.row == row ? lastOpened?.following : nil
  }

  var rowsInSight: Int {
    Int(reading.room / rowHeight)
  }

  func anchor(ofRowInSight row: UUID, in listed: some RandomAccessCollection<UUID>) -> UnitPoint {
    let room = reading.room
    if let place = place(of: row), place.isInSight(in: room) {
      return place.anchor(in: room)
    }
    let height = Self.plainRowHeight
    let top = top(ofRowInSight: row, in: Array(listed))
    return TrafficRowPlace(top: min(max(0, top), max(0, room - height)), height: height).anchor(in: room)
  }

  private func top(ofRowInSight row: UUID, in listed: [UUID]) -> CGFloat {
    guard let index = listed.firstIndex(of: row) else { return 0 }
    let known = places.compactMap { known, place in
      listed.firstIndex(of: known).map { (rowsBetween: index - $0, top: place.top) }
    }
    if let nearest = known.min(by: { abs($0.rowsBetween) < abs($1.rowsBetween) }) {
      return nearest.top + CGFloat(nearest.rowsBetween) * Self.plainRowHeight
    }
    return CGFloat(index - (indexAtTop(of: listed) ?? 0)) * Self.plainRowHeight
  }

  func land(at landing: TrafficListLanding) {
    scroller.stop()
    plan = nil
    planForDock = nil
    correction = nil
    openedRow = landing.openedRow
    covered = nil
    keepsOpenedRowInSight = landing.keepsOpenedRowInSight
    follow { $0 = landing.following }
    self.landing = landing
  }

  var start: ScrollPosition {
    position(of: landing ?? TrafficListLanding(), under: 0)
  }

  func takeLanding() -> TrafficListLanding? {
    defer { landing = nil }
    return landing
  }

  func position(of landing: TrafficListLanding) -> ScrollPosition {
    position(of: landing, under: scroller.scrollView?.contentInsets.bottom ?? 0)
  }

  private func position(of landing: TrafficListLanding, under foot: CGFloat) -> ScrollPosition {
    let dock = landing.openedRow == nil ? 0 : dockHeight
    return landing.position(in: listHeight - dock, whileLaidOutIn: listHeight - foot)
  }

  func listCame() {
    lastStanding = nil
  }

  func listLeft(showing listed: some RandomAccessCollection<UUID>) {
    let standing = standing(in: listed)
    reset()
    lastStanding = standing
  }

  private func reset() {
    follow { $0 = .init() }
    endPress()
    scroller.rest()
    reading = .init()
    fullyVisible = []
    openedRow = nil
    keepsOpenedRowInSight = false
    isScrolling = false
    places = [:]
    covered = nil
    plan = nil
    planForDock = nil
    correction = nil
    landing = nil
  }
}
