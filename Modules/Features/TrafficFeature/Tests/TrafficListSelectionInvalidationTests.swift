import CustomDump
import Dependencies
import Foundation
import Testing
@testable import TrafficFeature

struct TrafficListSelectionInvalidationTests {
  private let rows: [UUID] = (0 ..< 4).map { UUID($0) }

  private func several(_ ids: [UUID], cursor: UUID? = nil) -> TrafficListSelectionModel {
    var model = TrafficListSelectionModel()
    model.selectAll(ids, start: cursor)
    return model
  }

  @Test
  func `nothing selected stays nothing`() {
    expectNoDifference(TrafficSelection().shown(in: []), TrafficSelection())
    expectNoDifference(TrafficSelection().shown(in: rows), TrafficSelection())
  }

  @Test(arguments: [true, false])
  func `a listed request stays as it is, and one that isn't listed goes`(isOpen: Bool) {
    let selection = TrafficSelection(row: rows[1], isOpen: isOpen)
    expectNoDifference(selection.shown(in: rows), selection)
    expectNoDifference(selection.shown(in: [rows[0], rows[2]]), TrafficSelection())
    expectNoDifference(selection.shown(in: []), TrafficSelection())
  }

  @Test
  func `of several rows the ones that are listed stay`() {
    let selection = TrafficSelection(rows: several(Array(rows.prefix(3)), cursor: rows[2]))
    expectNoDifference(selection.shown(in: rows), selection)
    expectNoDifference(
      selection.shown(in: [rows[0], rows[1], rows[3]]),
      TrafficSelection(rows: several([rows[0], rows[1]])),
    )
    expectNoDifference(selection.shown(in: [rows[1], rows[3]]), TrafficSelection(row: rows[1]))
    expectNoDifference(selection.shown(in: [rows[3]]), TrafficSelection())
  }

  @Test
  func `without the open request nothing of several rows stays`() {
    let selection = TrafficSelection(row: rows[1], isOpen: true, rows: several(Array(rows.prefix(3)), cursor: rows[1]))
    expectNoDifference(selection.shown(in: [rows[0], rows[2]]), TrafficSelection())
    expectNoDifference(selection.shown(in: [rows[1], rows[3]]), TrafficSelection(row: rows[1], isOpen: true))
  }

  @Test
  func `with none of several rows left the open request goes as well, though it is listed`() {
    let selection = TrafficSelection(row: rows[3], isOpen: true, rows: several(Array(rows.prefix(3))))
    expectNoDifference(selection.shown(in: rows), selection)
    expectNoDifference(selection.shown(in: [rows[3]]), TrafficSelection())
  }

  private func comparison(over opened: Int) -> TrafficSelection {
    TrafficSelection(
      row: rows[opened],
      isOpen: true,
      rows: several([rows[1], rows[2]]),
      comparison: RequestPair(older: rows[1], newer: rows[2]),
    )
  }

  @Test(arguments: [1, 2, 3])
  func `the dock goes on with what is left of the two`(opened: Int) {
    let selection = comparison(over: opened)
    expectNoDifference(selection.shown(in: rows), selection)
    for left in [rows[1], rows[2]] {
      expectNoDifference(selection.shown(in: [rows[0], left, rows[3]]), TrafficSelection(row: left, isOpen: true))
    }
    expectNoDifference(selection.shown(in: [rows[0], rows[3]]), TrafficSelection())
  }

  @Test
  func `without the third request underneath the comparison is over the newer one`() {
    let listed = Array(rows.prefix(3))
    expectNoDifference(comparison(over: 3).shown(in: listed), comparison(over: 2))
    expectNoDifference(comparison(over: 3).shown(in: listed.reversed()), comparison(over: 2))
  }
}
