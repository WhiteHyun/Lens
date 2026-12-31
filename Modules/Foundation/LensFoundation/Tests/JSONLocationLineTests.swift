import Foundation
import Testing
@testable import LensFoundation

struct JSONLocationLineTests {
  fileprivate static let document = """
    {
      "a" : [
        1,
        {
          "b" : null,
          "c" : [

          ]
        },
        [
          "x",
          "y"
        ]
      ],
      "key with \\" quote and : colon" : true,
      "text" : "ends with a bracket {",
      "z" : {
        "price" : 3
      }
    }
    """.components(separatedBy: "\n")

  @Test
  func `every line has the place that reading the whole document gives it`() {
    let places = JSONLocation.lines(ofPrettyJSON: Self.document)
    #expect(places.count == Self.document.count)
    for (number, place) in places.enumerated() {
      #expect(JSONLocation(ofLine: number, inPrettyJSON: Self.document) == place, "line \(number)")
    }
  }

  @Test
  func `every place is on the line it came from`() throws {
    for (number, place) in JSONLocation.lines(ofPrettyJSON: Self.document).enumerated() {
      guard let place else { continue }
      let found = try #require(place.nearestLine(inPrettyJSON: Self.document))
      #expect(found.line == number)
      #expect(found.depth == place.components.count)
    }
  }

  @Test(arguments: [
    ([.key("z"), .key("cost")], 16, 1),
    ([.key("a"), .index(7), .key("b")], 1, 1),
    ([.key("text"), .key("b")], 15, 1),
    ([.key("a"), .key("b")], 1, 1),
    ([.key("z"), .index(0)], 16, 1),
    ([.key("other"), .key("price")], 0, 0),
    ([.index(0)], 0, 0),
    ([], 0, 0),
  ] as [([JSONLocation.Component], Int, Int)])
  func `a place the document lacks is at its nearest container`(
    way: [JSONLocation.Component],
    line: Int,
    depth: Int,
  ) throws {
    let found = try #require(JSONLocation(way).nearestLine(inPrettyJSON: Self.document))
    #expect(found.line == line)
    #expect(found.depth == depth)
  }

  @Test
  func `lines outside the document and texts laid out otherwise have none`() {
    #expect(JSONLocation(ofLine: -1, inPrettyJSON: Self.document) == nil)
    #expect(JSONLocation(ofLine: Self.document.count, inPrettyJSON: Self.document) == nil)
    #expect(JSONLocation(ofLine: 1, inPrettyJSON: ["hello", "  world"]) == nil)
    #expect(JSONLocation([.key("a")]).nearestLine(inPrettyJSON: [])?.depth == 0)
    #expect(JSONLocation([.key("a")]).nearestLine(inPrettyJSON: ["hello"])?.depth == 0)
  }

  @Test
  func `a search that is cancelled finds nothing`() {
    let long = ["["] + Array(repeating: "  1,", count: 9000) + ["  2", "]"]
    let place = JSONLocation([.index(9000)])
    #expect(place.nearestLine(inPrettyJSON: long)?.line == 9001)
    #expect(place.nearestLine(inPrettyJSON: long, isCancelled: { true }) == nil)
  }
}

struct JSONLocationOffsetTests {
  @Test(arguments: [
    ("|{\"a\":1}", nil),
    ("{|\"a\":1}", "$.a"),
    ("{\"a|\":1}", "$.a"),
    ("{\"a\"|:1}", "$.a"),
    ("{\"a\":|1}", "$.a"),
    ("{\"a\":1|,\"b\":2}", "$.a"),
    ("{\"a\":1,|\"b\":2}", "$.b"),
    ("[1,|2]", "$[1]"),
    ("{\"a\": {\"b\": 1,|  \"c\": 2}}", "$.a"),
    ("{\"a\":[|{\"b\":1}]}", "$.a[0]"),
    ("{\"a\":[{\"b\":1|}]}", "$.a[0]"),
    ("{\"a\":[{\"b\":1}|]}", "$.a"),
    ("{\"a\":[{\"b\":1},{\"b\":[1,2,|3", "$.a[1].b[2]"),
    ("{\"a\":[{\"b\":\"so|me", "$.a[0].b"),
    ("{\"a\":[{\"b\":1,\"ne|x", "$.a[0]"),
    ("{\"a\":[|", "$.a[0]"),
    ("{\"a\":{|", "$.a"),
    ("{\"a,[{\\\"b\":\"x\\\\\",\"c\":|1}", "$.c"),
    ("{\"값\":\"👩‍💻,{\",\"나\":[\"🌿\",|1]}", "$.나[1]"),
    ("|", nil),
    ("tr|ue", nil),
  ] as [(String, String?)])
  func `what is at an offset`(marked: String, place: String?) {
    let cursor = (marked as NSString).range(of: "|")
    let text = (marked as NSString).replacingCharacters(in: cursor, with: "")
    #expect(JSONLocation(atOffset: cursor.location, inJSON: text)?.expression == place)
  }

  @Test
  func `reading a document through comes by every place in the order of its lines`() throws {
    let document = JSONLocationLineTests.document
    let object = try JSONSerialization.jsonObject(with: Data(document.joined(separator: "\n").utf8))
    let sent = try #require(String(
      data: JSONSerialization.data(withJSONObject: object, options: .sortedKeys),
      encoding: .utf8,
    ))
    var places = [JSONLocation]()
    for offset in 0 ..< sent.utf16.count {
      guard let place = JSONLocation(atOffset: offset, inJSON: sent), !places.contains(place) else { continue }
      places.append(place)
    }
    #expect(places == JSONLocation.lines(ofPrettyJSON: document).compactMap(\.self))
  }
}
