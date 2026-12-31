import ComposableArchitecture
import CustomDump
import Foundation
import ProxyEngine
import Testing
@testable import TrafficFeature

@MainActor
struct TrafficComparisonPlaceTests {
  private static let imageHost = "images.example.test"

  private let pair: RequestPair = .init(older: UUID(1), newer: UUID(2))
  private let third: UUID = .init(3)

  private func page(over opened: UUID) async throws -> HostedPage {
    let page = HostedPage()
    for (row, host) in [(pair.older, "other.example.test"), (pair.newer, "api.example.test"), (third, Self.imageHost)] {
      try await page.capture(row, host: host)
      page.answer(row, statusCode: 200)
    }
    try await page.wait { page.tools.listedRows.count == 3 }
    try await page.compare(pair, over: opened)
    return page
  }

  private func expectAlone(_ row: UUID, on page: HostedPage, sourceLocation: SourceLocation = #_sourceLocation) {
    #expect(page.store.selectedPair == nil, sourceLocation: sourceLocation)
    #expect(page.store.comparison == nil, sourceLocation: sourceLocation)
    #expect(page.store.selectedTransactionId == row, sourceLocation: sourceLocation)
    #expect(page.store.isDockOpen, sourceLocation: sourceLocation)
  }

  private func expectNothing(on page: HostedPage, sourceLocation: SourceLocation = #_sourceLocation) {
    #expect(page.store.selectedPair == nil, sourceLocation: sourceLocation)
    #expect(page.store.comparison == nil, sourceLocation: sourceLocation)
    #expect(page.store.selectedTransactionId == nil, sourceLocation: sourceLocation)
    #expect(!page.store.isDockOpen, sourceLocation: sourceLocation)
  }

  private func expectCompared(
    over opened: UUID,
    on page: HostedPage,
    sourceLocation: SourceLocation = #_sourceLocation,
  ) async throws {
    #expect(page.store.comparison == pair, sourceLocation: sourceLocation)
    #expect(page.store.selectedTransactionId == opened, sourceLocation: sourceLocation)
    #expect(page.store.isDockOpen, sourceLocation: sourceLocation)
    try await page.wait(sourceLocation: sourceLocation) {
      page.placement.openedRow == opened && page.tools.listSelection.ids == pair.ids && !page.placement.hasPlan
    }
    #expect(page.store.comparison == pair, sourceLocation: sourceLocation)
    #expect(page.store.selectedPair == pair, sourceLocation: sourceLocation)
    #expect(page.store.selectedTransactionId == opened, sourceLocation: sourceLocation)
  }

  @Test
  func `a page that was left with a comparison comes back with it at once`() async throws {
    let page = try await page(over: pair.older)
    try await page.go(to: Self.imageHost)
    expectNothing(on: page)
    page.store.send(.selectionChanged(third))
    try await page.wait { page.placement.openedRow == third }

    try await page.go(to: nil)
    try await expectCompared(over: pair.older, on: page)

    try await page.go(to: Self.imageHost)
    expectAlone(third, on: page)
    try await page.wait { page.tools.listSelection.ids == [third] }
  }

  @Test
  func `from another section as well, with a list made anew`() async throws {
    let page = try await page(over: pair.newer)
    page.places.leave()
    page.store.send(.selectionChanged(nil))
    page.address.isTraffic = false
    try await page.wait { page.tools.listSelection.ids.isEmpty && !page.placement.following.isHeld }

    let turns = page.store.landings
    page.address.isTraffic = true
    try await page.wait { page.store.landings == turns + 1 }
    try await expectCompared(over: pair.newer, on: page)
  }

  @Test
  func `Back leads to a comparison, and Forward away from it`() async throws {
    let page = try await page(over: pair.older)
    let compared = try #require(page.places.place(on: .wholeCapture))
    page.store.send(.showRequested(pair.older))
    try await page.wait { page.store.comparison == nil && page.tools.listSelection.ids == [pair.older] }
    expectAlone(pair.older, on: page)
    let alone = try #require(page.places.place(on: .wholeCapture))

    try await page.retrace(to: compared)
    try await expectCompared(over: pair.older, on: page)
    try await page.retrace(to: alone)
    expectAlone(pair.older, on: page)
    try await page.wait { page.tools.listSelection.ids == [pair.older] }

    try await page.go(to: Self.imageHost)
    try await page.retrace(to: compared)
    try await expectCompared(over: pair.older, on: page)
  }

  @Test
  func `Show Only leads from a comparison to the request alone, and the page compares both again`() async throws {
    let page = try await page(over: pair.older)
    page.places.bring(pair.newer, to: TrafficPage(host: "api.example.test"))
    try await page.go(to: "api.example.test")
    expectAlone(pair.newer, on: page)
    try await page.wait { page.tools.listSelection.ids == [pair.newer] }

    try await page.go(to: nil)
    try await expectCompared(over: pair.older, on: page)
  }

  @Test
  func `two rows that were left with the dock closed come back without a comparison`() async throws {
    let page = try await page(over: pair.older)
    page.store.send(.detailDismissed)
    try await page.wait { page.store.selectedTransactionId == nil }
    #expect(page.tools.listSelection.ids == pair.ids)

    try await page.go(to: Self.imageHost)
    try await page.go(to: nil)
    try await page.wait { page.tools.listSelection.ids == pair.ids }
    expectNothing(on: page)
  }

  @Test
  func `a page that lists one of the two shows that one, and the comparison stays where it was`() async throws {
    let page = try await page(over: pair.older)
    try await page.go(to: "api.example.test")
    expectAlone(pair.newer, on: page)
    try await page.wait { page.tools.listSelection.ids == [pair.newer] }

    try await page.go(to: nil)
    try await expectCompared(over: pair.older, on: page)
  }

  @Test(arguments: [UUID(1), UUID(2), UUID(3)])
  func `what has left the capture meanwhile doesn't come back`(opened: UUID) async throws {
    let page = try await page(over: opened)
    try await page.go(to: Self.imageHost)
    page.capture.deleteTransactions(ids: [pair.older])
    try await page.go(to: nil)
    expectAlone(pair.newer, on: page)
    #expect(page.store.hiddenSelection == nil)

    let empty = try await self.page(over: opened)
    try await empty.go(to: Self.imageHost)
    empty.capture.deleteTransactions(ids: pair.ids)
    try await empty.go(to: nil)
    expectNothing(on: empty)
    #expect(empty.store.hiddenSelection == nil)
  }

  @Test(arguments: [UUID(1), UUID(2), UUID(3)])
  func `the one that a search leaves is alone until both are listed again`(opened: UUID) async throws {
    let page = try await page(over: opened)
    page.search("api")
    try await page.wait { page.tools.listedRows.count == 1 }
    expectAlone(pair.newer, on: page)
    try await page.wait { page.tools.listSelection.ids == [pair.newer] && page.placement.openedRow == pair.newer }

    page.search("")
    try await page.wait { page.tools.listedRows.count == 3 }
    try await expectCompared(over: pair.newer, on: page)
    #expect(page.store.hiddenSelection == nil)
  }

  @Test(arguments: [UUID(1), UUID(2), UUID(3)])
  func `without both the dock closes, and it opens again with them`(opened: UUID) async throws {
    let page = try await page(over: opened)
    page.search("images")
    try await page.wait { page.tools.listedRows.count == 1 }
    expectNothing(on: page)
    try await page.wait { page.tools.listSelection.ids.isEmpty && page.placement.openedRow == nil }

    page.search("")
    try await page.wait { page.tools.listedRows.count == 3 }
    try await expectCompared(over: opened, on: page)
  }

  @Test
  func `a page that was left while a search hid one of them compares both once the search is empty`() async throws {
    let page = try await page(over: pair.older)
    page.search("api")
    try await page.wait { page.tools.listedRows.count == 1 }
    try await page.go(to: Self.imageHost)
    page.search("")
    try await page.wait { page.tools.listedRows.count == 1 && page.tools.listedRows.first?.id == third }

    try await page.go(to: nil)
    try await expectCompared(over: pair.newer, on: page)
  }

  @Test
  func `what is chosen in between stays`() async throws {
    let page = try await page(over: pair.older)
    page.search("api")
    try await page.wait { page.tools.listedRows.count == 1 }
    page.store.send(.detailDismissed)
    page.search("")
    try await page.wait { page.tools.listedRows.count == 3 }
    #expect(page.store.comparison == nil)
    #expect(page.store.selectedTransactionId == pair.newer)
    #expect(!page.store.isDockOpen)
    #expect(page.tools.listSelection.ids == [pair.newer])
  }
}

extension HostedPage {
  fileprivate func retrace(to place: TrafficPlace) async throws {
    let turns = store.landings
    step(to: place)
    try await wait { store.landings == turns + 1 }
  }
}
