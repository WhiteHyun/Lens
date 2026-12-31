import CustomDump
import Foundation
import SwiftUI
import Testing
@testable import TrafficFeature

@MainActor
struct TrafficListSelectionModelTests {
  @Test
  func `arrow navigation reads the scroll anchor only when the cursor is missing`() {
    let ids = Self.ids(count: 4)
    var selection = TrafficListSelectionModel()
    var lookups = 0
    func topRow() -> UUID? {
      lookups += 1
      return ids[1]
    }

    let first = selection.move(by: 1, extending: false, orderedIDs: ids, fallbackID: topRow())
    #expect(first == ids[1])
    #expect(lookups == 1)
    let next = selection.move(by: 1, extending: true, orderedIDs: ids, fallbackID: topRow())
    #expect(next == ids[2])
    #expect(selection.ids == [ids[1], ids[2]])
    #expect(lookups == 1)

    let filtered = selection.move(by: -1, extending: false, orderedIDs: ids.prefix(2), fallbackID: topRow())
    #expect(filtered == ids[1])
    #expect(lookups == 2)
  }

  @Test
  func `replace and toggle selection mirror macOS list behavior`() {
    let ids = Self.ids(count: 3)
    var selection = TrafficListSelectionModel()

    selection.select(ids[0], behavior: .replace, orderedIDs: ids)
    #expect(selection.ids == [ids[0]])

    selection.select(ids[1], behavior: .toggle, orderedIDs: ids)
    #expect(selection.ids == [ids[0], ids[1]])

    selection.select(ids[0], behavior: .toggle, orderedIDs: ids)
    #expect(selection.ids == [ids[1]])
  }

  @Test
  func `pruning drops the selected rows that left the list`() {
    let ids = Self.ids(count: 4)
    var selection = TrafficListSelectionModel()
    selection.select(ids[0], behavior: .replace, orderedIDs: ids)
    selection.select(ids[2], behavior: .toggle, orderedIDs: ids)
    selection.select(ids[3], behavior: .toggle, orderedIDs: ids)

    let listed = [ids[0], ids[1]]
    let dropped = selection.prune(toListed: listed)
    #expect(dropped)
    #expect(selection.ids == [ids[0]])
    #expect(selection.anchorID == ids[0])
    #expect(selection.cursorID == ids[0])

    let droppedAgain = selection.prune(toListed: listed)
    #expect(!droppedAgain)
    let moved = selection.move(by: 1, extending: false, orderedIDs: listed, fallbackID: nil)
    #expect(moved == ids[1])
  }

  @Test
  func `a cursor whose row left moves to the topmost row still selected`() {
    let ids = Self.ids(count: 5)
    var selection = TrafficListSelectionModel()
    selection.select(ids[3], behavior: .replace, orderedIDs: ids)
    selection.select(ids[1], behavior: .toggle, orderedIDs: ids)
    selection.select(ids[4], behavior: .toggle, orderedIDs: ids)

    let listed = Array(ids.prefix(4))
    let dropped = selection.prune(toListed: listed)
    #expect(dropped)
    #expect(selection.ids == [ids[1], ids[3]])
    #expect(selection.cursorID == ids[1])
    let moved = selection.move(by: 1, extending: false, orderedIDs: listed, fallbackID: nil)
    #expect(moved == ids[2])
  }

  @Test
  func `pruning changes nothing while every selected row is listed`() {
    let ids = Self.ids(count: 4)
    var selection = TrafficListSelectionModel()
    selection.select(ids[1], behavior: .replace, orderedIDs: ids)
    selection.select(ids[3], behavior: .toggle, orderedIDs: ids)
    let before = selection

    let dropped = selection.prune(toListed: ids)
    #expect(!dropped)
    #expect(selection == before)
  }

  @Test
  func `pruning keeps the anchor and cursor while their rows stay`() {
    let ids = Self.ids(count: 3)
    var selection = TrafficListSelectionModel()
    selection.select(ids[2], behavior: .replace, orderedIDs: ids)
    selection.select(ids[0], behavior: .toggle, orderedIDs: ids)

    let dropped = selection.prune(toListed: [ids[0], ids[1]])
    #expect(dropped)
    #expect(selection.ids == [ids[0]])
    #expect(selection.anchorID == ids[0])
    #expect(selection.cursorID == ids[0])
  }

  @Test
  func `shift selection spans the stable identity range`() {
    let ids = Self.ids(count: 6)
    var selection = TrafficListSelectionModel()

    selection.select(ids[1], behavior: .replace, orderedIDs: ids)
    selection.select(ids[4], behavior: .extend(additive: false), orderedIDs: ids)

    #expect(selection.ids == Set(ids[1 ... 4]))
    #expect(selection.anchorID == ids[1])
    #expect(selection.cursorID == ids[4])
  }

  @Test
  func `command shift adds a range to the existing selection`() {
    let ids = Self.ids(count: 6)
    var selection = TrafficListSelectionModel()

    selection.select(ids[0], behavior: .replace, orderedIDs: ids)
    selection.select(ids[3], behavior: .toggle, orderedIDs: ids)
    selection.select(ids[5], behavior: .extend(additive: true), orderedIDs: ids)

    #expect(selection.ids == [ids[0], ids[3], ids[4], ids[5]])
  }

  @Test
  func `arrow movement starts at the visible fallback and clamps at an edge`() throws {
    let ids = Self.ids(count: 4)
    var selection = TrafficListSelectionModel()

    let fallbackResult = selection.move(
      by: 1,
      extending: false,
      orderedIDs: ids,
      fallbackID: ids[2],
    )
    let fallback = try #require(fallbackResult)
    #expect(fallback == ids[2])
    #expect(selection.ids == [ids[2]])

    let nextResult = selection.move(
      by: 1,
      extending: false,
      orderedIDs: ids,
      fallbackID: nil,
    )
    let next = try #require(nextResult)
    #expect(next == ids[3])

    let clampedResult = selection.move(
      by: 1,
      extending: false,
      orderedIDs: ids,
      fallbackID: nil,
    )
    let clamped = try #require(clampedResult)
    #expect(clamped == ids[3])
  }

  @Test
  func `a press selects its row at once, and only that one`() {
    let ids = Self.ids(count: 4)
    var selection = TrafficListSelectionModel()
    selection.press(ids[2], behavior: .replace, orderedIDs: ids)
    #expect(selection.ids == [ids[2]])
    #expect(selection.cursorID == ids[2])

    selection.select(ids[3], behavior: .extend(additive: false), orderedIDs: ids)
    selection.press(ids[0], behavior: .replace, orderedIDs: ids)
    #expect(selection.ids == [ids[0]])
  }

  @Test
  func `a press on one of several selected rows keeps them all until it is let go`() {
    let ids = Self.ids(count: 4)
    var selection = TrafficListSelectionModel()
    selection.select(ids[0], behavior: .replace, orderedIDs: ids)
    selection.select(ids[2], behavior: .extend(additive: false), orderedIDs: ids)

    selection.press(ids[1], behavior: .replace, orderedIDs: ids)
    #expect(selection.ids == Set(ids[0 ... 2]))

    selection.select(ids[1], behavior: .replace, orderedIDs: ids)
    #expect(selection.ids == [ids[1]])
  }

  @Test
  func `the keys held decide what the press does`() throws {
    let ids = Self.ids(count: 5)
    var selection = TrafficListSelectionModel()
    func press(_ row: Int, _ keys: EventModifiers) throws {
      let behavior = try #require(TrafficListSelectionModel.Behavior(keys))
      selection.press(ids[row], behavior: behavior, orderedIDs: ids)
    }

    try press(0, [])
    #expect(selection.ids == [ids[0]])
    try press(2, .command)
    #expect(selection.ids == [ids[0], ids[2]])
    try press(4, [.command, .shift])
    #expect(selection.ids == [ids[0], ids[2], ids[3], ids[4]])
    try press(3, .command)
    #expect(selection.ids == [ids[0], ids[2], ids[4]])

    #expect(TrafficListSelectionModel.Behavior(.shift) == nil)
  }

  @Test
  func `external selection synchronization resets range metadata`() {
    let id = UUID()
    var selection = TrafficListSelectionModel()

    selection.synchronize(with: id)
    #expect(selection.ids == [id])
    #expect(selection.anchorID == id)
    #expect(selection.cursorID == id)

    selection.synchronize(with: nil)
    #expect(selection.ids.isEmpty)
    #expect(selection.anchorID == nil)
    #expect(selection.cursorID == nil)
  }

  @Test
  func `Select All keeps the row the arrow keys go on from`() {
    let ids = Self.ids(count: 4)
    var selection = TrafficListSelectionModel()
    selection.select(ids[2], behavior: .replace, orderedIDs: ids)

    selection.selectAll(ids, start: ids[0])
    #expect(selection.ids == Set(ids))
    #expect(selection.cursorID == ids[2])
    let moved = selection.move(by: 1, extending: false, orderedIDs: ids, fallbackID: nil)
    #expect(moved == ids[3])
    #expect(selection.ids == [ids[3]])
  }

  @Test
  func `Select All with nothing selected starts the arrow keys at the first row in sight`() {
    let ids = Self.ids(count: 4)
    var selection = TrafficListSelectionModel()
    selection.selectAll(ids, start: ids[1])
    #expect(selection.cursorID == ids[1])
    #expect(selection.anchorID == ids[1])

    selection = TrafficListSelectionModel()
    selection.selectAll(ids, start: nil)
    #expect(selection.cursorID == ids[0])

    selection.synchronize(with: UUID())
    selection.selectAll(ids, start: ids[2])
    #expect(selection.cursorID == ids[2])

    selection.selectAll([UUID](), start: nil)
    #expect(selection.ids.isEmpty)
    #expect(selection.cursorID == nil)
  }

  @Test
  func `Home and End select the first and the last row`() {
    let ids = Self.ids(count: 5)
    var selection = TrafficListSelectionModel()
    selection.select(ids[2], behavior: .replace, orderedIDs: ids)

    let last = selection.move(to: .bottom, extending: false, orderedIDs: ids)
    #expect(last == ids[4])
    #expect(selection.ids == [ids[4]])
    let first = selection.move(to: .top, extending: false, orderedIDs: ids)
    #expect(first == ids[0])
    #expect(selection.ids == [ids[0]])

    let none = selection.move(to: .top, extending: false, orderedIDs: [UUID]())
    #expect(none == nil)
    #expect(selection.ids == [ids[0]])
  }

  @Test
  func `with Shift they select everything on the way there`() {
    let ids = Self.ids(count: 5)
    var selection = TrafficListSelectionModel()
    selection.select(ids[2], behavior: .replace, orderedIDs: ids)

    _ = selection.move(to: .bottom, extending: true, orderedIDs: ids)
    #expect(selection.ids == Set(ids[2...]))
    _ = selection.move(to: .top, extending: true, orderedIDs: ids)
    #expect(selection.ids == Set(ids[...2]))
    #expect(selection.anchorID == ids[2])
    #expect(selection.cursorID == ids[0])
  }

  private static func ids(count: Int) -> [UUID] {
    (0 ..< count).map { _ in UUID() }
  }
}

@MainActor
struct TrafficDeletedPlaceTests {
  private let ids: [UUID] = (0 ..< 6).map { _ in UUID() }

  @Test
  func `it is between the rows that are left on either side`() {
    let selection = TrafficListSelection()
    selection.model.select(ids[1], behavior: .replace, orderedIDs: ids)
    selection.model.select(ids[3], behavior: .extend(additive: false), orderedIDs: ids)

    selection.willDelete(Set(ids[1 ... 3]), from: ids)
    expectNoDifference(selection.deletedPlace, TrafficListSelection.DeletedPlace(above: ids[0], below: ids[4]))
  }

  @Test
  func `of rows that don't touch it is beside the one clicked last`() {
    let selection = TrafficListSelection()
    selection.model.select(ids[0], behavior: .replace, orderedIDs: ids)
    selection.model.select(ids[4], behavior: .toggle, orderedIDs: ids)

    selection.willDelete([ids[0], ids[4]], from: ids)
    expectNoDifference(selection.deletedPlace, TrafficListSelection.DeletedPlace(above: ids[3], below: ids[5]))
  }

  @Test
  func `it is not beside a row that a click took out of the selection`() {
    let selection = TrafficListSelection()
    selection.model.select(ids[1], behavior: .replace, orderedIDs: ids)
    selection.model.select(ids[2], behavior: .toggle, orderedIDs: ids)
    selection.model.select(ids[5], behavior: .toggle, orderedIDs: ids)
    selection.model.select(ids[5], behavior: .toggle, orderedIDs: ids)

    selection.willDelete([ids[1], ids[2]], from: ids)
    expectNoDifference(selection.deletedPlace, TrafficListSelection.DeletedPlace(above: ids[0], below: ids[3]))
  }

  @Test
  func `there is none while a row is still selected, or when none was`() {
    let selection = TrafficListSelection()
    selection.willDelete([ids[2]], from: ids)
    #expect(selection.deletedPlace == nil)

    selection.model.synchronize(with: ids[1])
    selection.willDelete([ids[2]], from: ids)
    #expect(selection.deletedPlace == nil)
  }

  @Test
  func `it lasts until something is selected`() {
    let selection = TrafficListSelection()
    selection.model.synchronize(with: ids[2])
    selection.willDelete([ids[2]], from: ids)

    selection.model.synchronize(with: nil)
    #expect(selection.deletedPlace != nil)
    selection.model.synchronize(with: ids[5])
    #expect(selection.deletedPlace == nil)
  }

  @Test
  func `a step goes to its own side, or to the other one where nothing is left`() {
    let place = TrafficListSelection.DeletedPlace(above: ids[1], below: ids[3])
    #expect(place.row(by: -1, in: ids) == ids[1])
    #expect(place.row(by: 1, in: ids) == ids[3])
    #expect(place.row(by: 1, in: ids.prefix(3)) == ids[1])
    #expect(place.row(by: -1, in: ids.suffix(3)) == ids[3])
    #expect(place.row(by: 1, in: ids.suffix(2)) == nil)

    let end = TrafficListSelection.DeletedPlace(above: ids[4], below: nil)
    #expect(end.row(by: 1, in: ids) == ids[4])
  }
}
