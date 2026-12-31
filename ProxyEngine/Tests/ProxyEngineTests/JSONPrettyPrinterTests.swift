import Foundation
import Testing
@testable import ProxyEngine

@MainActor
struct JSONPrettyPrinterTests {
  @Test
  func `valid JSON returns pretty printed string`() throws {
    let data = Data(#"{"z":1,"a":2}"#.utf8)
    let result = JSONPrettyPrinter.prettyPrint(data)
    #expect(result != nil)
    #expect(try #require(result?.contains("\"a\" : 2")))
    #expect(try #require(result?.contains("\"z\" : 1")))
  }

  @Test
  func `sorted keys output`() throws {
    let data = Data(#"{"c":3,"a":1,"b":2}"#.utf8)
    let result = try #require(JSONPrettyPrinter.prettyPrint(data))
    let aIndex = try #require(result.range(of: "\"a\"")?.lowerBound)
    let bIndex = try #require(result.range(of: "\"b\"")?.lowerBound)
    let cIndex = try #require(result.range(of: "\"c\"")?.lowerBound)
    #expect(aIndex < bIndex)
    #expect(bIndex < cIndex)
  }

  @Test
  func `a slash is written as it is, so a URL can be copied from the text`() throws {
    let data = Data(#"{"url":"https://a.example/b","escaped":"c\/d"}"#.utf8)
    let result = try #require(JSONPrettyPrinter.prettyPrint(data))
    #expect(result.contains(#""url" : "https://a.example/b""#))
    #expect(result.contains(#""escaped" : "c/d""#))
  }

  @Test(arguments: [
    "0.1",
    "19.99",
    "10.50",
    "1.0",
    "-0.0",
    "-0",
    "1E5",
    "1e-7",
    "3.14e+10",
    "0",
    "-7",
    "1700000000000",
    "18446744073709551616",
    "0.12345678901234567890",
    "1234567890123456789012345678901234567890123",
  ])
  func `a number is written as it came`(number: String) {
    let data = Data(#"{"value": \#(number) ,"list":[\#(number),\#(number)],"last":\#(number)}"#.utf8)
    let expected = """
      {
        "last" : \(number),
        "list" : [
          \(number),
          \(number)
        ],
        "value" : \(number)
      }
      """
    #expect(JSONPrettyPrinter.prettyPrint(data) == expected)
  }

  @Test
  func `digits in a string and in a name are text`() {
    let data = Data(#"{"1.50":"19.990","quote":"\"0.10","slash":"\\","last":0.10}"#.utf8)
    let expected = #"""
      {
        "1.50" : "19.990",
        "last" : 0.10,
        "quote" : "\"0.10",
        "slash" : "\\"
      }
      """#
    #expect(JSONPrettyPrinter.prettyPrint(data) == expected)
  }

  @Test(arguments: [
    "0.1",
    "{0.1:1}",
    "{0.1 : 1}",
    #"{"a":1.5, 0.1 :1}"#,
    "[01.5]",
    "[1.]",
    "[.5]",
    "[+1.5]",
    "[-]",
    "[1.5e]",
    "[1.5.2]",
    "[0.1 0.2]",
    "[0.1",
    "[0.1]x",
    "[0.1abc]",
    #"["a"0.1]"#,
  ])
  func `a number where JSON has none, or spelled another way, isn't JSON`(text: String) {
    #expect(JSONPrettyPrinter.prettyPrint(Data(text.utf8)) == nil)
  }

  @Test
  func `a text in UTF-16 is read as before`() throws {
    let data = try #require(#"{"half":0.5}"#.data(using: .utf16))
    #expect(JSONPrettyPrinter.prettyPrint(data) == "{\n  \"half\" : 0.5\n}")
  }

  @Test
  func `invalid JSON returns nil`() {
    let data = Data("not json".utf8)
    #expect(JSONPrettyPrinter.prettyPrint(data) == nil)
  }

  @Test
  func `empty object`() {
    let data = Data("{}".utf8)
    let result = JSONPrettyPrinter.prettyPrint(data)
    #expect(result != nil)
  }

  @Test
  func `array input`() throws {
    let data = Data("[1,2,3]".utf8)
    let result = JSONPrettyPrinter.prettyPrint(data)
    #expect(result != nil)
    #expect(try #require(result?.contains("1")))
  }

  @Test
  func `nested structure`() throws {
    let data = Data(#"{"obj":{"inner":"val"},"arr":[1]}"#.utf8)
    let result = JSONPrettyPrinter.prettyPrint(data)
    #expect(result != nil)
    #expect(try #require(result?.contains("inner")))
  }

  @Test
  func `empty data returns nil`() {
    let data = Data()
    #expect(JSONPrettyPrinter.prettyPrint(data) == nil)
  }
}
