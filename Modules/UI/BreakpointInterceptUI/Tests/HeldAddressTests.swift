import LensFoundation
import Testing
@testable import BreakpointInterceptUI

struct HeldAddressTests {
  @Test(arguments: [
    "/search?q=1%2B1&flag",
    "/search?tag=1&tag=2&tag=1",
    "/search?empty=&=nameless&&flag&",
    "/search?q=a+b&r=a%20b&s=a%2bb",
    "/search?q=%ED%95%9C%EA%B8%80",
    "/search?q=한글",
    "/search?q=e\u{301}&r=\u{E9}",
    "/search?q=100%&r=%zz",
    "/a%2Fb/c;v=1?",
    "/items?q=1#part?x=1",
    "/items#part",
    "/",
    "*",
    "",
    "https://example.com",
    "https://example.com?q=1%2B1",
    "http://example.com:8080/a?u=http://b.com/c?d=e",
  ])
  func `an address nobody edited goes out as it was held`(_ held: String) {
    var address = HeldAddress(held)

    expectSent(address, held)
    #expect(!address.isEdited)

    address.text = address.text
    address.appendRow()
    expectSent(address, held)
    #expect(!address.isEdited)
  }

  struct ValueEdit {
    let held: String
    let row: Int
    let value: String
    let sent: String
  }

  @Test(arguments: [
    ValueEdit(held: "/s?q=1%2B1&flag", row: 0, value: "1+2", sent: "/s?q=1%2B2&flag"),
    ValueEdit(held: "/s?q=1%2B1&flag", row: 1, value: "on", sent: "/s?q=1%2B1&flag=on"),
    ValueEdit(held: "/s?tag=1&tag=2&tag=1", row: 1, value: "3", sent: "/s?tag=1&tag=3&tag=1"),
    ValueEdit(held: "/s?a=&b=%2f&c=", row: 0, value: "x y", sent: "/s?a=x%20y&b=%2f&c="),
    ValueEdit(held: "/s?a=1&b=%2f", row: 0, value: "", sent: "/s?a=&b=%2f"),
    ValueEdit(held: "/s?q=a+b&r=a+b", row: 0, value: "a+b+c", sent: "/s?q=a+b+c&r=a+b"),
    ValueEdit(held: "/s?q=a%20b", row: 0, value: "a b c", sent: "/s?q=a%20b%20c"),
    ValueEdit(held: "/s?q=%ed%95%9c", row: 0, value: "한글", sent: "/s?q=%ed%95%9c%EA%B8%80"),
    ValueEdit(held: "/s?q=한&r=글", row: 0, value: "한&", sent: "/s?q=한%26&r=글"),
    ValueEdit(held: "/s?u=http://b.com/c", row: 0, value: "http://b.com/d", sent: "/s?u=http://b.com/d"),
    ValueEdit(held: "/s?q=100%", row: 0, value: "10%", sent: "/s?q=10%"),
    ValueEdit(held: "/s?q=1#part", row: 0, value: "2", sent: "/s?q=2#part"),
    ValueEdit(held: "https://e.com?q=1%2B1&n=1", row: 1, value: "2", sent: "https://e.com?q=1%2B1&n=2"),
  ])
  func `an edited value leaves every other byte as it was`(_ edit: ValueEdit) {
    var address = HeldAddress(edit.held)
    let before = address.rows[edit.row].value

    address.rows[edit.row].value = edit.value
    expectSent(address, edit.sent)
    #expect(address.isEdited)
    #expect(address.text == edit.sent)

    address.rows[edit.row].value = before
    expectSent(address, edit.held)
    #expect(!address.isEdited)
  }

  @Test
  func `an edited name leaves its value as it was`() {
    var address = HeldAddress("/s?q=1%2B1&flag")
    address.rows[0].key = "query"
    address.rows[1].key = "a b"
    expectSent(address, "/s?query=1%2B1&a%20b")
  }

  @Test
  func `a pair left out, removed or added leaves the others as they were`() {
    var address = HeldAddress("/s?q=1%2B1&flag&x=%2f#part")
    address.rows[1].enabled = false
    expectSent(address, "/s?q=1%2B1&x=%2f#part")

    address.rows[1].enabled = true
    #expect(!address.isEdited)

    address.rows.remove(at: 0)
    expectSent(address, "/s?flag&x=%2f#part")

    address.appendRow()
    address.rows[2].key = "name"
    address.rows[2].value = "a b"
    expectSent(address, "/s?flag&x=%2f&name=a%20b#part")
  }

  @Test
  func `an address whose pairs are all left out has no question mark`() {
    var address = HeldAddress("/s?q=1")
    address.rows[0].enabled = false
    expectSent(address, "/s")
  }

  struct TypedAddress {
    let held: String
    let typed: String
    let sent: String
  }

  @Test(arguments: [
    TypedAddress(held: "/items", typed: "/items?page=2", sent: "/items?page=2"),
    TypedAddress(held: "/items?page=1", typed: "/items?page=2", sent: "/items?page=2"),
    TypedAddress(held: "/items?page=1", typed: "/items?page=1&page=2", sent: "/items?page=1&page=2"),
    TypedAddress(held: "/s?q=1%2B1&flag", typed: "/t?q=1%2B1&flag", sent: "/t?q=1%2B1&flag"),
    TypedAddress(held: "/s?q=1%2B1#part", typed: "/s?q=1%2B1&x=a b#part", sent: "/s?q=1%2B1&x=a%20b#part"),
    TypedAddress(held: "/s", typed: "/한글/a b", sent: "/%ED%95%9C%EA%B8%80/a%20b"),
    TypedAddress(held: "/s?q=한글", typed: "/s?q=한글&r=\u{E9}", sent: "/s?q=한글&r=%C3%A9"),
    TypedAddress(held: "/s?q=1", typed: "?q=2", sent: "/?q=2"),
    TypedAddress(held: "/s", typed: "t?u=a:b", sent: "/t?u=a:b"),
    TypedAddress(held: "/s", typed: "  /t\n", sent: "/t"),
    TypedAddress(held: "/s", typed: "*", sent: "*"),
    TypedAddress(held: "/s", typed: "https://other.example/s", sent: "https://other.example/s"),
    TypedAddress(held: "https://e.com/a", typed: "https://e.com/b?x=1", sent: "https://e.com/b?x=1"),
  ])
  func `an address typed over changes only what was typed`(_ edit: TypedAddress) {
    var address = HeldAddress(edit.held)

    address.text = edit.typed
    #expect(address.text == edit.typed)
    expectSent(address, edit.sent)
    #expect(address.isEdited)

    address.text = edit.held
    expectSent(address, edit.held)
    #expect(!address.isEdited)
  }

  @Test
  func `a cleared address is the held one`() {
    var address = HeldAddress("/s?q=1%2B1")
    address.text = " "
    expectSent(address, "/s?q=1%2B1")
    #expect(!address.isEdited)
  }

  @Test
  func `the table shows what the address field holds`() {
    var address = HeldAddress("/items")
    address.text = "/items?name=a%20b&flag"
    #expect(address.rows.map(\.key) == ["name", "flag"])
    #expect(address.rows.map(\.value) == ["a b", ""])

    address.rows[0].value = "c"
    #expect(address.text == "/items?name=c&flag")
  }
}

private func expectSent(
  _ address: HeldAddress,
  _ expected: String,
  sourceLocation: SourceLocation = #_sourceLocation,
) {
  #expect(Array(address.sent.utf8) == Array(expected.utf8), "sent \(address.sent)", sourceLocation: sourceLocation)
}
