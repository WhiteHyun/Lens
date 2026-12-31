import CustomDump
import Foundation
import Testing
@testable import ProxyEngine
@testable import TrafficFeature

@MainActor
struct TrafficToolsRestoreTests {
  private struct Line: Equatable {
    let name: String
    let after: Int
  }

  private let tools: TrafficTools = .init()

  init() {
    tools.canComeBack = { _ in true }
  }

  private var lines: [Line] {
    tools.markers.map { Line(name: $0.name, after: $0.after) }
  }

  private func makeRows(_ numbers: ClosedRange<Int>) -> [HttpTransaction] {
    numbers.map { number in
      HttpTransaction(
        sequenceNumber: number,
        startTime: Date(timeIntervalSince1970: Double(number)),
        method: "GET",
        url: URL(string: "https://api.example.test/\(number)")!,
        host: "api.example.test",
        requestHeaders: [],
        requestBody: nil,
        requestSize: 0,
        isHTTPS: true,
      )
    }
  }

  @discardableResult
  private func show(_ capture: [HttpTransaction]) -> Int {
    tools.update(capture, capture: capture)
  }

  private func mark(_ name: String, at row: HttpTransaction? = nil) {
    tools.addMarker(startingAt: row)
    if let marker = tools.markers.first(where: { $0.after == row.map { $0.sequenceNumber - 1 } ?? tools.highWater }) {
      tools.rename(marker.id, to: name)
    }
  }

  private func restore(_ old: [HttpTransaction], before new: [HttpTransaction]) -> [HttpTransaction] {
    for row in new {
      row.sequenceNumber += old.count
    }
    return old + new
  }

  @Test
  func `markers come back with their requests, before the ones set since`() {
    let old = makeRows(1 ... 4)
    show(old)
    mark("Sign in", at: old[1])
    mark("Checkout", at: old[3])
    let markers = tools.markers

    show([])
    #expect(tools.markers.isEmpty)
    let new = makeRows(1 ... 3)
    show(new)
    mark("Second try", at: new[2])

    show(restore(old, before: new))
    expectNoDifference(lines, [
      Line(name: "Sign in", after: 1),
      Line(name: "Checkout", after: 3),
      Line(name: "Second try", after: 6),
    ])
    #expect(Array(tools.markers.prefix(2)) == markers)
    #expect(tools.segment(markers[1].id).map(\.sequenceNumber) == [4, 5, 6])
    #expect(tools.highWater == 7)
    #expect(tools.layout.entries[new[2].id]?.count == 1)
  }

  @Test
  func `a clear that comes with the next requests takes the markers along, and they come back all the same`() {
    let old = makeRows(1 ... 3)
    show(old)
    mark("Start", at: old[0])

    let new = makeRows(1 ... 2)
    show(new)
    #expect(tools.markers.isEmpty)

    show(restore(old, before: new))
    expectNoDifference(lines, [Line(name: "Start", after: 0)])
  }

  @Test
  func `one place keeps one marker, the one set last`() {
    let old = makeRows(1 ... 2)
    show(old)
    mark("Before", at: old[1])
    mark("Waiting")
    show([])
    mark("Since")

    show(old)
    expectNoDifference(lines, [Line(name: "Before", after: 1), Line(name: "Since", after: 2)])
    #expect(tools.waitingMarker?.name == "Since")
  }

  @Test
  func `markers of requests that can't come back are let go`() {
    let first = makeRows(1 ... 2)
    show(first)
    mark("First", at: first[1])
    show([])
    let second = makeRows(1 ... 2)
    show(second)
    mark("Second", at: second[1])
    show([])

    tools.forget(first.map(\.id))
    show(first)
    #expect(tools.markers.isEmpty)
    show([])
    show(second)
    expectNoDifference(lines, [Line(name: "Second", after: 1)])

    tools.canComeBack = { _ in false }
    show([])
    show(second)
    #expect(tools.markers.isEmpty)
  }

  @Test
  func `another Space starts without the cleared capture's markers`() {
    let rows = makeRows(1 ... 2)
    tools.activate(spaceID: UUID())
    show(rows)
    mark("Marker", at: rows[1])
    show([])
    tools.activate(spaceID: UUID())
    show(rows)
    #expect(tools.markers.isEmpty)
  }

  @Test
  func `Redo takes the brought back markers away and leaves the ones set since`() {
    let old = makeRows(1 ... 3)
    show(old)
    mark("Old", at: old[1])
    show([])
    let new = makeRows(1 ... 2)
    show(new)
    mark("First since", at: new[0])
    mark("Second since", at: new[1])
    let all = restore(old, before: new)
    show(all)
    tools.focus(tools.markers.first?.id)

    tools.willClearAgain(from: old[0].id, upTo: 3)
    let since = [Line(name: "First since", after: 3), Line(name: "Second since", after: 4)]
    expectNoDifference(lines, since)
    #expect(tools.focusedMarkerID == nil)
    show(new)
    expectNoDifference(lines, since)

    show(all)
    expectNoDifference(lines, [Line(name: "Old", after: 1)] + since)
  }

  @Test
  func `Redo before the list has seen the requests come back leaves its markers alone`() {
    let old = makeRows(1 ... 2)
    show(old)
    mark("Old", at: old[1])
    show([])
    let new = makeRows(1 ... 2)
    show(new)
    mark("Since", at: new[1])

    tools.willClearAgain(from: old[0].id, upTo: 2)
    expectNoDifference(lines, [Line(name: "Since", after: 1)])
  }

  @Test
  func `an Undo and its Redo between two looks at the capture move the markers along`() {
    let old = makeRows(1 ... 4)
    show(old)
    show([])
    let new = makeRows(1 ... 3)
    show(new)
    mark("Since", at: new[1])

    _ = restore(old, before: new)
    #expect(show(new) == 4)
    expectNoDifference(lines, [Line(name: "Since", after: 5)])
    #expect(tools.highWater == 7)
  }

  @Test
  func `a few requests that were deleted and come back move no marker`() {
    let rows = makeRows(1 ... 5)
    show(rows)
    mark("Marker", at: rows[2])

    #expect(show(Array(rows.dropFirst(2))) == 0)
    expectNoDifference(lines, [Line(name: "Marker", after: 2)])
    #expect(show(rows) == 0)
    expectNoDifference(lines, [Line(name: "Marker", after: 2)])
    #expect(tools.highWater == 5)
  }

  @Test
  func `requests that come back aren't new, and those captured since still are`() {
    let old = makeRows(1 ... 5)
    show(old)
    show([])
    let new = makeRows(1 ... 4)
    show(new)
    var following = TrafficFollowing()
    following.scrolled(toNewest: false, latest: 2)

    let offset = show(restore(old, before: new))
    #expect(offset == 5)
    following.numbersMoved(by: offset)
    #expect(following.since == 7)
    #expect(TrafficArrivalSummary(rows: tools.rows, after: 7).count == 2)
  }

  @Test
  func `a list that has seen neither the Clear nor the Undo has nothing to move`() {
    let old = makeRows(1 ... 3)
    show(old)
    mark("Marker", at: old[1])
    let new = makeRows(1 ... 2)
    #expect(show(restore(old, before: new)) == 0)
    expectNoDifference(lines, [Line(name: "Marker", after: 1)])
    #expect(tools.highWater == 5)
  }
}
