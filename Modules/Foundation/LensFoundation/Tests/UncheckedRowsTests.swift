import CustomDump
import Foundation
import Testing
@testable import LensFoundation

struct UncheckedRowsTests {
  private let address = "/s?a=x%2fy&page=1&flag&q={{term}}#top"

  private func reopened(_ query: RequestQuery) throws -> RequestQuery {
    let data = try JSONEncoder().encode(UncheckedRows(parameters: query.unchecked))
    var reopened = RequestQuery(query.address)
    try reopened.putBack(JSONDecoder().decode(UncheckedRows.self, from: data).parameters)
    return reopened
  }

  @Test
  func `unchecked parameters come back in their places, spelled as they were`() throws {
    var query = RequestQuery(address)
    query.rows[0].enabled = false
    query.rows[2].enabled = false
    #expect(query.address == "/s?page=1&q={{term}}#top")
    expectNoDifference(query.unchecked, [
      UncheckedRows.Pair(position: 0, text: "a=x%2fy"),
      UncheckedRows.Pair(position: 2, text: "flag"),
    ])

    var reopened = try reopened(query)
    expectNoDifference(reopened.rows.map(\.key), ["a", "page", "flag", "q"])
    expectNoDifference(reopened.rows.map(\.value), ["x/y", "1", "", "{{term}}"])
    expectNoDifference(reopened.rows.map(\.enabled), [false, true, false, true])
    #expect(Set(reopened.rows.map(\.id)).count == 4)
    #expect(reopened.address == query.address)
    expectNoDifference(reopened.unchecked, query.unchecked)

    reopened.rows[0].enabled = true
    reopened.rows[2].enabled = true
    #expect(reopened.address == address)
  }

  @Test
  func `an address with every parameter unchecked gets them all back`() throws {
    var query = RequestQuery("/s?a=1&b=2")
    query.rows[0].enabled = false
    query.rows[1].enabled = false
    #expect(query.address == "/s")

    var reopened = try reopened(query)
    expectNoDifference(reopened.rows.map(\.key), ["a", "b"])
    reopened.rows[0].enabled = true
    reopened.rows[1].enabled = true
    #expect(reopened.address == "/s?a=1&b=2")
  }

  @Test
  func `a row with nothing in it isn't kept, and isn't counted`() throws {
    var query = RequestQuery("/s?a=1&b=2")
    query.append()
    query.rows.swapAt(0, 2)
    query.append()
    query.rows[3].enabled = false
    query.rows[2].enabled = false
    expectNoDifference(query.unchecked, [UncheckedRows.Pair(position: 1, text: "a=1")])
    try expectNoDifference(reopened(query).rows.map(\.key), ["b", "a"])
  }

  @Test
  func `an edited unchecked parameter is kept as it would be written`() {
    var query = RequestQuery("/s?a=1&b=2")
    query.rows[1].enabled = false
    query.rows[1].value = "x y&{{term}}"
    expectNoDifference(query.unchecked, [UncheckedRows.Pair(position: 1, text: "b=x%20y%26{{term}}")])
  }

  @Test
  func `a place that is gone is the end`() {
    var query = RequestQuery("/s?a=1")
    query.putBack([
      UncheckedRows.Pair(position: -1, text: "first=1"),
      UncheckedRows.Pair(position: 7, text: "b=2"),
      UncheckedRows.Pair(position: 9, text: "c=3"),
    ])
    expectNoDifference(query.rows.map(\.key), ["first", "a", "b", "c"])
    #expect(query.address == "/s?a=1")
    expectNoDifference(query.unchecked.map(\.position), [0, 2, 3])
  }

  @Test
  func `unchecked form fields keep a form's spelling`() {
    var form = RequestForm("a=1&b=x+y%20z&c=3")
    form.rows[1].enabled = false
    expectNoDifference(form.unchecked, [UncheckedRows.Pair(position: 1, text: "b=x+y%20z")])

    var reopened = RequestForm(form.text)
    reopened.putBack(form.unchecked)
    #expect(reopened.text == "a=1&c=3")
    #expect(reopened.rows[1].value == "x y z")
    reopened.rows[1].enabled = true
    #expect(reopened.text == "a=1&b=x+y%20z&c=3")
  }

  @Test
  func `unchecked headers come back in their places`() {
    let headers = [
      HeaderField(id: UUID(), name: "Accept", value: "*/*"),
      HeaderField(id: UUID(), name: "", value: "no name yet"),
      HeaderField(id: UUID(), enabled: false),
      HeaderField(id: UUID(), name: "X-Debug", value: "1", enabled: false),
      HeaderField(id: UUID(), name: "Cookie", value: "a=1"),
      HeaderField(id: UUID(), name: "", value: "kept", enabled: false),
    ]
    let unchecked = headers.unchecked
    expectNoDifference(unchecked, [
      UncheckedRows.Header(position: 1, name: "X-Debug", value: "1"),
      UncheckedRows.Header(position: 3, name: "", value: "kept"),
    ])

    var reopened = [headers[0], headers[4]]
    reopened.putBack(unchecked) { UUID() }
    expectNoDifference(reopened.map(\.name), ["Accept", "X-Debug", "Cookie", ""])
    expectNoDifference(reopened.map(\.enabled), [true, false, true, false])

    var alone = [HeaderField]()
    alone.putBack(unchecked) { UUID() }
    expectNoDifference(alone.map(\.name), ["X-Debug", ""])
  }

  @Test
  func `what a kept row shows is read back with its list's spelling`() {
    let row = UncheckedRows.Pair(position: 0, text: "full+name=a+b%2Fc")
    let parameter = row.decoded(.template)
    #expect(parameter.name == "full+name")
    #expect(parameter.value == "a+b/c")
    let field = row.decoded(.form)
    #expect(field.name == "full name")
    #expect(field.value == "a b/c")
  }

  @Test
  func `a request carries its unchecked rows, and one without any has none`() throws {
    var request = RepeatableRequest(
      id: UUID(),
      source: .new,
      name: "Search",
      method: "GET",
      urlString: "https://api.example.com/s",
      headers: [],
    )
    let bare = try JSONEncoder().encode(request)
    request.unchecked = UncheckedRows(
      parameters: [UncheckedRows.Pair(position: 0, text: "page=1")],
      headers: [UncheckedRows.Header(position: 0, name: "X-Debug", value: "1")],
      fields: [UncheckedRows.Pair(position: 2, text: "flag")],
    )
    let carried = try JSONDecoder().decode(RepeatableRequest.self, from: JSONEncoder().encode(request))
    expectNoDifference(carried, request)

    var written = try #require(JSONSerialization.jsonObject(with: bare) as? [String: Any])
    written["unchecked"] = nil
    let before = try JSONDecoder().decode(
      RepeatableRequest.self,
      from: JSONSerialization.data(withJSONObject: written),
    )
    #expect(before.unchecked.isEmpty)
    written["unchecked"] = ["parameters": "later"]
    let after = try JSONDecoder().decode(
      RepeatableRequest.self,
      from: JSONSerialization.data(withJSONObject: written),
    )
    #expect(after.unchecked.isEmpty)
    #expect(after.urlString == request.urlString)
  }

  @Test
  func `sending fills in a request without its unchecked rows`() {
    let request = RepeatableRequest(
      id: UUID(),
      source: .new,
      name: "",
      method: "GET",
      urlString: "https://api.example.com/s",
      headers: [],
      unchecked: UncheckedRows(
        parameters: [UncheckedRows.Pair(position: 0, text: "token={{token}}")],
        headers: [UncheckedRows.Header(position: 0, name: "X-Tenant", value: "{{tenant}}")],
      ),
    )
    #expect(request.variableNames.isEmpty)

    let shared = InheritedHeader(name: "X-Tenant", value: "acme", collectionID: UUID())
    let sent = request.inheriting([shared]).resolvingVariables(["token": "abc"])
    #expect(sent.urlString == "https://api.example.com/s")
    expectNoDifference(sent.headers, [OrderedRequestHeader(name: "X-Tenant", value: "acme")])
  }
}
