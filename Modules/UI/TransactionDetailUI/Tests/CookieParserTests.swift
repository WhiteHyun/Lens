import Foundation
import Testing
@testable import TransactionDetailUI

struct CookieParserTests {
  @Test
  func `request cookie header splits multiple pairs`() {
    let pairs = CookieParser.requestCookies(from: [
      ("Cookie", "session=abc; theme=dark; lang=en")
    ])
    #expect(pairs == [
      CookiePair(name: "session", value: "abc"),
      CookiePair(name: "theme", value: "dark"),
      CookiePair(name: "lang", value: "en"),
    ])
  }

  @Test
  func `request cookies span multiple cookie headers`() {
    let pairs = CookieParser.requestCookies(from: [
      ("Cookie", "a=1"),
      ("Accept", "text/html"),
      ("cookie", "b=2; c=3"),
    ])
    #expect(pairs.map(\.name) == ["a", "b", "c"])
    #expect(pairs.map(\.value) == ["1", "2", "3"])
  }

  @Test
  func `request cookie ignores non cookie headers`() {
    let pairs = CookieParser.requestCookies(from: [
      ("Authorization", "Bearer x"),
      ("Accept", "*/*"),
    ])
    #expect(pairs.isEmpty)
  }

  @Test
  func `cookie value containing equals is preserved`() {
    let pairs = CookieParser.requestCookies(from: [
      ("Cookie", "token=eyJ0eXA9PT0=")
    ])
    #expect(pairs == [CookiePair(name: "token", value: "eyJ0eXA9PT0=")])
  }

  @Test
  func `empty cookie value yields empty string`() {
    let pairs = CookieParser.requestCookies(from: [("Cookie", "consent=; id=5")])
    #expect(pairs == [
      CookiePair(name: "consent", value: ""),
      CookiePair(name: "id", value: "5"),
    ])
  }

  @Test
  func `flag style cookie without equals becomes empty value`() {
    let pair = CookieParser.pair(from: "secureflag")
    #expect(pair == CookiePair(name: "secureflag", value: ""))
  }

  @Test
  func `whitespace only segment is dropped`() {
    #expect(CookieParser.pair(from: "   ") == nil)
    let pairs = CookieParser.requestCookies(from: [("Cookie", "a=1; ")])
    #expect(pairs == [CookiePair(name: "a", value: "1")])
  }

  @Test
  func `cookie names and values are trimmed`() {
    let pairs = CookieParser.requestCookies(from: [("Cookie", " a = 1 ; b = 2 ")])
    #expect(pairs == [
      CookiePair(name: "a", value: "1"),
      CookiePair(name: "b", value: "2"),
    ])
  }

  @Test
  func `set cookie strips attributes from value`() {
    let pairs = CookieParser.responseCookies(from: [
      ("Set-Cookie", "session=abc123; Path=/; HttpOnly; Secure")
    ])
    #expect(pairs == [CookiePair(name: "session", value: "abc123")])
  }

  @Test
  func `multiple set cookie headers each yield one pair`() {
    let pairs = CookieParser.responseCookies(from: [
      ("Set-Cookie", "id=1; Path=/"),
      ("Content-Type", "text/html"),
      ("set-cookie", "flash=hi; Max-Age=60"),
    ])
    #expect(pairs == [
      CookiePair(name: "id", value: "1"),
      CookiePair(name: "flash", value: "hi"),
    ])
  }

  @Test
  func `set cookie with equals in value keeps full value`() {
    let pairs = CookieParser.responseCookies(from: [
      ("Set-Cookie", "data=a=b=c; Path=/")
    ])
    #expect(pairs == [CookiePair(name: "data", value: "a=b=c")])
  }

  @Test
  func `no cookie headers returns empty`() {
    #expect(CookieParser.requestCookies(from: []).isEmpty)
    #expect(CookieParser.responseCookies(from: []).isEmpty)
  }
}
