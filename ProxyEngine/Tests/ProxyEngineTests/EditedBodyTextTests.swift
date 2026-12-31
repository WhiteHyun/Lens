import Foundation
import Testing
@testable import ProxyEngine

struct EditedBodyTextTests {
  @Test
  func `the headers that tell of the replaced bytes stay behind`() {
    let sent = EditedBodyText.message(#"{"a":2}"#, headers: [
      ("Content-Type", "application/json"),
      ("content-encoding", "gzip"),
      ("Content-MD5", "abc"),
      ("Digest", "sha-256=abc"),
      ("Content-Digest", "sha-256=:abc=:"),
      ("Repr-Digest", "sha-256=:abc=:"),
      ("ETag", "\"a\""),
    ])
    #expect(sent.headers.elementsEqual([("Content-Type", "application/json"), ("ETag", "\"a\"")], by: ==))
    #expect(sent.body == Data(#"{"a":2}"#.utf8))
  }

  @Test
  func `a header set by hand stays, and so does one that names no compression`() {
    let headers = [("Content-Encoding", "identity"), ("Content-Encoding", "br"), ("Digest", "typed"), ("Digest", "held")]
    let sent = EditedBodyText.message("a", headers: headers) { [1, 2].contains($0) }
    #expect(sent.headers.elementsEqual(headers.dropLast(), by: ==))
  }

  struct Case: CustomTestStringConvertible {
    let text: String
    var type: String?
    var held: String.Encoding?
    let bytes: [UInt8]
    var sentType: String?

    var testDescription: String {
      "\(text) under \(type ?? "no type")"
    }
  }

  @Test(arguments: [
    Case(text: "취소", type: "text/html; charset=euc-kr", held: .utf8, bytes: [0xC3, 0xEB, 0xBC, 0xD2]),
    Case(text: "é", type: "text/html; charset=iso-8859-1", bytes: [0xE9]),
    Case(text: "é", type: "application/json", bytes: [0xC3, 0xA9]),
    Case(text: "é", bytes: [0xC3, 0xA9]),
    Case(
      text: "똠",
      type: "text/html; charset=euc-kr",
      bytes: [0xEB, 0x98, 0xA0],
      sentType: "text/html; charset=utf-8",
    ),
    Case(
      text: "€",
      type: "text/html;Charset=\"ISO-8859-1\"; level=1",
      bytes: [0xE2, 0x82, 0xAC],
      sentType: "text/html;Charset=utf-8; level=1",
    ),
    Case(text: "é", type: "text/html", held: .isoLatin1, bytes: [0xE9]),
    Case(
      text: "é€",
      type: "text/html",
      held: .isoLatin1,
      bytes: [0xC3, 0xA9, 0xE2, 0x82, 0xAC],
      sentType: "text/html; charset=utf-8",
    ),
    Case(
      text: "\u{ED}\u{95}\u{9C}, \u{ED}",
      type: "application/json; charset=utf-8",
      held: .isoLatin1,
      bytes: [0xED, 0x95, 0x9C, 0x2C, 0x20, 0xED],
    ),
    Case(
      text: "é€",
      type: "text/html; charset=euc-kr",
      held: .isoLatin1,
      bytes: [0xC3, 0xA9, 0xE2, 0x82, 0xAC],
      sentType: "text/html; charset=utf-8",
    ),
    Case(text: "a", type: "text/plain; charset=us-ascii", held: .utf8, bytes: [0x61]),
    Case(
      text: "é",
      type: "text/plain; charset=us-ascii",
      held: .utf8,
      bytes: [0xC3, 0xA9],
      sentType: "text/plain; charset=utf-8",
    ),
    Case(text: "aÐ", type: "text/plain; charset=koi8-r", held: .isoLatin1, bytes: [0x61, 0xD0]),
    Case(
      text: "a",
      type: "text/plain; charset=utf-16",
      bytes: [0x61],
      sentType: "text/plain; charset=utf-8",
    ),
  ])
  func `the text is written in the charset its type declares, or the type says UTF-8`(_ item: Case) {
    let headers = item.type.map { [("Content-Type", $0)] } ?? []
    let sent = EditedBodyText.message(item.text, headers: headers, heldEncoding: item.held)
    #expect(Array(sent.body) == item.bytes)
    #expect(sent.headers.first?.1 == item.sentType ?? item.type)
  }

  @Test
  func `a type set by hand is left as it is`() {
    let sent = EditedBodyText.message("똠", headers: [("Content-Type", "text/html; charset=euc-kr")]) { _ in true }
    #expect(sent.headers.first?.1 == "text/html; charset=euc-kr")
    #expect(sent.body == Data("똠".utf8))
  }

  @Test
  func `a charset set by hand is the one the text is written in`() {
    let headers = [("Content-Type", "text/plain; charset=utf-8")]
    let sent = EditedBodyText.message("é", headers: headers, heldEncoding: .isoLatin1) { _ in true }
    #expect(sent.headers.elementsEqual(headers, by: ==))
    #expect(sent.body == Data("é".utf8))
  }

  @Test(arguments: [
    ("a", "text/html; charset=euc-kr", "text/html; charset=euc-kr"),
    ("취소", "text/html; charset=euc-kr", "text/html; charset=utf-8"),
    ("취소", "application/json", "application/json"),
  ])
  func `a saved body is written in UTF-8`(text: String, type: String, sentType: String) {
    let sent = EditedBodyText.message(text, headers: [("Content-Type", type)], keepsCharset: false)
    #expect(sent.headers.first?.1 == sentType)
    #expect(sent.body == Data(text.utf8))
  }

  @Test
  func `a body is read with the encoding it turned out to be in`() {
    let latin = Data([0x63, 0xE9])
    #expect(HTTPCharset.decoded(latin, contentTypeHeader: "text/html")?.encoding == .isoLatin1)
    #expect(HTTPCharset.decoded(latin, contentTypeHeader: "text/html; charset=windows-1252")?.encoding == .windowsCP1252)
    #expect(HTTPCharset.decoded(Data("é".utf8), contentTypeHeader: "text/html; charset=utf8")?.encoding == .utf8)
  }
}
