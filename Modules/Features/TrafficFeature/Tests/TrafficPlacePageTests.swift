import AppKit
import ComposableArchitecture
import CustomDump
import Foundation
import LensFoundation
import ProxyEngine
import Testing
@testable import TrafficFeature

extension HostedPage {
  func go(to host: String?) async throws {
    let turns = store.landings
    address.host = host
    try await wait { store.landings == turns + 1 }
  }

  func step(to place: TrafficPlace, filter: TrafficFilter = .init()) {
    places.restore(place, on: .wholeCapture)
    store.send(.placeRestored(filter))
    address.host = nil
  }

  func search(_ text: String) {
    store.send(.binding(.set(\.filter, TrafficFilter(searchText: text))))
  }
}

@MainActor
struct TrafficPlacePageTests {
  private static let otherHost = "other.example.test"

  private let own: [UUID] = (100 ..< 104).map { UUID($0) }
  private let others: [UUID] = (200 ..< 203).map { UUID($0) }

  private func record(_ ids: [UUID], host: String = "api.example.test", on page: HostedPage) async throws {
    let count = page.capture.transactions.count + ids.count
    for id in ids {
      try await page.capture(id, host: host)
    }
    try await page.wait { page.tools.rows.last?.id == nil || page.tools.highWater == count }
  }

  private func open(_ row: UUID, on page: HostedPage) async throws {
    page.store.send(.selectionChanged(row))
    try await page.wait { page.placement.openedRow == row }
  }

  private func page(opening row: UUID) async throws -> HostedPage {
    let page = HostedPage()
    try await record(own, on: page)
    try await record(others, host: Self.otherHost, on: page)
    try await page.wait { page.tools.listedRows.count == 7 }
    try await open(row, on: page)
    return page
  }

  @Test
  func `each page shows the request that was open there`() async throws {
    let page = try await page(opening: own[1])

    try await page.go(to: Self.otherHost)
    #expect(page.store.selectedTransactionId == nil)
    #expect(!page.store.isDockOpen)
    #expect(page.tools.listSelection.ids.isEmpty)
    try await open(others[0], on: page)

    try await page.go(to: nil)
    #expect(page.store.selectedTransactionId == own[1])
    #expect(page.store.isDockOpen)
    try await page.wait { page.placement.openedRow == own[1] && page.tools.listSelection.ids == [own[1]] }

    try await page.go(to: Self.otherHost)
    #expect(page.store.selectedTransactionId == others[0])
    #expect(page.store.isDockOpen)
  }

  @Test
  func `a page that wasn't open before keeps the request that it lists`() async throws {
    let page = try await page(opening: own[1])
    try await page.go(to: "api.example.test")
    #expect(page.store.selectedTransactionId == own[1])
    #expect(page.store.isDockOpen)
  }

  @Test
  func `a selected row and several of them come back with the dock closed`() async throws {
    let page = try await page(opening: own[1])
    page.store.send(.detailDismissed)
    try await page.go(to: Self.otherHost)
    try await page.go(to: nil)
    #expect(page.store.selectedTransactionId == own[1])
    #expect(!page.store.isDockOpen)

    var several = TrafficListSelectionModel()
    several.selectAll(own, start: nil)
    page.show(TrafficSelection(rows: several))
    try await page.wait { page.tools.listSelection == several }
    try await page.go(to: Self.otherHost)
    try await page.wait { page.tools.listSelection.ids.isEmpty }
    try await page.go(to: nil)
    try await page.wait { page.tools.listSelection == several }
    #expect(page.store.selectedTransactionId == nil)
  }

  @Test
  func `two pages with the same rows selected keep them, though only one has the dock open`() async throws {
    let page = try await page(opening: own[1])
    var several = TrafficListSelectionModel()
    several.selectAll(own, start: nil)
    page.show(TrafficSelection(rows: several))
    try await page.wait { page.tools.listSelection == several && page.placement.openedRow == nil }

    try await page.go(to: "api.example.test")
    page.show(TrafficSelection(row: own[1], isOpen: true, rows: several))
    try await page.wait { page.placement.openedRow == own[1] }
    expectNoDifference(page.tools.listSelection, several)

    try await page.go(to: nil)
    try await page.wait { page.placement.openedRow == nil }
    #expect(!page.store.isDockOpen)
    expectNoDifference(page.tools.listSelection, several)

    try await page.go(to: "api.example.test")
    try await page.wait { page.placement.openedRow == own[1] }
    #expect(page.store.isDockOpen)
    expectNoDifference(page.tools.listSelection, several)
  }

  @Test
  func `Traffic comes back to its request from another section`() async throws {
    let page = try await page(opening: own[1])
    page.places.leave()
    page.store.send(.selectionChanged(nil))
    page.address.isTraffic = false
    try await page.wait { page.tools.listSelection.ids.isEmpty && !page.placement.following.isHeld }

    page.address.isTraffic = true
    try await page.wait { page.placement.openedRow == own[1] }
    #expect(page.store.isDockOpen)
  }

  @Test
  func `what is gone when its page comes back selects nothing`() async throws {
    let page = try await page(opening: own[1])
    try await page.go(to: Self.otherHost)
    page.capture.deleteTransactions(ids: [own[1]])
    try await page.go(to: nil)
    #expect(page.store.selectedTransactionId == nil)
    #expect(page.store.hiddenSelection == nil)

    try await open(own[2], on: page)
    try await page.go(to: Self.otherHost)
    page.capture.clearAll()
    try await record([UUID(300)], on: page)
    try await page.go(to: nil)
    #expect(page.store.selectedTransactionId == nil)
    #expect(page.placement.following.isLive)
  }

  @Test
  func `another Space starts its pages afresh`() async throws {
    let page = try await page(opening: own[1])
    try await page.go(to: Self.otherHost)
    page.store.send(.activeSpaceChanged(UUID(1)))
    try await page.go(to: nil)
    #expect(page.store.selectedTransactionId == nil)
  }

  @Test
  func `a request that a search hides opens again once the search is empty`() async throws {
    let page = try await page(opening: own[1])

    page.search("other")
    try await page.wait { page.store.selectedTransactionId == nil }
    #expect(!page.store.isDockOpen)
    try await page.wait { page.tools.listSelection.ids.isEmpty && page.placement.openedRow == nil }

    page.search("")
    try await page.wait { page.placement.openedRow == own[1] }
    #expect(page.store.selectedTransactionId == own[1])
    #expect(page.store.isDockOpen)
    #expect(page.store.hiddenSelection == nil)
  }

  @Test
  func `not when another one was opened in between, or the row let go`() async throws {
    let page = try await page(opening: own[1])
    page.search("other")
    try await page.wait { page.store.selectedTransactionId == nil }
    try await open(others[0], on: page)
    page.search("")
    try await page.wait { page.tools.listedRows.count == 7 }
    #expect(page.store.selectedTransactionId == others[0])

    page.search("api")
    try await page.wait { page.store.selectedTransactionId == nil }
    page.store.send(.selectionChanged(nil))
    page.search("")
    try await page.wait { page.tools.listedRows.count == 7 }
    #expect(page.store.selectedTransactionId == nil)
  }

  @Test
  func `of several rows the hidden ones join the others again`() async throws {
    let page = try await page(opening: own[1])
    var several = TrafficListSelectionModel()
    several.selectAll([others[0], others[1], own[0]], start: others[0])
    page.show(TrafficSelection(rows: several))
    try await page.wait { page.tools.listSelection == several }

    page.search("other")
    try await page.wait { page.tools.listSelection.ids == [others[0], others[1]] }
    page.search("")
    try await page.wait { page.tools.listSelection == several }
  }

  @Test
  func `a page left while a search hides its request shows it once the search is empty`() async throws {
    let page = try await page(opening: own[1])
    page.search("other")
    try await page.wait { page.store.selectedTransactionId == nil }

    try await page.go(to: Self.otherHost)
    page.search("")
    try await page.wait { page.tools.listedRows.count == 3 }
    #expect(page.store.selectedTransactionId == nil)

    try await page.go(to: nil)
    #expect(page.store.selectedTransactionId == own[1])
    #expect(page.store.isDockOpen)
  }

  @Test
  func `a link that leads to a page opens its own request there`() async throws {
    let page = try await page(opening: own[1])
    try await page.go(to: Self.otherHost)

    page.address.host = nil
    page.store.send(.showRequested(others[2]))
    try await page.wait { page.placement.openedRow == others[2] }
    #expect(page.store.selectedTransactionId == others[2])
    #expect(page.store.isDockOpen)
    try await page.wait { page.tools.listSelection.ids == [others[2]] }

    page.search("other")
    page.search("")
    try await page.wait { page.tools.listedRows.count == 7 }
    #expect(page.store.selectedTransactionId == others[2])
  }

  @Test
  func `a link that clears the search opens its request, not the hidden one`() async throws {
    let page = try await page(opening: own[1])
    page.search("nothing like it")
    try await page.wait { page.store.selectedTransactionId == nil && page.tools.listedRows.isEmpty }

    page.store.send(.showRepeatTapped(others[2]))
    try await page.wait { page.placement.openedRow == others[2] }
    #expect(page.store.selectedTransactionId == others[2])
    #expect(page.store.hiddenSelection == nil)
  }

  @Test
  func `the request Repeat sent opens over a hidden one, and not on another page's`() async throws {
    let page = try await page(opening: own[1])
    page.search("orders")
    page.search("other")
    try await page.wait { page.store.selectedTransactionId == nil }
    let request = RepeatableRequest(
      id: UUID(9),
      source: .new,
      name: "",
      method: "GET",
      urlString: "https://\(Self.otherHost)/orders",
    )
    page.store.send(.repeatButtonTapped(request, from: .menu(openedRow: nil)))
    try await page.wait { page.capture.transaction(byId: UUID(0)) != nil }
    page.search("")
    try await page.wait { page.store.awaitedRepeat == nil }
    #expect(page.store.selectedTransactionId == UUID(0))

    try await page.go(to: Self.otherHost)
    try await open(others[0], on: page)
    try await page.go(to: nil)
    page.store.send(.repeatButtonTapped(HostedPage.request, from: .menu(openedRow: UUID(0))))
    page.address.host = Self.otherHost
    try await page.wait { page.store.selectedTransactionId == others[0] }
    try await page.wait { page.capture.transaction(byId: UUID(1)) != nil }
    try await page.go(to: nil)
    #expect(page.store.selectedTransactionId == UUID(0))
  }

  @Test
  func `Undo selects what it brings back only where a page has nothing selected`() async throws {
    let page = try await page(opening: own[1])
    page.undo.delete([own[1]])
    try await page.go(to: Self.otherHost)
    try await open(others[0], on: page)
    try await page.go(to: nil)
    try await page.go(to: Self.otherHost)

    page.window.undoManager?.undo()
    try await page.wait { page.tools.returningSelection == nil }
    #expect(page.store.selectedTransactionId == others[0])
    try await page.go(to: nil)
    #expect(page.store.selectedTransactionId == nil)
  }

  @Test
  func `a step back on the same page has its search and its request, not the link's`() async throws {
    let page = try await page(opening: own[1])
    page.search("api")
    try await page.wait { page.tools.listedRows.count == 4 }
    let place = try #require(page.places.place(on: .wholeCapture))

    page.store.send(.showRequested(others[0]))
    try await page.wait { page.placement.openedRow == others[0] }
    #expect(page.store.filter == TrafficFilter())

    page.step(to: place, filter: TrafficFilter(searchText: "api"))
    try await page.wait { page.placement.openedRow == own[1] }
    #expect(page.tools.listedRows.count == 4)
    #expect(page.store.selectedTransactionId == own[1])
    #expect(page.store.isDockOpen)
  }

  @Test
  func `a step back to another page leaves a link behind that still waits`() async throws {
    let page = try await page(opening: own[1])
    let place = try #require(page.places.place(on: .wholeCapture))
    try await page.go(to: Self.otherHost)

    page.store.send(.showRequested(UUID(300)))
    page.step(to: place)
    try await record([UUID(300)], on: page)
    try await page.wait { page.tools.listedRows.count == 8 }
    #expect(page.store.selectedTransactionId == own[1])
    #expect(page.store.pendingSelection == nil)
  }

  @Test
  func `a request that the core has yet to find in the bodies opens once it has`() async throws {
    let page = HostedPage(core: SearchingCore())
    try await record(own, on: page)
    try await record(others, host: Self.otherHost, on: page)
    let bodies = TrafficFilter(searchText: "order", searchTarget: .bodies)
    page.store.send(.binding(.set(\.filter, bodies)))
    try await open(own[1], on: page)
    let place = try #require(page.places.place(on: .wholeCapture))

    page.search("other")
    try await page.wait { page.tools.listedRows.count == 3 }
    page.step(to: place, filter: bodies)
    try await page.wait { page.placement.openedRow == own[1] }
    #expect(page.tools.listedRows.count == 7)
    #expect(page.store.selectedTransactionId == own[1])
  }

  private func longPage() async throws -> HostedPage {
    let page = HostedPage()
    try await record((1000 ..< 1060).map { UUID($0) }, on: page)
    try await record((2000 ..< 2020).map { UUID($0) }, host: Self.otherHost, on: page)
    try await page.wait { page.tools.listedRows.count == 80 && page.firstRow == UUID(2019) }
    return page
  }

  private func scroll(_ page: HostedPage, to row: UUID) async throws {
    let request = try #require(page.capture.transaction(byId: row))
    let latest = try #require(page.capture.transactions.last)
    var following = TrafficFollowing()
    following.scrolled(toNewest: false, latest: latest.sequenceNumber)
    page.places.restore(
      TrafficPlace(
        latest: TrafficPlace.Mark(id: latest.id, number: latest.sequenceNumber),
        following: following,
        firstRow: TrafficPlace.Mark(id: row, number: request.sequenceNumber),
      ),
      on: TrafficPage(host: page.address.host),
    )
    try await page.wait { page.firstRow == row }
  }

  private func openInTheMiddle(of page: HostedPage) async throws -> (row: UUID, top: CGFloat) {
    try await scroll(page, to: UUID(1040))
    let row = UUID(1033)
    try await open(row, on: page)
    let place = try #require(page.placement.place(of: row))
    #expect(place.isInSight(in: page.placement.reading.room))
    #expect(place.top > 100)
    return (row, place.top)
  }

  private func stands(_ row: UUID, at top: CGFloat, on page: HostedPage) -> Bool {
    page.placement.place(of: row).map { abs($0.top - top) <= 1 } == true
  }

  @Test
  func `the list stands where it was left, whatever came in meanwhile`() async throws {
    let page = try await longPage()
    let first = UUID(1040)
    try await scroll(page, to: first)
    #expect(!page.placement.following.isLive)

    try await page.go(to: Self.otherHost)
    try await page.wait { page.firstRow == UUID(2019) }
    #expect(page.placement.following.isLive)
    try await record((3000 ..< 3030).map { UUID($0) }, on: page)

    try await page.go(to: nil)
    try await page.wait { page.firstRow == first }
    #expect(page.placement.following.since == 80)
    #expect(page.tools.highWater == 110)
  }

  @Test
  func `a page that is left time and again begins with the same row`() async throws {
    let page = try await longPage()
    let first = UUID(1040)
    try await scroll(page, to: first)

    for _ in 0 ..< 5 {
      try await page.go(to: Self.otherHost)
      try await page.wait { page.firstRow == UUID(2019) }
      try await page.go(to: nil)
      try await page.wait { page.firstRow == first && !page.placement.hasPlan }
    }
  }

  @Test
  func `an open request stands where it stood`() async throws {
    let page = try await longPage()
    let (row, top) = try await openInTheMiddle(of: page)

    try await page.go(to: Self.otherHost)
    try await page.wait { page.firstRow == UUID(2019) }
    try await page.go(to: nil)
    try await page.wait { stands(row, at: top, on: page) }
    #expect(page.store.selectedTransactionId == row)
    #expect(page.placement.keepsOpenedRowInSight)

    page.address.isTraffic = false
    try await page.wait { page.placement.fullyVisible.isEmpty }
    page.address.isTraffic = true
    try await page.wait { stands(row, at: top, on: page) }
    #expect(page.store.selectedTransactionId == row)
  }

  @Test
  func `a list made anew begins where its page was left`() async throws {
    let page = try await longPage()
    let first = UUID(1040)
    try await scroll(page, to: first)

    page.address.isTraffic = false
    try await page.wait { page.placement.fullyVisible.isEmpty }
    for id in (3000 ..< 3030).map({ UUID($0) }) {
      try await page.capture(id)
    }
    #expect(page.capture.transactions.count == 110)

    page.movePointer(to: CGPoint(x: 450, y: 250))
    page.address.isTraffic = true
    try await page.wait { page.placement.openedRow == nil && page.placement.reading.room > 0 }
    #expect(page.firstRow == first)
    try await page.wait { !page.placement.hasPlan }
    #expect(page.firstRow == first)
    #expect(page.placement.following.since == 80)
  }

  @Test
  func `a page that followed the newest requests follows them again`() async throws {
    let page = try await longPage()
    try await page.go(to: "api.example.test")
    try await scroll(page, to: UUID(1040))
    try await page.go(to: nil)
    try await page.wait { page.firstRow == UUID(2019) }
    #expect(page.placement.following.isLive)

    try await record([UUID(3000)], on: page)
    try await page.wait { page.firstRow == UUID(3000) }
  }

  @Test
  func `Show Only has the open request at its height, wherever its page was left`() async throws {
    let page = try await longPage()
    try await page.go(to: "api.example.test")
    try await open(UUID(1059), on: page)
    try await page.go(to: nil)
    let (row, top) = try await openInTheMiddle(of: page)

    page.places.bring(row, to: TrafficPage(host: "api.example.test"))
    try await page.go(to: "api.example.test")
    #expect(page.store.selectedTransactionId == row)
    #expect(page.store.isDockOpen)
    try await page.wait { stands(row, at: top, on: page) }

    try await page.go(to: nil)
    try await page.wait { stands(row, at: top, on: page) }
  }

  @Test(arguments: [false, true])
  func `closing a request that came along to another page leaves the list where it is`(byShowOnly: Bool) async throws {
    let page = try await longPage()
    let (row, top) = try await openInTheMiddle(of: page)

    if byShowOnly {
      page.places.bring(row, to: TrafficPage(host: "api.example.test"))
    }
    try await page.go(to: "api.example.test")
    try await page.wait { stands(row, at: top, on: page) && !page.placement.hasPlan }
    let first = try #require(page.firstRow)

    page.store.send(.detailDismissed)
    try await page.wait { page.placement.openedRow == nil && !page.placement.hasPlan }
    #expect(!page.placement.following.isLive)
    #expect(page.firstRow == first)
  }

  @Test
  func `Show All Traffic has the clicked row at its height, though the page had only a few`() async throws {
    let page = HostedPage()
    try await record((1000 ..< 1040).map { UUID($0) }, on: page)
    let few = (3000 ..< 3004).map { UUID($0) }
    try await record(few, host: "few.example.test", on: page)
    try await record((2000 ..< 2020).map { UUID($0) }, host: Self.otherHost, on: page)
    try await page.wait { page.tools.listedRows.count == 64 && page.firstRow == UUID(2019) }
    try await scroll(page, to: UUID(2002))
    try await open(few[3], on: page)

    page.places.bring(few[3], to: TrafficPage(host: "few.example.test"))
    try await page.go(to: "few.example.test")
    try await page.wait { page.tools.listedRows.count == 4 && stands(few[3], at: 0, on: page) }

    page.places.bring(few[1], to: .wholeCapture)
    try await page.go(to: nil)
    try await page.wait { page.placement.openedRow == few[1] && stands(few[1], at: 50, on: page) }
  }

  @Test
  func `with the dock closed Show Only and Show All Traffic have the clicked row in sight`() async throws {
    let page = try await longPage()
    try await scroll(page, to: UUID(1040))
    let row = UUID(1035)
    let position = try #require(page.rowsAbove(row))

    page.places.bring(row, to: TrafficPage(host: "api.example.test"))
    try await page.go(to: "api.example.test")
    #expect(!page.store.isDockOpen)
    try await page.wait { page.tools.listSelection.ids == [row] }
    try await page.wait { page.rowsAbove(row).map { abs($0 - position) <= 1 } == true }

    let second = UUID(1058)
    page.places.bring(second, to: .wholeCapture)
    try await page.go(to: nil)
    try await page.wait { page.tools.listSelection.ids == [second] }
    try await page.wait { page.rowsAbove(second).map((0 ..< page.placement.rowsInSight).contains) == true }
    #expect(!page.placement.following.isLive)

    page.places.bring(second, to: TrafficPage(host: "api.example.test"))
    try await page.go(to: "api.example.test")
    try await page.wait { page.firstRow == UUID(1059) }
    #expect(page.placement.following.isLive)
    #expect(page.store.selectedTransactionId == second)
  }

  @Test
  func `a request that a search had hidden opens where it stood`() async throws {
    let page = try await longPage()
    let (row, top) = try await openInTheMiddle(of: page)

    page.search("other")
    try await page.wait { page.placement.openedRow == nil && page.tools.listedRows.count == 20 }
    page.search("")
    try await page.wait { page.placement.openedRow == row }
    try await page.wait { stands(row, at: top, on: page) }
    #expect(!page.placement.following.isLive)
  }

  enum Hiding: CaseIterable {
    case onItsPage
    case beforeThePageIsLeft
    case whileThePageIsAway
  }

  @Test(arguments: Hiding.allCases)
  func `closing a request that a search had hidden leaves the list where it is`(hiding: Hiding) async throws {
    let page = try await longPage()
    let (row, top) = try await openInTheMiddle(of: page)
    let following = page.placement.following

    if hiding == .whileThePageIsAway {
      try await page.go(to: Self.otherHost)
    }
    page.search("nothing")
    try await page.wait { page.tools.listedRows.isEmpty && page.placement.following.isLive }
    if hiding != .onItsPage {
      try await page.go(to: hiding == .whileThePageIsAway ? nil : Self.otherHost)
    }
    #expect(page.placement.openedRow == nil)
    page.search("")
    if hiding == .beforeThePageIsLeft {
      try await page.go(to: nil)
    }
    try await page.wait { stands(row, at: top, on: page) }
    #expect(page.placement.following == following)

    page.store.send(.detailDismissed)
    try await page.wait { page.placement.openedRow == nil && !page.placement.hasPlan }
    #expect(page.firstRow == UUID(1040))
  }

  @Test
  func `a request that a marker's group leaves out opens where it stood`() async throws {
    let page = try await longPage()
    let (row, top) = try await openInTheMiddle(of: page)
    page.tools.addMarker(startingAt: page.capture.transaction(byId: UUID(2000)))
    let marker = try #require(page.tools.markers.last)

    page.placement.rowsWillChange(from: 80, to: 20)
    page.tools.focus(marker.id)
    try await page.wait { page.placement.openedRow == nil && page.tools.listedRows.count == 20 }
    page.tools.focus(nil)
    try await page.wait { page.placement.openedRow == row }
    try await page.wait { stands(row, at: top, on: page) }
  }
}
