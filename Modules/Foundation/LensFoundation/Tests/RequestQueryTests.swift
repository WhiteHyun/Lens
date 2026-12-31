import Testing
@testable import LensFoundation

struct RequestQueryTests {
  struct Edit {
    let spelling: RequestQuery.Spelling
    let address: String
    let value: String
    let written: String
  }

  @Test(arguments: [
    Edit(spelling: .template, address: "/s?q=a+b", value: "a+c", written: "/s?q=a%2Bc"),
    Edit(spelling: .held, address: "/s?q=a+b", value: "a+c", written: "/s?q=a+c"),
    Edit(spelling: .template, address: "/s?q=1", value: "{{token}}", written: "/s?q={{token}}"),
    Edit(spelling: .held, address: "/s?q=1", value: "{{token}}", written: "/s?q=%7B%7Btoken%7D%7D"),
    Edit(spelling: .template, address: "/s?q=%2f1", value: "/2", written: "/s?q=%2F2"),
    Edit(spelling: .held, address: "/s?q=%2f1", value: "/2", written: "/s?q=%2f2"),
  ])
  func `an edited value is written as its request's kind writes it`(_ edit: Edit) {
    var query = RequestQuery(edit.address, spelling: edit.spelling)
    query.rows[0].value = edit.value
    #expect(query.address == edit.written)
  }

  @Test
  func `rows stay the same rows when the address is typed over`() {
    var query = RequestQuery("/s?a=1&b=2", spelling: .held)
    let ids = query.rows.map(\.id)

    query.replace(with: "/s?a=1&b=3&c=4")
    #expect(query.rows.map(\.id).starts(with: ids))
    #expect(query.rows.map(\.value) == ["1", "3", "4"])
    #expect(Set(query.rows.map(\.id)).count == 3)

    query.replace(with: "/s?a=1")
    #expect(query.rows.map(\.id) == [ids[0]])
  }

  @Test
  func `a row switched off stays where it was while the address is typed over`() {
    var query = RequestQuery("/s?a=1&b=2&c=3", spelling: .held)
    query.rows[1].enabled = false

    query.replace(with: "/s?a=1&c=4")
    #expect(query.rows.map(\.value) == ["1", "2", "4"])

    query.rows[1].enabled = true
    #expect(query.address == "/s?a=1&b=2&c=4")
  }

  @Test(arguments: [RequestQuery.Spelling.template, .held])
  func `a row without a name yet stays while the address is typed over`(spelling: RequestQuery.Spelling) {
    var query = RequestQuery("/s?a=1", spelling: spelling)
    query.append()
    let ids = query.rows.map(\.id)

    query.replace(with: "/s?a=1")
    #expect(query.rows.map(\.id) == ids)

    query.replace(with: "/t?a=1&b=2")
    #expect(query.rows.map(\.id).starts(with: ids))
    #expect(query.rows.map(\.key) == ["a", "", "b"])

    query.rows[1].key = "name"
    #expect(query.address == "/t?a=1&name=&b=2")
  }

  @Test
  func `typed over with what it says already, an address stays as it is`() {
    var query = RequestQuery("/s?", spelling: .held)
    query.append()
    query.rows[0].key = "a"
    let typed = query

    query.replace(with: "/s?a=")
    #expect(query == typed)

    query.rows.removeAll()
    #expect(query.address == "/s?")
  }
}
