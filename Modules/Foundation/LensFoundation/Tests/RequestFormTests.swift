import Testing
@testable import LensFoundation

struct RequestFormTests {
  @Test(arguments: [
    "",
    "a=1&b=2",
    "a=1&a=2&a=1",
    "flag&empty=&=nameless&=",
    "a&&b&",
    "&",
    "q=x+y%20z&path=%2fa%2Fb&tilde=~&star=*",
    "a=b=c==",
    "100%=1&b=%zz&c=%4",
    "{{field}}={{ value }}&all={{base}}/a+b",
    "이름=값&name=%ED%95%9C",
  ])
  func `a form says what it was read from, byte for byte`(_ text: String) {
    #expect(RequestForm.problem(in: text) == nil)
    #expect(Array(RequestForm(text).text.utf8) == Array(text.utf8))
  }

  @Test
  func `a row shows what the server reads`() {
    let form = RequestForm("q=x+y%20z&sum=1%2B1&half=50%&odd=%zz&name=%ED%95%9C&first+name=a")
    #expect(form.rows.map(\.key) == ["q", "sum", "half", "odd", "name", "first name"])
    #expect(form.rows.map(\.value) == ["x y z", "1+1", "50%", "%zz", "한", "a"])
  }

  @Test
  func `only the row that was edited is written again`() {
    var form = RequestForm("a=x%20y&b=1%2f2&a=x%20y&flag&c=%zz")
    form.rows[1].value = "3/4 & 5+6"
    #expect(form.text == "a=x%20y&b=3%2F4+%26+5%2B6&a=x%20y&flag&c=%zz")
    form.rows[3].key = "big flag"
    #expect(form.text == "a=x%20y&b=3%2F4+%26+5%2B6&a=x%20y&big+flag&c=%zz")
    form.rows[1].value = "1/2"
    form.rows[3].key = "flag"
    #expect(form.text == "a=x%20y&b=1%2f2&a=x%20y&flag&c=%zz")
  }

  @Test
  func `a variable isn't encoded in a name or a value`() {
    var form = RequestForm("a=1")
    form.rows[0].key = "{{field}}"
    form.rows[0].value = "Bearer {{ token }}&"
    #expect(form.text == "{{field}}=Bearer+{{ token }}%26")
  }

  @Test
  func `an unchecked row is left out and stays where it was`() {
    var form = RequestForm("a=1&b=x%20y&c=3")
    form.rows[1].enabled = false
    #expect(form.text == "a=1&c=3")
    form.append()

    form.replace(with: "a=1&c=4&d=5")
    #expect(form.rows.map(\.key) == ["a", "b", "c", "", "d"])
    #expect(Set(form.rows.map(\.id)).count == 5)

    form.rows[1].enabled = true
    #expect(form.text == "a=1&b=x%20y&c=4&d=5")
  }

  @Test
  func `rows stay the same rows when the body is typed over`() {
    var form = RequestForm("a=1&b=2")
    let ids = form.rows.map(\.id)
    form.replace(with: "a=1&b=3&c=4")
    #expect(form.rows.map(\.id).starts(with: ids))
    #expect(form.rows.map(\.value) == ["1", "3", "4"])
    form.replace(with: "")
    #expect(form.rows.isEmpty)
  }

  @Test
  func `a pasted form keeps its spelling, and pasted lines are encoded`() throws {
    var form = RequestForm("a=1")
    form.append()
    let query = try #require(PastedFields.parameters(in: "q=x+y%20z&at=1%2f2"))
    form.paste(query, into: form.rows[1].id)
    #expect(form.text == "a=1&q=x+y%20z&at=1%2f2")
    #expect(form.rows.map(\.value) == ["1", "x y z", "1/2"])

    form.append()
    let lines = try #require(PastedFields.parameters(in: "city: New York\nnote: a&b"))
    form.paste(lines, into: form.rows[3].id)
    #expect(form.text == "a=1&q=x+y%20z&at=1%2f2&city=New+York&note=a%26b")
    #expect(Set(form.rows.map(\.id)).count == 5)
  }

  @Test(arguments: [
    (#"{"a":1}"#, .document),
    ("  [1, 2]", .document),
    ("<a>1</a>", .document),
    ("a=1\nb=2", .lineBreaks),
    ("a=1\r\n", .lineBreaks),
    ("name=caf%E9&b=1", .notUTF8),
  ] as [(String, RequestForm.Problem)])
  func `a body that has no rows says why`(_ text: String, _ problem: RequestForm.Problem) {
    #expect(RequestForm.problem(in: text) == problem)
  }

  @Test
  func `a form can be a variable`() {
    #expect(RequestForm.problem(in: "{{form}}") == nil)
  }

  @Test
  func `a body has as many rows as a pasted list, and no file in one`() {
    let pairs = Array(repeating: "a=1", count: PastedFields.limit)
    #expect(RequestForm.problem(in: pairs.joined(separator: "&")) == nil)
    #expect(RequestForm.problem(in: (pairs + ["b=2"]).joined(separator: "&")) == .tooLong)

    let file = String(repeating: "x", count: RequestForm.longest)
    #expect(RequestForm.problem(in: file) == nil)
    #expect(RequestForm.problem(in: "a=" + file) == .tooLong)
  }
}
