import CustomDump
import Foundation
import LensFoundation
import ProxyEngine
import Testing
@testable import TransactionDetailUI

struct BodyReadingPlaceTests {
  @Test
  func `a JSON line is found again by its place, whatever its number`() throws {
    let first = try json(#"{"data":{"items":[{"id":1,"price":5},{"id":2,"price":6}]}}"#)
    let second = try json(#"{"a":[1,2,3,4],"data":{"count":9,"items":[{"id":3},{"id":4,"name":"x","price":7}]}}"#)
    let place = BodyReadingPlace(anchor(at: #""price" : 6"#, in: first, distance: -4), in: first)
    expectNoDifference(
      place,
      BodyReadingPlace(
        line: .json(JSONLocation([.key("data"), .key("items"), .index(1), .key("price")])),
        distance: -4,
      ),
    )
    expectNoDifference(place.anchor(in: second), anchor(at: #""price" : 7"#, in: second, distance: -4))
  }

  @Test
  func `a missing field opens at the nearest part of its way that is there`() throws {
    let first = try json(#"{"data":{"items":[{"id":1},{"id":2,"price":6}]},"other":1}"#)
    let place = BodyReadingPlace(anchor(at: #""price" : 6"#, in: first), in: first)

    let noField = try json(#"{"x":0,"data":{"items":[{"id":1},{"id":3}]}}"#)
    let item = try #require(place.anchor(in: noField))
    #expect(line(of: item, in: noField) == "      {")
    #expect(item.offset > anchor(at: #""id" : 1"#, in: noField).offset)

    let shorter = try json(#"{"x":0,"data":{"items":[]}}"#)
    #expect(try line(of: #require(place.anchor(in: shorter)), in: shorter) == #"    "items" : ["#)

    let unrelated = try json(#"{"error":"not found"}"#)
    expectNoDifference(place.anchor(in: unrelated), .top)
  }

  @Test
  func `folded branches are folded by their place, and only where there is something to fold`() throws {
    let first = try json(#"{"a":{"x":1},"b":[{"y":[1]},{"y":[2]}],"c":1}"#)
    var folded = BodyAnchor.top
    folded.foldedLines = Set([#""a" : {"#, #""y" : ["#].map { lineNumber(of: $0, in: first) })
    let place = BodyReadingPlace(folded, in: first)
    expectNoDifference(
      place.folded,
      [JSONLocation([.key("a")]), JSONLocation([.key("b"), .index(0), .key("y")])],
    )
    let second = try json(#"{"0":0,"a":7,"b":[{"y":[1,2,3]}]}"#)
    expectNoDifference(place.anchor(in: second)?.foldedLines, [lineNumber(of: #""y" : ["#, in: second)])
    expectNoDifference(place.branches(missingIn: second), [JSONLocation([.key("a")])])
    let empty = try json(#"{"a":{}}"#)
    expectNoDifference(place.anchor(in: empty)?.foldedLines, [1])
  }

  @Test
  func `the whole document stays folded`() throws {
    let first = try json(#"{"a":1}"#)
    let second = try json(#"[1,2]"#)
    let place = BodyReadingPlace(BodyAnchor(foldedLines: [0]), in: first)
    expectNoDifference(place.anchor(in: second), BodyAnchor(foldedLines: [0]))
  }

  @Test
  func `plain text keeps the number of its line`() {
    let first = BodyText("zero\none\ntwo 값👩‍💻\nthree")
    let second = BodyText("0\n1\n2 is a longer line\n3\n4")
    let place = BodyReadingPlace(BodyAnchor(offset: 14, distance: -3), in: first)
    expectNoDifference(place, BodyReadingPlace(line: .plain(2), column: 5, distance: -3))
    expectNoDifference(place.anchor(in: second), BodyAnchor(offset: 9, distance: -3))
    let short = BodyText("0\n1")
    expectNoDifference(place.anchor(in: short), BodyAnchor(offset: 3, distance: -3))
    #expect(BodyReadingPlace(line: .plain(4)).anchor(in: BodyText(""))?.offset == 0)
  }

  @Test
  func `another kind of text opens at its top`() throws {
    let document = try json(#"{"a":1,"b":2}"#)
    let text = BodyText("one\ntwo\nthree")
    let place = BodyReadingPlace(anchor(at: #""b""#, in: document), in: document)
    expectNoDifference(place.anchor(in: text), .top)
    expectNoDifference(BodyReadingPlace(BodyAnchor(offset: 4), in: text).anchor(in: document), .top)
  }

  @Test
  func `a body read from its start opens the next one at its start`() throws {
    let first = try json(#"{"a":1}"#)
    let second = try json(#"{"0":0,"a":1}"#)
    expectNoDifference(BodyReadingPlace(.top, in: first).anchor(in: second), .top)
    expectNoDifference(BodyReadingPlace(BodyAnchor(distance: 12), in: first).anchor(in: second), .top)
  }

  @Test
  func `a body without the field keeps it in mind for the one after`() throws {
    let first = try json(#"{"a":1,"b":{"c":2}}"#)
    let without = try json(#"{"a":1}"#)
    let third = try json(#"{"0":0,"a":1,"b":{"c":3}}"#)
    let start = anchor(at: #""c" : 2"#, in: first)
    let wanted = BodyReading(text: first, anchor: start, opened: .top).place
    let opened = try #require(wanted.anchor(in: without))
    var reading = BodyReading(text: without, anchor: opened, opened: opened, wanted: wanted)
    expectNoDifference(reading.place.anchor(in: third), anchor(at: #""c" : 3"#, in: third))
    reading.anchor = anchor(at: #""a""#, in: without)
    #expect(reading.hasMoved)
    expectNoDifference(reading.place.anchor(in: third), anchor(at: #""a""#, in: third))
  }

  @Test
  func `JSON that arrived in parts keeps the value that was read`() throws {
    let whole = #"{"b":[{"price":5},{"price":6}],"a":"x"}"#
    let part = BodyText(String(whole.prefix(29)))
    let document = try json(whole)
    let start = BodyAnchor(offset: (whole as NSString).range(of: "6").location, distance: -3)
    var reading = BodyReading(text: part, anchor: start, opened: .top)
    let atSix = anchor(at: #""price" : 6"#, in: document, distance: -3)
    expectNoDifference(reading.place(inWhole: document).anchor(in: document), atSix)
    expectNoDifference(
      reading.place(inWhole: BodyText(whole)),
      BodyReadingPlace(line: .plain(0), column: start.offset, distance: -3),
    )

    let folded = JSONLocation([.key("a")])
    let before = BodyReadingPlace(line: .json(JSONLocation([.key("a")])), folded: [folded])
    reading.wanted = before
    #expect(reading.place(inWhole: document).folded == [folded])
    (reading.anchor, reading.opened) = (.top, .top)
    expectNoDifference(reading.place(inWhole: document), before)
    reading.wanted = nil
    expectNoDifference(reading.place(inWhole: document), BodyReadingPlace())
  }

  @Test
  func `lines are counted over every kind of character`() {
    let text = BodyText("a\n값\n👩‍💻x\n\nend\n")
    let starts = [0, 2, 4, 11, 12, 16]
    for (number, start) in starts.enumerated() {
      #expect(text.offset(ofLine: number, column: 0) == start)
      #expect(text.line(at: start) == (number, 0))
    }
    #expect(text.length == 16)
    #expect(text.offset(ofLine: 1, column: 9) == 3)
  }
}

struct BodyOpeningPlanTests {
  private func following(_ text: BodyText, _ anchor: BodyAnchor) -> BodyOpeningPlan.Start {
    .following(BodyReading(text: text, anchor: anchor, opened: .top))
  }

  @Test
  func `the same text opens where it was left without looking for it`() throws {
    let text = try json(#"{"a":1,"b":2}"#)
    let left = BodyAnchor(offset: 5, distance: -2, foldedLines: [0])
    let other = try json(#"{"b":2}"#)
    let plan = BodyOpeningPlan(starts: [
      (.left(left, length: text.length, wanted: nil), 3),
      (following(other, anchor(at: #""b""#, in: other)), 2),
    ])
    expectNoDifference(plan.opening(for: text), BodyOpening(anchor: left, movement: 3))
    let changed = try json(#"{"a":1,"b":2,"c":3}"#)
    let opening = plan.opening(for: changed)
    expectNoDifference(opening.anchor, anchor(at: #""b""#, in: changed))
    #expect(opening.movement == 2)
  }

  @Test
  func `the filter's first match decides, and the folds that don't hide it stay`() throws {
    let first = try json(#"{"a":[1,2],"b":{"c":"needle"},"d":[3]}"#)
    var read = anchor(at: #""d""#, in: first)
    read.foldedLines = Set([#""a" : ["#, #""b" : {"#].map { lineNumber(of: $0, in: first) })
    var plan = BodyOpeningPlan(starts: [(following(first, read), 1)])
    plan.terms = [BodySearchTerm(kind: .contains, value: "needle")]
    let second = try json(#"{"a":[1,2],"b":{"c":"needle needle"},"d":[3]}"#)
    let opening = plan.opening(for: second)
    let match = (second.string as NSString).range(of: "needle")
    #expect(opening.match == match)
    #expect(opening.matches?.ranges.count == 2)
    expectNoDifference(opening.anchor, BodyAnchor(foldedLines: [lineNumber(of: #""a" : ["#, in: second)]))

    plan.terms = [BodySearchTerm(kind: .contains, value: "absent")]
    let without = plan.opening(for: second)
    #expect(without.match == nil)
    expectNoDifference(without.anchor.offset, anchor(at: #""d""#, in: second).offset)
  }

  @Test
  func `a place past what the JSON viewer lays out at once opens at the top`() throws {
    let filler = String(repeating: "x", count: BodyOpeningPlan.reach)
    let near = try json(#"{"z":1}"#)
    let far = try json(#"{"a":"\#(filler)","z":2}"#)
    let plan = BodyOpeningPlan(starts: [(following(near, anchor(at: #""z""#, in: near)), 1)])
    let opening = plan.opening(for: far)
    expectNoDifference(opening.anchor, .top)
    #expect(opening.wanted?.line == .json(JSONLocation([.key("z")])))
    let left = BodyAnchor(offset: anchor(at: #""z""#, in: far).offset, distance: 12, foldedLines: [0])
    let back = BodyOpeningPlan(starts: [(.left(left, length: far.length, wanted: nil), 1)])
    expectNoDifference(back.opening(for: far).anchor, BodyAnchor(foldedLines: [0]))
    let match = BodyOpeningPlan(terms: [BodySearchTerm(kind: .contains, value: "z")])
    #expect(match.opening(for: far).match == (far.string as NSString).range(of: "z"))
    let text = BodyText("start\n" + filler + "\nend")
    let lines = BodyOpeningPlan(starts: [(following(BodyText("a\nb\nc"), BodyAnchor(offset: 4)), 1)])
    #expect(lines.opening(for: text).anchor.offset == BodyOpeningPlan.reach + 7)
  }

  @Test
  func `a search that is late opens at the top and never says it found nothing`() throws {
    let first = try json(#"{"a":1,"b":2}"#)
    var plan = BodyOpeningPlan(starts: [(following(first, anchor(at: #""b""#, in: first)), 1)])
    expectNoDifference(plan.opening(for: first, isLate: { true }), .top)
    plan.terms = [BodySearchTerm(kind: .contains, value: "b")]
    let late = plan.opening(for: first, isLate: { true })
    #expect(late.anchor == .top)
    #expect(late.match == nil)
    #expect(late.matches == nil)
  }

  @Test
  func `what isn't found in time isn't waited for`() async {
    let slow = BodyOpeningPlan(terms: [BodySearchTerm(kind: .regex, value: "(a+)+$")])
    let text = BodyText(String(repeating: "a", count: 40) + "b")
    #expect(await slow.opening(for: text, before: {
    }) == nil)
    #expect(await BodyOpeningPlan().opening(for: text, before: nil) == .top)
  }

  @Test
  func `a place is found however late its body came`() async throws {
    let items = (0 ..< 12000).map { #"{"id":\#($0),"price":\#($0)}"# }.joined(separator: ",")
    let first = try json("[\(items)]")
    let second = try json(#"[{"id":-1},\#(items)]"#)
    let plan = BodyOpeningPlan(starts: [(following(first, anchor(at: #""price" : 70"#, in: first)), 1)])
    #expect(plan.effort(forLength: second.length) > BodyOpeningPlan.drawingEffort)
    let opening = await plan.opening(for: second, before: {
    })
    expectNoDifference(opening?.anchor, anchor(at: #""price" : 69"#, in: second))
  }

  @Test
  func `only a little work is done while a body is drawn`() throws {
    let short = try json(#"{"a":1}"#)
    let long = BodyText(String(repeating: "x", count: BodyOpeningPlan.drawingEffort))
    func isDoneWhileDrawing(_ plan: BodyOpeningPlan, length: Int) -> Bool {
      plan.effort(forLength: length) <= BodyOpeningPlan.drawingEffort
    }
    #expect(isDoneWhileDrawing(BodyOpeningPlan(), length: .max))
    let place = BodyOpeningPlan(starts: [(following(short, .top), 0)])
    #expect(isDoneWhileDrawing(place, length: 10000))
    #expect(!isDoneWhileDrawing(place, length: long.length))
    #expect(!isDoneWhileDrawing(BodyOpeningPlan(starts: [(following(long, .top), 0)]), length: 100))
    let folded = BodyAnchor(foldedLines: Set(0 ..< 200))
    #expect(!isDoneWhileDrawing(BodyOpeningPlan(starts: [(following(short, folded), 0)]), length: 10000))
    let left = BodyOpeningPlan(starts: [(.left(.top, length: long.length, wanted: nil), 1), (following(long, .top), 0)])
    #expect(isDoneWhileDrawing(left, length: long.length))
    #expect(!isDoneWhileDrawing(left, length: long.length - 1))
    #expect(!isDoneWhileDrawing(BodyOpeningPlan(terms: [BodySearchTerm(kind: .regex, value: "a")]), length: 10))
  }
}

private func json(_ source: String) throws -> BodyText {
  try BodyText(JSONLines(prettyJSON: #require(JSONPrettyPrinter.prettyPrint(Data(source.utf8)))))
}

private func lineNumber(of part: String, in text: BodyText) -> Int {
  text.string.components(separatedBy: "\n").firstIndex { $0.contains(part) } ?? -1
}

private func anchor(at part: String, in text: BodyText, distance: CGFloat = 0) -> BodyAnchor {
  BodyAnchor(offset: text.offset(ofLine: lineNumber(of: part, in: text), column: 0), distance: distance)
}

private func line(of anchor: BodyAnchor, in text: BodyText) -> String {
  text.string.components(separatedBy: "\n")[text.line(at: anchor.offset).number]
}
