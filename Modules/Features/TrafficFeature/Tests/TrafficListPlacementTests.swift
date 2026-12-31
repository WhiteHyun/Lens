import AppKit
import CustomDump
import Dependencies
import SwiftUI
import Testing
@testable import TrafficFeature

struct TrafficRowPlaceTests {
  private func place(_ top: CGFloat, height: CGFloat = 25) -> TrafficRowPlace {
    TrafficRowPlace(top: top, height: height)
  }

  @Test(arguments: [0, 100, 292] as [CGFloat])
  func `a row in sight stays where it is`(top: CGFloat) {
    #expect(place(top).distanceToSight(in: 317) == 0)
  }

  @Test
  func `a row under the dock goes up to its edge and no farther`() {
    #expect(place(453).distanceToSight(in: 317) == 161)
    #expect(place(453).moved(byScrolling: 161) == place(292))
  }

  @Test
  func `a row above comes down to the top`() {
    #expect(place(-40).distanceToSight(in: 317) == -40)
  }

  @Test
  func `a row taller than the room shows its top`() {
    #expect(place(30, height: 400).distanceToSight(in: 317) == 30)
  }

  @Test
  func `an edge rounded to a pixel counts as in sight`() {
    #expect(place(-0.25).isInSight(in: 317))
    #expect(place(292.25).isInSight(in: 317))
    #expect(!place(293).isInSight(in: 317))
  }

  @Test(arguments: [0, 60, 146, 292] as [CGFloat])
  func `an anchor puts the row back at its place`(top: CGFloat) {
    let anchor = place(top).anchor(in: 317)
    #expect(abs(anchor.y * (317 - 25) - top) < 0.001)
  }
}

struct TrafficFollowingTests {
  @Test
  func `opening a request holds the rows and closing it goes back to the newest`() {
    var following = TrafficFollowing()
    #expect(following.isLive)
    #expect(following.since == nil)

    following.requestOpened(latest: 68)
    #expect(following.isHeld)
    #expect(following.since == 68)

    following.requestOpened(latest: 90)
    #expect(following.since == 68)

    let goesBack = following.requestClosed()
    #expect(goesBack)
    #expect(following.isLive)
  }

  @Test
  func `closing a request leaves the list where the reader took it`() {
    var following = TrafficFollowing()
    following.requestOpened(latest: 68)
    following.scrolled(toNewest: false, latest: 73)
    #expect(following.since == 68)
    #expect(!following.isHeld)

    let goesBack = following.requestClosed()
    #expect(!goesBack)
    #expect(following.since == 68)
  }

  @Test
  func `the reader follows again at the top`() {
    var following = TrafficFollowing()
    following.scrolled(toNewest: false, latest: 68)
    following.scrolled(toNewest: true, latest: 70)
    #expect(following.isLive)

    following.requestOpened(latest: 70)
    following.scrolled(toNewest: true, latest: 71)
    #expect(following.isLive)
  }

  @Test
  func `a wheel at the top of a list with nothing new still holds the opened request`() {
    var following = TrafficFollowing()
    following.requestOpened(latest: 68)
    following.scrolled(toNewest: true, latest: 68)
    #expect(following.isHeld)
  }

  @Test
  func `another order or an emptied capture starts the count over`() {
    var following = TrafficFollowing()
    following.scrolled(toNewest: false, latest: 68)
    following.sortChanged(latest: 80)
    #expect(following.since == 80)

    following.captureChanged(latest: 81)
    #expect(following.since == 80)
    following.captureChanged(latest: 3)
    #expect(following.since == 3)
  }

  @Test
  func `requests that come back before the counted ones move the count along`() {
    var following = TrafficFollowing()
    following.numbersMoved(by: 5)
    #expect(following.isLive)

    following.requestOpened(latest: 3)
    following.numbersMoved(by: 5)
    #expect(following.isHeld)
    #expect(following.since == 8)

    following.scrolled(toNewest: false, latest: 9)
    following.numbersMoved(by: 2)
    #expect(!following.isHeld && !following.isLive)
    #expect(following.since == 10)
  }
}

struct TrafficListMotionTests {
  private func steps(of motion: inout TrafficListMotion) -> [CGFloat] {
    var steps = [CGFloat]()
    while !motion.isOver, steps.count < 600 {
      steps.append(motion.advance(by: 1 / 60))
    }
    return steps
  }

  @Test(arguments: [161, -1162, 1, -7] as [CGFloat])
  func `a move goes the whole way in whole points and never turns back`(distance: CGFloat) {
    var motion = TrafficListMotion(distance: distance, spring: .init(response: 0.28, dampingRatio: 0.85))
    let steps = steps(of: &motion)
    #expect(motion.isOver)
    #expect(steps.reduce(0, +) == distance)
    #expect(steps.allSatisfy { $0 == $0.rounded() && $0 * distance >= 0 })
    #expect(steps.count < 60)
  }

  @Test
  func `a move takes a farther goal along without a stop`() {
    var motion = TrafficListMotion(distance: 100, spring: .smooth(duration: 0.35))
    var gone = (0 ..< 5).reduce(0 as CGFloat) { gone, _ in gone + motion.advance(by: 1 / 60) }
    motion.extend(by: 25)
    gone += steps(of: &motion).reduce(0, +)
    #expect(gone == 125)
  }

  @Test
  func `a move ends where the way is measured to end`() {
    var motion = TrafficListMotion(distance: -1000, spring: .smooth(duration: 0.35))
    var offset: CGFloat = 1000
    var isTaller = false
    while !motion.isOver {
      motion.correct(to: -offset)
      offset += motion.advance(by: 1 / 60)
      if offset < 500, !isTaller {
        isTaller = true
        offset += 19.5
      }
    }
    #expect(abs(offset) < 1)
  }
}

struct TrafficReadersHandTests {
  @Test
  func `a finger that slips on its click doesn't scroll`() {
    var hand = TrafficReadersHand()
    let turns = [0, 1, -2, 1].map { hand.turnsWheel(by: $0, isPrecise: true) }
    #expect(turns == [false, false, false, true])
  }

  @Test
  func `one notch of a wheel scrolls`() {
    var hand = TrafficReadersHand()
    let turns = hand.turnsWheel(by: -0.1, isPrecise: false)
    #expect(turns)
  }
}

@MainActor
struct TrafficListPlacementTests {
  @Test
  func `new rows wait until the dock rests, and no longer than a second`() {
    let placement = TrafficListPlacement()
    let start = ContinuousClock.now
    #expect(!placement.holdsRowsBack(at: start))

    let motion = placement.dockStartsMoving()
    #expect(placement.holdsRowsBack(at: start))
    #expect(placement.holdsRowsBack(at: start + .milliseconds(900)))
    #expect(!placement.holdsRowsBack(at: start + .milliseconds(1000)))
    #expect(placement.holdsRowsBack(at: start + .milliseconds(1050)))

    #expect(placement.dockStopsMoving(motion))
    #expect(!placement.holdsRowsBack(at: start + .milliseconds(1100)))
  }

  @Test
  func `a dock turned around on the way rests with its last motion`() {
    let placement = TrafficListPlacement()
    let opening = placement.dockStartsMoving()
    let closing = placement.dockStartsMoving()
    #expect(!placement.dockStopsMoving(opening))
    #expect(placement.isDockMoving)
    #expect(placement.dockStopsMoving(closing))
    #expect(!placement.isDockMoving)
  }

  @Test
  func `a dock that comes with its page ends the motion before it`() {
    let placement = TrafficListPlacement()
    let opening = placement.dockStartsMoving()
    placement.dockArrives()
    #expect(!placement.isDockMoving)
    #expect(!placement.dockStopsMoving(opening))
  }

  @Test
  func `a plan waits until the list has told its height, and only the last one runs`() async {
    let placement = TrafficListPlacement()
    var ran = [String]()
    placement.afterLayout { ran.append("first") }
    placement.afterLayout { ran.append("last") }
    await nextTurn()
    #expect(placement.hasPlan)
    #expect(ran.isEmpty)

    placement.report(TrafficListReading(room: 317))
    await nextTurn()
    #expect(!placement.hasPlan)
    #expect(ran == ["last"])

    placement.afterLayout { ran.append("known") }
    placement.listLeft(showing: [UUID]())
    await nextTurn()
    #expect(ran == ["last"])
  }

  @Test
  func `a plan for the dock waits until that is at its place`() async {
    let placement = TrafficListPlacement()
    placement.report(TrafficListReading(room: 317))
    var ran = [String]()
    let opening = placement.dockStartsMoving()
    placement.afterDock { ran.append("dock") }
    await nextTurn()
    #expect(ran.isEmpty)
    #expect(placement.dockStopsMoving(opening))
    await nextTurn()
    #expect(ran == ["dock"])

    placement.afterDock { ran.append("resting") }
    await nextTurn()
    #expect(ran == ["dock", "resting"])

    let closing = placement.dockStartsMoving()
    placement.afterDock { ran.append("too late") }
    placement.afterLayout { ran.append("last") }
    await nextTurn()
    #expect(placement.dockStopsMoving(closing))
    await nextTurn()
    #expect(ran == ["dock", "resting", "last"])
  }

  @Test
  func `a plan finds the layout done`() async {
    let placement = TrafficListPlacement()
    let page = NSView(frame: CGRect(x: 0, y: 0, width: 300, height: 300))
    let list = NSScrollView(frame: page.bounds)
    page.addSubview(list)
    let window = NSWindow(contentRect: page.bounds, styleMask: .borderless, backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    window.contentView = page
    page.layoutSubtreeIfNeeded()
    placement.scroller.scrollView = list
    placement.report(TrafficListReading(room: 300))

    var isLayoutDone: Bool?
    page.needsLayout = true
    placement.afterLayout { isLayoutDone = !page.needsLayout }
    await nextTurn()
    #expect(isLayoutDone == true)
  }

  @Test
  func `a dock over the list's foot takes the wheel there`() {
    let placement = TrafficListPlacement()
    let page = NSView(frame: CGRect(x: 0, y: 0, width: 300, height: 300))
    let list = NSScrollView(frame: page.bounds)
    let dock = NSView(frame: CGRect(x: 0, y: 0, width: 300, height: 100))
    page.addSubview(list)
    page.addSubview(dock)
    let window = NSWindow(contentRect: page.bounds, styleMask: .borderless, backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    window.contentView = page
    placement.scroller.scrollView = list

    #expect(placement.scroller.isUnder(NSPoint(x: 150, y: 200)))
    #expect(!placement.scroller.isUnder(NSPoint(x: 150, y: 50)))
    #expect(!placement.scroller.isUnder(NSPoint(x: 150, y: 400)))
  }

  @Test
  func `nothing moves the list while a row is pressed`() async {
    let placement = TrafficListPlacement()
    placement.report(TrafficListReading(room: 317))
    var isButtonDown = true
    placement.isButtonDown = { isButtonDown }
    var ran = 0

    placement.rowPressed()
    #expect(placement.scroller.isPaused)
    placement.afterLayout { ran += 1 }
    await nextTurn()
    #expect(ran == 0)

    isButtonDown = false
    placement.rowLetGo()
    #expect(!placement.scroller.isPaused)
    await nextTurn()
    #expect(ran == 1)
  }

  @Test
  func `new rows wait as long as a row is pressed, and for the drag that comes of it`() async throws {
    let placement = TrafficListPlacement()
    var isButtonDown = true
    placement.isButtonDown = { isButtonDown }
    let start = ContinuousClock.now

    placement.rowPressed()
    #expect(placement.holdsRowsBack(at: start))
    #expect(placement.holdsRowsBack(at: start + .seconds(30)))

    placement.rowLetGo()
    #expect(placement.holdsRowsBack(at: start + .seconds(31)))

    isButtonDown = false
    for _ in 0 ..< 200 where placement.isRowPressed {
      try await Task.sleep(for: .milliseconds(10))
    }
    #expect(!placement.isRowPressed)
    #expect(!placement.holdsRowsBack(at: start + .seconds(32)))
  }

  @Test
  func `a list that leaves the screen lets go of its pressed row`() {
    let placement = TrafficListPlacement()
    placement.isButtonDown = { true }
    placement.rowPressed()
    placement.listLeft(showing: [UUID]())
    #expect(!placement.isRowPressed)
    #expect(!placement.scroller.isPaused)
  }

  @Test
  func `the last row lies as far away as the list can scroll`() {
    let placement = TrafficListPlacement()
    let list = NSScrollView(frame: CGRect(x: 0, y: 0, width: 300, height: 300))
    list.documentView = NSView(frame: CGRect(x: 0, y: 0, width: 300, height: 1000))
    list.contentView.scroll(to: NSPoint(x: 0, y: 200))
    placement.scroller.scrollView = list

    #expect(placement.scroller.distance(to: .top) == -200)
    #expect(placement.scroller.distance(to: .last) == 500)
    list.automaticallyAdjustsContentInsets = false
    list.contentInsets.bottom = 120
    list.contentView.scroll(to: NSPoint(x: 0, y: 200))
    expectNoDifference(placement.scroller.offset, 200)
    expectNoDifference(placement.scroller.distance(to: .last), 620)
    #expect(placement.scroller.distance(to: .end) == 0)
  }

  @Test
  func `a list goes to its new end before it loses rows`() {
    let placement = TrafficListPlacement()
    let list = NSScrollView(frame: CGRect(x: 0, y: 0, width: 300, height: 300))
    list.documentView = NSView(frame: CGRect(x: 0, y: 0, width: 300, height: 1000 + 2 * 18))
    placement.scroller.scrollView = list
    list.contentView.scroll(to: NSPoint(x: 0, y: 736))

    placement.scroller.rowsWillChange(from: 40, to: 41)
    expectNoDifference(placement.scroller.offset, 736)
    placement.scroller.rowsWillChange(from: 40, to: 39)
    expectNoDifference(placement.scroller.offset, 711)

    list.contentView.scroll(to: NSPoint(x: 0, y: 100))
    placement.scroller.rowsWillChange(from: 40, to: 20)
    expectNoDifference(placement.scroller.offset, 100)
    placement.scroller.rowsWillChange(from: 40, to: 5)
    expectNoDifference(placement.scroller.offset, 0)
  }

  @Test
  func `a page turns only as far as there are rows`() {
    let placement = TrafficListPlacement()
    let list = NSScrollView(frame: CGRect(x: 0, y: 0, width: 300, height: 300))
    list.documentView = NSView(frame: CGRect(x: 0, y: 0, width: 300, height: 1000))
    placement.scroller.scrollView = list
    #expect(!placement.scroller.turnPage(by: -275, along: nil))
    list.contentView.scroll(to: NSPoint(x: 0, y: 700))
    #expect(!placement.scroller.turnPage(by: 275, along: nil))

    list.documentView?.frame.size.height = 200
    list.contentView.scroll(to: .zero)
    #expect(!placement.scroller.turnPage(by: 275, along: nil))
  }

  @Test
  func `the arrow keys begin at the first row in sight, or at the newest`() {
    let placement = TrafficListPlacement()
    let rows = (0 ..< 4).map { _ in UUID() }
    let hidden = UUID()
    placement.report(fullyVisible: [hidden, rows[2], rows[3]])
    #expect(placement.startRow(in: rows) == nil)
    placement.follow { $0.scrolled(toNewest: false, latest: 68) }
    #expect(placement.startRow(in: rows) == rows[2])
    #expect(placement.startRow(in: [rows[0]]) == nil)
  }

  private func nextTurn() async {
    await withCheckedContinuation { turn in
      DispatchQueue.main.async { turn.resume() }
    }
  }

  @Test
  func `a list that follows the newest and lies a little below them has missed them`() {
    let placement = TrafficListPlacement()
    placement.report(TrafficListReading(room: 619))
    #expect(!placement.missesTop)
    placement.report(TrafficListReading(room: 619, isAtTop: false, isJustOffTop: true))
    #expect(placement.missesTop)

    placement.isScrolling = true
    #expect(!placement.missesTop, "The reader takes it there")
    placement.isScrolling = false
    placement.follow { $0.requestOpened(latest: 68) }
    #expect(!placement.missesTop, "New rows went in above the opened one")
  }

  @Test
  func `the count of new requests floats clear of the opened row`() {
    let placement = TrafficListPlacement()
    let row = UUID()
    let usual = placement.countTop
    placement.openedRow = row
    placement.follow { $0.requestOpened(latest: 68) }

    placement.report(TrafficRowPlace(top: 0, height: 25), of: row)
    #expect(placement.countTop == 29)

    placement.report(TrafficRowPlace(top: 100, height: 25), of: row)
    #expect(placement.countTop == usual)

    placement.report(TrafficRowPlace(top: 25, height: 25), of: row)
    #expect(placement.countTop == 54)
    placement.follow { _ = $0.requestClosed() }
    #expect(placement.countTop == usual)
  }

  @Test
  func `the count moves on for a hidden row too`() {
    let placement = TrafficListPlacement()
    let row = UUID()
    placement.openedRow = row
    placement.follow { $0.scrolled(toNewest: false, latest: 5) }
    placement.rowsWillChange(from: 40, to: 2)
    placement.openedRow = nil
    placement.follow { $0.scrolled(toNewest: true, latest: 5) }

    placement.recount { $0.numbersMoved(by: 20) }
    #expect(placement.following.isLive)
    #expect(placement.lastFollowing(ofOpenedRow: row)?.since == 25)
  }

  @Test(arguments: [true, false])
  func `a row that the dock covers can still be brought back in sight`(isHeightFirst: Bool) {
    let placement = TrafficListPlacement()
    let row = UUID()
    let place = TrafficRowPlace(top: 340, height: 25)
    placement.report(TrafficListReading(room: 379))
    open(row, in: placement)
    placement.report(place, of: row)
    #expect(placement.placeUnderDock(of: row) == place)

    if isHeightFirst {
      placement.report(TrafficListReading(room: 300))
    }
    placement.report(nil, of: row)
    if !isHeightFirst {
      #expect(placement.placeUnderDock(of: row) == nil, "It was in sight, so something else took it away")
      placement.report(TrafficListReading(room: 300))
    }
    #expect(placement.place(of: row) == nil)
    #expect(placement.placeUnderDock(of: row) == place)

    let drawnAgain = TrafficRowPlace(top: 275, height: 25)
    placement.report(drawnAgain, of: row)
    #expect(placement.placeUnderDock(of: row) == drawnAgain)
  }

  @Test
  func `a row that the reader scrolled away, or that isn't open anymore, is where nobody knows`() {
    let placement = TrafficListPlacement()
    let row = UUID()
    func cover(isKept: Bool = true) {
      placement.report(TrafficListReading(room: 379))
      open(row, in: placement)
      placement.keepsOpenedRowInSight = isKept
      placement.report(TrafficRowPlace(top: 340, height: 25), of: row)
      placement.report(TrafficListReading(room: 300))
      placement.report(nil, of: row)
    }

    cover()
    placement.isScrolling = true
    #expect(placement.placeUnderDock(of: row) == nil)
    placement.report(TrafficRowPlace(top: 340, height: 25), of: row)
    placement.report(nil, of: row)
    #expect(placement.placeUnderDock(of: row) == nil)
    placement.isScrolling = false

    cover()
    placement.openedRow = UUID()
    #expect(placement.placeUnderDock(of: row) == nil)

    cover(isKept: false)
    #expect(placement.placeUnderDock(of: row) == nil)

    cover()
    #expect(placement.placeUnderDock(of: row) != nil)
    placement.land(at: TrafficListLanding(openedRow: row, keepsOpenedRowInSight: true))
    #expect(placement.placeUnderDock(of: row) == nil)
  }

  @Test(arguments: [true, false])
  func `a row that the list itself has left behind is where nobody knows`(goesToNewest: Bool) {
    let placement = TrafficListPlacement()
    let row = UUID()
    placement.report(TrafficListReading(room: 300))
    open(row, in: placement)
    placement.report(TrafficRowPlace(top: 290, height: 25), of: row)

    if goesToNewest {
      placement.follow { $0.wentToNewest() }
    } else {
      placement.keepsOpenedRowInSight = false
    }
    placement.report(nil, of: row)
    #expect(placement.placeUnderDock(of: row) == nil)
  }

  private func open(_ row: UUID, in placement: TrafficListPlacement) {
    placement.openedRow = row
    placement.keepsOpenedRowInSight = true
    placement.follow { $0.requestOpened(latest: 68) }
  }

  @Test
  func `a list that left the screen still says where it stood`() {
    let placement = TrafficListPlacement()
    let rows = (0 ..< 3).map { UUID($0) }
    expectNoDifference(placement.standing(in: rows), TrafficListPlacement.Standing())

    placement.report(TrafficListReading(room: 325))
    placement.report(fullyVisible: [rows[1], rows[2]])
    #expect(placement.standing(in: rows).firstRow == nil)

    placement.follow { $0.scrolled(toNewest: false, latest: 68) }
    placement.openedRow = rows[2]
    placement.keepsOpenedRowInSight = true
    placement.report(TrafficRowPlace(top: 75, height: 25), of: rows[2])
    let standing = TrafficListPlacement.Standing(
      following: placement.following,
      firstRow: rows[1],
      keepsOpenedRowInSight: true,
      openedAt: UnitPoint(x: 0, y: 0.25),
    )
    expectNoDifference(placement.standing(in: rows), standing)

    placement.report(fullyVisible: [])
    placement.listLeft(showing: rows)
    #expect(placement.following.isLive)
    #expect(placement.openedRow == nil)
    expectNoDifference(placement.standing(in: rows), standing)

    placement.listCame()
    expectNoDifference(placement.standing(in: rows), TrafficListPlacement.Standing())
  }

  @Test
  func `a row that has left the list is not the first one in sight`() {
    let placement = TrafficListPlacement()
    let rows = (0 ..< 3).map { UUID($0) }
    placement.report(fullyVisible: rows)
    placement.follow { $0.scrolled(toNewest: false, latest: 68) }
    #expect(placement.standing(in: rows.dropFirst()).firstRow == rows[1])
  }

  @Test
  func `the rows said to be in sight count only where the list can stand`() {
    let placement = TrafficListPlacement()
    let rows = (0 ..< 80).map { UUID($0) }
    let list = NSScrollView(frame: CGRect(x: 0, y: 0, width: 300, height: 424))
    let document = NSView()
    list.documentView = document
    placement.scroller.scrollView = list
    placement.report(TrafficListReading(room: 424))
    placement.follow { $0.scrolled(toNewest: false, latest: 80) }
    func stand(at offset: CGFloat, of height: CGFloat, naming named: Range<Int>) {
      document.setFrameSize(NSSize(width: 300, height: height))
      list.contentView.scroll(to: NSPoint(x: 0, y: offset))
      placement.report(fullyVisible: Array(rows[named]))
    }

    stand(at: 975, of: 2000, naming: 8 ..< 36)
    #expect(placement.startRow(in: rows) == rows[39])
    #expect(abs(placement.anchor(ofRowInSight: rows[44], in: rows).y * 399 - 125) < 0.001)

    stand(at: 39 * 25.5, of: 2020, naming: 39 ..< 55)
    #expect(placement.startRow(in: rows) == rows[39])

    stand(at: 29 * 25, of: 1750, naming: 39 ..< 55)
    #expect(placement.startRow(in: rows) == rows[39])
  }

  @Test
  func `the height of a row that says nothing is counted from the top`() {
    let placement = TrafficListPlacement()
    placement.report(TrafficListReading(room: 317))
    let rows = (0 ..< 40).map { _ in UUID() }
    func top(of row: UUID, in listed: [UUID]) -> CGFloat {
      placement.anchor(ofRowInSight: row, in: listed).y * (317 - 25)
    }

    placement.report(fullyVisible: Array(rows[20 ..< 32]))
    #expect(abs(top(of: rows[20], in: rows)) < 0.001)
    #expect(abs(top(of: rows[24], in: rows) - 100) < 0.001)
    #expect(abs(top(of: rows[32], in: rows) - 292) < 0.001)

    let few = Array(rows.prefix(4))
    placement.report(fullyVisible: few)
    #expect(abs(top(of: few[2], in: few) - 50) < 0.001)

    placement.report(TrafficRowPlace(top: 60, height: 25), of: few[2])
    #expect(abs(top(of: few[2], in: few) - 60) < 0.001)
  }

  @Test
  func `the height of a row is counted from one that tells its place, whatever else is said to be in sight`() {
    let placement = TrafficListPlacement()
    placement.report(TrafficListReading(room: 317))
    let rows = (0 ..< 40).map { _ in UUID() }
    func top(of row: UUID, in listed: [UUID]) -> CGFloat {
      placement.anchor(ofRowInSight: row, in: listed).y * (317 - 25)
    }

    placement.report(fullyVisible: Array(rows[0 ..< 12]))
    let few = Array(rows[26 ..< 30])
    #expect(abs(top(of: few[2], in: few) - 50) < 0.001)

    placement.report(TrafficRowPlace(top: 100, height: 25), of: few[0])
    #expect(abs(top(of: few[2], in: few) - 150) < 0.001)
    placement.report(TrafficRowPlace(top: 170, height: 49), of: few[3])
    #expect(abs(top(of: few[2], in: few) - 145) < 0.001)
    #expect(abs(top(of: few[1], in: few) - 125) < 0.001)
  }

  @Test
  func `a landing is taken once, and drops what was still to move the list`() async {
    let placement = TrafficListPlacement()
    placement.report(TrafficListReading(room: 300))
    var ran = false
    placement.afterLayout { ran = true }
    let landing = TrafficListLanding.opening(UUID(1), at: nil, latest: 5)
    placement.land(at: landing)
    #expect(placement.openedRow == UUID(1))
    #expect(placement.keepsOpenedRowInSight)
    #expect(placement.following.since == 5)
    #expect(!placement.hasPlan)
    expectNoDifference(placement.takeLanding(), landing)
    #expect(placement.takeLanding() == nil)
    await withCheckedContinuation { done in
      DispatchQueue.main.async { done.resume() }
    }
    #expect(!ran)
  }
}
