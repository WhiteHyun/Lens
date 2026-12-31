import Foundation
import Testing
@testable import ProxyEngine

struct HTTPCharsetTests {
  @Test
  func `maps declared charsets to encodings`() {
    #expect(HTTPCharset.encoding(forContentTypeHeader: "text/html; charset=iso-8859-1") == .isoLatin1)
    #expect(HTTPCharset.encoding(forContentTypeHeader: "text/plain; charset=windows-1252") == .windowsCP1252)
    #expect(HTTPCharset.encoding(forContentTypeHeader: "text/plain; charset=shift_jis") == .shiftJIS)
    #expect(HTTPCharset.encoding(forContentTypeHeader: "application/json; charset=utf-8") == .utf8)
  }

  @Test
  func `charset parsing is case- and quote-insensitive`() {
    #expect(HTTPCharset.encoding(forContentTypeHeader: "text/html; CHARSET=ISO-8859-1") == .isoLatin1)
    #expect(HTTPCharset.encoding(forContentTypeHeader: "text/html; charset=\"windows-1252\"") == .windowsCP1252)
  }

  @Test
  func `defaults to UTF-8 when charset is absent or unknown`() {
    #expect(HTTPCharset.encoding(forContentTypeHeader: "application/json") == .utf8)
    #expect(HTTPCharset.encoding(forContentTypeHeader: "text/plain; charset=made-up") == .utf8)
    #expect(HTTPCharset.encoding(forContentTypeHeader: nil) == .utf8)
  }

  @Test
  func `decodes non-UTF8 bytes via the declared charset`() {
    let bytes = Data([0x63, 0x61, 0x66, 0xE9])
    let asLatin1 = HTTPCharset.decodedString(bytes, contentTypeHeader: "text/plain; charset=iso-8859-1")
    #expect(asLatin1 == "café")
  }

  @Test
  func `falls back to latin1 so undecodable bytes still yield text`() {
    let bytes = Data([0x63, 0x61, 0x66, 0xE9])
    let decoded = HTTPCharset.decodedString(bytes, contentTypeHeader: "text/plain; charset=utf-8")
    #expect(decoded != nil)
  }
}
