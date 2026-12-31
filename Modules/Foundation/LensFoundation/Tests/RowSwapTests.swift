import Foundation
import Testing
@testable import LensFoundation

struct RowSwapTests {
  private func row(_ id: Int, _ name: String = "") -> HeaderField {
    HeaderField(id: Self.id(id), name: name, value: name.lowercased())
  }

  private static func id(_ id: Int) -> UUID {
    UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, UInt8(id)))
  }

  private func swap(_ rows: inout [HeaderField], _ change: (inout [HeaderField]) -> Void) -> RowSwap<HeaderField> {
    let before = rows
    change(&rows)
    return RowSwap(from: rows, backTo: before)
  }

  @Test(arguments: 0 ..< 4)
  func `a removed row comes back in its place, and goes again`(index: Int) {
    let all = [row(1, "A"), row(2, "B"), row(3, "C"), row(4, "D")]
    var rows = all
    let undo = swap(&rows) { $0.remove(at: index) }
    let removed = rows

    let redo = swap(&rows) { undo.apply(to: &$0) }
    #expect(rows == all)
    redo.apply(to: &rows)
    #expect(rows == removed)
  }

  @Test
  func `rows removed one after another come back in the same order`() {
    let all = [row(1, "A"), row(2, "B"), row(3, "C"), row(4, "D")]
    var rows = all
    var steps = [RowSwap<HeaderField>]()
    for name in ["B", "C", "A", "D"] {
      steps.append(swap(&rows) { $0.removeAll { $0.name == name } })
    }
    #expect(rows.isEmpty)
    while let step = steps.popLast() {
      step.apply(to: &rows)
    }
    #expect(rows == all)
  }

  @Test
  func `a row comes back beside its neighbours when others have gone or changed`() {
    var rows = [row(1), row(2, "B"), row(3, "C")]
    let undo = swap(&rows) { $0.remove(at: 1) }
    rows.remove(at: 0)
    rows[0].value = "typed since"
    rows.append(row(5, "E"))

    undo.apply(to: &rows)
    #expect(rows.map(\.name) == ["B", "C", "E"])
    #expect(rows[1].value == "typed since")
  }

  @Test
  func `a row that is back already isn't doubled`() {
    var rows = [row(1, "A"), row(2, "B")]
    let undo = swap(&rows) { $0.remove(at: 0) }
    undo.apply(to: &rows)
    undo.apply(to: &rows)
    #expect(rows == [row(1, "A"), row(2, "B")])
  }

  @Test
  func `a pasted list goes as one, and comes back with what was typed in it since`() {
    let fields = [PastedField(name: "X", value: "x"), PastedField(name: "Y", value: "y"), PastedField(name: "Z", value: "z")]
    var rows = [row(1, "A"), row(2), row(3, "C")]
    let empty = rows
    var next = 10
    let undo = swap(&rows) { rows in
      rows.paste(fields, into: Self.id(2)) { id, field in
        next += 1
        return HeaderField(id: id ?? Self.id(next), name: field.name, value: field.value)
      }
    }
    #expect(rows.map(\.name) == ["A", "X", "Y", "Z", "C"])
    #expect(rows[1].id == Self.id(2))

    rows[3].value = "typed since"
    let redo = swap(&rows) { undo.apply(to: &$0) }
    #expect(rows == empty)
    redo.apply(to: &rows)
    #expect(rows.map(\.value) == ["a", "x", "y", "typed since", "c"])
  }

  @Test
  func `a field writes to its own row only, wherever it is by now`() {
    var rows = [row(1, "A"), row(2, "B")]
    rows.remove(at: 0)
    rows[row: Self.id(1), \.name, gone: ""] = "typed in the row that went"
    #expect(rows == [row(2, "B")])
    #expect(rows[row: Self.id(1), \.name, gone: ""].isEmpty)
    rows[row: Self.id(2), \.name, gone: ""] = "Bee"
    #expect(rows.map(\.name) == ["Bee"])
  }

  @Test
  func `pairs pasted into Params reach the address as they were spelled`() throws {
    var query = RequestQuery("https://example.com/s?a=1&z=9")
    query.append()
    let id = try #require(query.rows.last?.id)
    #expect(query.address == "https://example.com/s?a=1&z=9")

    let fields = try #require(PastedFields.parameters(in: "q=a%2Fb+c&w=x y&v={{page}}#top"))
    let before = query.rows
    query.paste(fields, into: id)
    #expect(query.rows.map(\.value) == ["1", "9", "a/b+c", "x y", "{{page}}#top"])
    #expect(query.address == "https://example.com/s?a=1&z=9&q=a%2Fb+c&w=x%20y&v={{page}}%23top")
    #expect(Set(query.rows.map(\.id)).count == 5)

    RowSwap(from: query.rows, backTo: before).apply(to: &query.rows)
    #expect(query.address == "https://example.com/s?a=1&z=9")
    query.append()
    #expect(query.rows.last?.id == 5)
  }

  @Test
  func `a parameter that comes back keeps its spelling and its checkbox`() {
    var query = RequestQuery("/s?a=%2f1&b=a+b&c")
    query.rows[1].enabled = false
    let before = query.rows
    query.rows.remove(at: 0)
    query.rows.remove(at: 0)
    #expect(query.address == "/s?c")
    RowSwap(from: query.rows, backTo: before).apply(to: &query.rows)
    #expect(query.address == "/s?a=%2f1&c")
    query.rows[1].enabled = true
    #expect(query.address == "/s?a=%2f1&b=a+b&c")
  }
}
