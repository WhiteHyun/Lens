import Foundation
import Testing
@testable import ProxyEngine

struct EscapedBodySearchTests {
  private static let json = [("Content-Type", "application/json")]

  private static func matches(
    _ rule: (FilterOperator, String),
    in body: String,
    headers: [(String, String)] = json,
  ) -> Bool {
    let condition = TrafficSearchCondition(property: .responseBody, operator: rule.0, value: rule.1)
    let subject = TrafficSearchSubject(responseHeaders: headers, responseBody: Data(body.utf8))
    return condition.answer(for: subject) == .met
  }

  @Test
  func `escaped Korean is found by its letters and by its escapes`() {
    let body = #"{"name":"\ud638\ub5a1"}"#

    #expect(Self.matches((.contains, "호떡"), in: body))
    #expect(Self.matches((.contains, #"\ud638\ub5a1"#), in: body))
    #expect(Self.matches((.contains, #"\UD638\UB5A1"#), in: body))
    #expect(Self.matches((.contains, #""name":"호떡""#), in: body))
    #expect(Self.matches((.is, #"{"name":"호떡"}"#), in: body))
    #expect(Self.matches((.endsWith, #"호떡"}"#), in: body))
    #expect(Self.matches((.matchesRegex, #""name":\s*"호.""#), in: body))
    #expect(Self.matches((.matchesRegex, #"\\ud638"#), in: body))
    #expect(!Self.matches((.contains, "호빵"), in: body))
  }

  @Test
  func `a negative condition holds only when neither spelling matches`() {
    let body = #"{"name":"\ud638\ub5a1"}"#

    #expect(!Self.matches((.doesNotContain, "호떡"), in: body))
    #expect(!Self.matches((.doesNotContain, #"\ud638"#), in: body))
    #expect(!Self.matches((.doesNotMatchRegex, "호떡"), in: body))
    #expect(Self.matches((.doesNotContain, "호빵"), in: body))
  }

  @Test
  func `Korean that is not escaped is still found`() {
    #expect(Self.matches((.contains, "호떡"), in: #"{"name":"호떡"}"#))
    #expect(Self.matches((.contains, "씨앗호떡"), in: #"{"name":"씨앗\ud638\ub5a1"}"#))
  }

  @Test
  func `letters with a case outside ASCII ignore case when escaped`() {
    #expect(Self.matches((.contains, "ÉCOLE"), in: #"{"name":"\u00e9cole"}"#))
    #expect(Self.matches((.contains, "<b>"), in: #"{"html":"\u003cB\u003E"}"#))
  }

  @Test
  func `an emoji written as two escapes is found`() {
    #expect(Self.matches((.contains, "🥞"), in: #"{"icon":"\ud83e\udd5e"}"#))
    #expect(Self.matches((.contains, "호떡🥞"), in: #"{"icon":"\ud638\ub5a1\uD83E\uDD5E!"}"#))
  }

  @Test(arguments: [
    #"{"a":"\ud83e","b":"\ub5a1"}"#,
    #"{"a":"\udd5e\ud83e","b":"\ub5a1"}"#,
    #"{"a":"\ud83e\u0041","b":"\ub5a1"}"#,
    #"{"a":"\u12","b":"\ub5a1"}"#,
    #"{"a":"\uZZZZ","b":"\ub5a1"}"#,
    #"{"a":"\q\","b":"\ub5a1"}"#,
    #"{"b":"\ub5a1","a":"\u"#,
    #"{"b":"\ub5a1","a":"\ud83e\ud"#,
    #"{"b":"\ub5a1","a":"\"#,
  ])
  func `a broken escape stays as written and the rest is read`(_ body: String) {
    #expect(Self.matches((.contains, "떡"), in: body))
    #expect(Self.matches((.contains, #"\ub5a1"#), in: body))
    #expect(!Self.matches((.contains, "\u{FFFD}"), in: body))
  }

  @Test
  func `a backslash that is itself escaped starts no escape`() {
    let body = #"{"pattern":"\\ud638"}"#

    #expect(!Self.matches((.contains, "호"), in: body))
    #expect(Self.matches((.contains, #"\\ud638"#), in: body))
    #expect(Self.matches((.contains, "호"), in: #"{"pattern":"\\\ud638"}"#))
  }

  @Test
  func `a body that is not JSON is searched only as written`() {
    let script = #"const name = "\ud638\ub5a1""#
    for type in ["text/html", "application/javascript", "text/plain"] {
      let headers = [("Content-Type", type)]
      #expect(!Self.matches((.contains, "호떡"), in: script, headers: headers), "\(type)")
      #expect(Self.matches((.contains, #"\ud638"#), in: script, headers: headers), "\(type)")
    }
  }

  @Test
  func `JSON without a JSON content type is read as JSON`() {
    let body = "\n " + #"[{"name":"\ud638\ub5a1"}]"#

    #expect(Self.matches((.contains, "호떡"), in: body, headers: []))
    #expect(Self.matches((.contains, "호떡"), in: body, headers: [("Content-Type", "text/plain")]))
    #expect(Self.matches((.contains, "호떡"), in: body, headers: [("Content-Type", "application/problem+json")]))
    #expect(Self.matches((.contains, "호떡"), in: body, headers: [("Content-Type", "text/html; charset=UTF-8")]))
  }

  @Test
  func `a page with JSON in it is searched only as written`() {
    let page = #"<html><script>{"name":"\ud638\ub5a1"}</script></html>"#

    #expect(!Self.matches((.contains, "호떡"), in: page, headers: [("Content-Type", "text/html")]))
  }

  @Test
  func `compressed bodies and other charsets are unescaped too`() throws {
    let body = Data(#"{"name":"\ud638\ub5a1"}"#.utf8)
    let condition = TrafficSearchCondition(property: .body, operator: .contains, value: "호떡")
    let deflated = try TrafficSearchSubject(
      responseHeaders: Self.json + [("Content-Encoding", "deflate")],
      responseBody: (body as NSData).compressed(using: .zlib) as Data,
    )
    let japanese = try TrafficSearchSubject(
      requestHeaders: [("Content-Type", "application/json; charset=shift_jis")],
      requestBody: #require(#"{"a":"表ud638","name":"\ud638\ub5a1"}"#.data(using: .shiftJIS)),
    )

    #expect(condition.answer(for: deflated) == .met)
    #expect(condition.answer(for: japanese) == .met)
  }

  @Test
  func `decomposed Hangul is the same text`() {
    let body = #"{"file":"\#("호떡".decomposedStringWithCanonicalMapping).png"}"#

    #expect(Self.matches((.contains, "호떡"), in: body))
  }

  @Test
  func `a body keeps both spellings`() throws {
    let body = Data(#"{"name":"\ud638\ub5a1"}"#.utf8)
    let searchable = try #require(SearchableBody(body, headers: Self.json))

    #expect(searchable.contains("호떡"))
    #expect(searchable.texts == [#"{"name":"호떡"}"#, #"{"name":"\ud638\ub5a1"}"#])
  }
}
