import Foundation
import Testing
@testable import LensFoundation

struct SameBytesTests {
  @Test(arguments: ["", "a", "주문", "a line of more than fifteen bytes", "주문이 완료되었습니다 🙂"])
  func `a text has the bytes of its copy, wherever that lies`(text: String) {
    let copy = String(decoding: Array(text.utf8), as: UTF8.self)
    #expect(text.hasSameBytes(as: copy))
    #expect(!text.hasSameBytes(as: copy + " "))

    let units = Array(text.utf16)
    let bridged = NSString(characters: units, length: units.count) as String
    #expect(text.hasSameBytes(as: bridged))
    #expect(!(bridged + " ").hasSameBytes(as: text))
  }

  @Test
  func `two spellings of one character aren't the same bytes`() {
    #expect("caf\u{E9}" == "cafe\u{301}")
    #expect(!"caf\u{E9}".hasSameBytes(as: "cafe\u{301}"))
  }
}
