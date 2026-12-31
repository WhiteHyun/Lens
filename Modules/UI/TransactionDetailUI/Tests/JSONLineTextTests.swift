import CustomDump
import Foundation
import ProxyEngine
import Testing
@testable import TransactionDetailUI

struct JSONLineTextTests {
  private func lines(_ json: String) throws -> JSONLines {
    try JSONLines(prettyJSON: #require(JSONPrettyPrinter.prettyPrint(Data(json.utf8))))
  }

  private func value(ofLineWith text: String, in lines: JSONLines) throws -> String? {
    try lines.value(ofLine: #require(lines.rawLines.firstIndex { $0.contains(text) }))
  }

  @Test
  func `a string comes without its quotes and escapes`() throws {
    let lines = try lines(#"{"id":"7f9c-1","say":"a \"b\"\n\\ c, ","url":"https://a.example/b?c=1","e":"","ko":"값 👩‍💻"}"#)
    #expect(try value(ofLineWith: "\"id\"", in: lines) == "7f9c-1")
    #expect(try value(ofLineWith: "\"say\"", in: lines) == "a \"b\"\n\\ c, ")
    #expect(try value(ofLineWith: "\"url\"", in: lines) == "https://a.example/b?c=1")
    #expect(try value(ofLineWith: "\"e\"", in: lines) == "")
    #expect(try value(ofLineWith: "\"ko\"", in: lines) == "값 👩‍💻")
  }

  @Test
  func `anything else comes as it stands there`() throws {
    let lines = try lines(#"{"big":12345678901234567890,"no":null,"yes":true,"list":[-1,"a, b"]}"#)
    #expect(try value(ofLineWith: "\"big\"", in: lines) == "12345678901234567890")
    #expect(try value(ofLineWith: "\"no\"", in: lines) == "null")
    #expect(try value(ofLineWith: "\"yes\"", in: lines) == "true")
    #expect(try value(ofLineWith: "-1", in: lines) == "-1")
    #expect(try value(ofLineWith: "a, b", in: lines) == "a, b")
  }

  @Test
  func `an object or array comes whole, moved to the left edge`() throws {
    let lines = try lines(#"{"data":{"items":[{"id":1,"tags":[]},{"id":2}],"n":1},"none":{},"z":[]}"#)
    try expectNoDifference(
      value(ofLineWith: "\"items\"", in: lines),
      """
      [
        {
          "id" : 1,
          "tags" : [

          ]
        },
        {
          "id" : 2
        }
      ]
      """,
    )
    #expect(try value(ofLineWith: "\"none\"", in: lines) == "{}")
    #expect(try value(ofLineWith: "\"z\"", in: lines) == "[]")
    #expect(lines.value(ofLine: 0) == lines.source)
  }

  @Test
  func `a closing bracket and a blank line have no value`() throws {
    let lines = try lines(#"{"a":[]}"#)
    expectNoDifference(lines.rawLines, ["{", #"  "a" : ["#, "", "  ]", "}"])
    expectNoDifference((2 ... 5).map(lines.value(ofLine:)), [nil, nil, nil, nil])
    #expect(JSONLines(prettyJSON: #""abc""#).value(ofLine: 0) == "abc")
  }

  @Test
  func `the siblings of a branch are those in the same parent`() throws {
    let lines = try lines(#"{"a":[{"x":[1]},2,{"y":{}},[]],"b":{"c":1},"d":1}"#)
    func line(_ text: String) throws -> Int {
      try #require(lines.rawLines.firstIndex { $0.contains(text) })
    }
    let first = try line("\"x\"") - 1
    let second = try line("\"y\"") - 1
    let last = try line("\"b\"") - 4
    expectNoDifference(lines.siblings(ofFold: second), [first, second, last])
    try expectNoDifference(lines.siblings(ofFold: line("\"b\"")), [line("\"a\""), line("\"b\"")])
    try expectNoDifference(lines.siblings(ofFold: line("\"x\"")), [line("\"x\"")])
    expectNoDifference(lines.siblings(ofFold: 0), [0])
    try expectNoDifference(lines.siblings(ofFold: line("\"d\"")), [])
  }

  private func strings(in line: String) -> [String] {
    let text = "[\n\(line)\n\"next\"" as NSString
    let range = NSRange(location: 2, length: (line as NSString).length)
    return (range.location ..< NSMaxRange(range)).map { index in
      JSONString.range(around: index, inLine: range, of: text).map(text.substring(with:)) ?? "-"
    }
  }

  @Test
  func `a string is taken from between its quotes, a key as well`() {
    expectNoDifference(
      strings(in: #""id" : "a-b""#),
      Array(repeating: "id", count: 4) + ["-", "-", "-"] + Array(repeating: "a-b", count: 5),
    )
  }

  @Test
  func `an escaped quote is part of its string, and one after an escaped backslash ends it`() {
    expectNoDifference(strings(in: #""a\"b""#), Array(repeating: #"a\"b"#, count: 6))
    expectNoDifference(
      strings(in: #""a\\","b""#),
      Array(repeating: #"a\\"#, count: 5) + ["-"] + Array(repeating: "b", count: 3),
    )
  }

  @Test
  func `an empty string, a number and a string without an end give nothing`() {
    expectNoDifference(strings(in: #""":12"#), ["-", "-", "-", "-", "-"])
    expectNoDifference(strings(in: #""ab"#), ["-", "-", "-"])
    let text = "\"a\"\n\"b\"" as NSString
    #expect(JSONString.range(around: 5, inLine: NSRange(location: 0, length: 3), of: text) == nil)
  }

  @Test
  func `places are counted in UTF-16`() {
    expectNoDifference(strings(in: #""👩‍💻":"값""#), Array(repeating: "👩‍💻", count: 7) + ["-"] + Array(repeating: "값", count: 3))
  }
}
