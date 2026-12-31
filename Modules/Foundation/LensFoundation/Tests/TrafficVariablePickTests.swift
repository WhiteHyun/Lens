import Foundation
import LensFoundation
import ProxyEngine
import Testing

struct TrafficVariablePickTests {
  @Test
  func `A response that a rule emptied gives nothing of the server's body`() throws {
    let transaction = try HttpTransaction(
      sequenceNumber: 1,
      method: "POST",
      url: #require(URL(string: "https://api.acme.test/login")),
      host: "api.acme.test",
      requestHeaders: [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
    )
    transaction.connectionState = .completed
    transaction.statusCode = 200
    transaction.responseHeaders = [("Content-Type", "application/json")]
    let token = Data(#"{"token":"abc"}"#.utf8)
    func received(_ modified: ModifiedResponse?) -> CapturedResponse? {
      transaction.modifiedResponse = modified
      return CapturedResponse(TrafficBodies(
        version: 1,
        row: TrafficRow(transaction),
        requestBody: nil,
        responseBody: token,
        modifiedResponseBody: modified?.body,
        webSocketMessages: [],
      ))
    }

    #expect(received(nil)?.body == token)
    let emptied = received(ModifiedResponse(statusCode: 204, statusMessage: "No Content", headers: [], body: nil))
    #expect(emptied?.statusCode == 204)
    #expect(emptied?.body == nil)
  }

  @Test
  func `Authorization suggests token and other names keep a variable name's characters`() {
    #expect(TrafficVariablePick.suggestedName(for: .requestHeader, named: "authorization") == "token")
    #expect(TrafficVariablePick.suggestedName(for: .requestCookie, named: "Authorization") == "Authorization")
    #expect(TrafficVariablePick.suggestedName(for: .responseHeader, named: "X-CSRF-Token") == "X-CSRF-Token")
    #expect(TrafficVariablePick.suggestedName(for: .query, named: "access token[]") == "access_token")
    #expect(TrafficVariablePick.suggestedName(for: .responseJSON, named: "") == "value")
  }

  @Test
  func `A header of two tokens has a scheme and other kinds have none`() {
    func pick(_ kind: TrafficVariableSource.Kind, _ value: String) -> TrafficVariablePick {
      TrafficVariablePick(
        id: UUID(),
        selection: TrafficValueSelection(kind: kind, name: "Authorization", value: value),
        host: "api.acme.test",
        path: "/",
      )
    }
    #expect(pick(.requestHeader, "Bearer abc").scheme?.credentials == "abc")
    #expect(pick(.requestHeader, "abc").scheme == nil)
    #expect(pick(.requestCookie, "Bearer abc").scheme == nil)
  }

  @Test
  func `A location is copied as the path jq takes, which a source reads too`() {
    let json = Data(#"{"a_1":{"items":[1,{"price":7}]},"a.b":2,"user-id":3,"1st":4,"이름":6,"":8,"a/b":9,"a":{"b c":[10]}}"#.utf8)
    let cases: [(JSONLocation, String, String)] = [
      (JSONLocation([.key("a_1"), .key("items"), .index(1), .key("price")]), ".a_1.items[1].price", "7"),
      (JSONLocation([.key("a.b")]), #".["a.b"]"#, "2"),
      (JSONLocation([.key("user-id")]), #".["user-id"]"#, "3"),
      (JSONLocation([.key("1st")]), #".["1st"]"#, "4"),
      (JSONLocation([.key("이름")]), #".["이름"]"#, "6"),
      (JSONLocation([.key("")]), #".[""]"#, "8"),
      (JSONLocation([.key("a/b")]), #".["a/b"]"#, "9"),
      (JSONLocation([.key("a"), .key("b c"), .index(0)]), #".a["b c"][0]"#, "10"),
    ]
    let exchange = CapturedExchange(
      host: "api.acme.test",
      path: "/",
      response: CapturedResponse(statusCode: 200, headers: [], body: json),
      completedAt: 1,
    )
    for (location, path, value) in cases {
      #expect(location.jqPath == path)
      let source = TrafficVariableSource(
        id: UUID(),
        variable: "v",
        host: "api.acme.test",
        kind: .responseJSON,
        expression: path,
      )
      #expect(source.value(in: exchange) == value)
    }
    #expect(JSONLocation([.index(0), .key("id")]).jqPath == ".[0].id")
    #expect(JSONLocation([.key(#"say "hi""#)]).jqPath == #".["say \"hi\""]"#)
  }

  @Test
  func `A notice names a place by its last key`() {
    #expect(JSONLocation([.key("data"), .key("price")]).name == "price")
    #expect(JSONLocation([.key("data"), .key("items"), .index(3)]).name == "items[3]")
    #expect(JSONLocation([.key("grid"), .index(0), .index(2)]).name == "grid[0][2]")
    #expect(JSONLocation([.index(0)]).name == "[0]")
  }

  @Test
  func `A location writes the path a source reads back`() throws {
    let json = Data(#"{"data":{"items":[{"id":7}],"a.b":"dot","it's":"quote","say \"hi\"":"both ' kinds"}}"#.utf8)
    let cases: [(JSONLocation, String?, String?)] = [
      (JSONLocation([.key("data"), .key("items"), .index(0), .key("id")]), "$.data.items[0].id", "7"),
      (JSONLocation([.key("data"), .key("a.b")]), #"$.data["a.b"]"#, "dot"),
      (JSONLocation([.key("data"), .key("it's")]), #"$.data["it's"]"#, "quote"),
      (JSONLocation([.key("data"), .key(#"say "hi""#)]), #"$.data['say "hi"']"#, "both ' kinds"),
    ]
    for (location, expression, value) in cases {
      #expect(location.expression == expression)
      #expect(location.value(in: json) == value)
      let source = try TrafficVariableSource(
        id: UUID(),
        variable: "v",
        host: "api.acme.test",
        kind: .responseJSON,
        expression: #require(expression),
      )
      let exchange = CapturedExchange(
        host: "api.acme.test",
        path: "/",
        response: CapturedResponse(statusCode: 200, headers: [], body: json),
        completedAt: 1,
      )
      #expect(source.value(in: exchange) == value)
    }
  }

  @Test
  func `A key with both kinds of quote has no path but still has a value`() {
    let json = Data(#"{"a\"b'c":"x"}"#.utf8)
    let location = JSONLocation([.key(#"a"b'c"#)])
    #expect(location.expression == nil)
    #expect(location.value(in: json) == "x")
    let selection = TrafficValueSelection(kind: .responseJSON, location: location, in: json)
    #expect(selection?.expression == nil)
    #expect(selection?.value == "x")
    #expect(selection?.suggestedName == "a_b_c")
  }

  @Test
  func `A null and a missing place give no selection`() {
    let json = Data(#"{"a":null}"#.utf8)
    #expect(TrafficValueSelection(kind: .responseJSON, location: JSONLocation([.key("a")]), in: json) == nil)
    #expect(TrafficValueSelection(kind: .responseJSON, location: JSONLocation([.key("b")]), in: json) == nil)
  }

  @Test
  func `Each line of a pretty-printed document has the place it shows`() throws {
    let json = Data(#"{"user":{"name":"Kim","tags":["a",{"k: v":1}],"empty":{}},"n":[],"key \"q\"":true}"#.utf8)
    let pretty = try #require(JSONPrettyPrinter.prettyPrint(json))
    let lines = pretty.components(separatedBy: "\n")
    let locations = JSONLocation.lines(ofPrettyJSON: lines)
    #expect(locations.count == lines.count)
    #expect(locations.first == .some(nil))

    var seen = [String]()
    for (line, location) in zip(lines, locations) {
      guard let location, let expression = location.expression else { continue }
      seen.append(expression)
      if let value = location.value(in: json), !value.hasPrefix("{"), !value.hasPrefix("[") {
        #expect(line.contains(value == "true" ? "true" : value))
      }
    }
    #expect(Set(seen) == [
      "$.user",
      "$.user.name",
      "$.user.tags",
      "$.user.tags[0]",
      "$.user.tags[1]",
      #"$.user.tags[1]["k: v"]"#,
      "$.user.empty",
      "$.n",
      #"$['key "q"']"#,
    ])
  }

  @Test
  func `An array at the root counts its elements`() throws {
    let pretty = try #require(JSONPrettyPrinter.prettyPrint(Data(#"[{"id":1},{"id":2}]"#.utf8)))
    let expressions = JSONLocation.lines(ofPrettyJSON: pretty.components(separatedBy: "\n"))
      .compactMap { $0?.expression }
    #expect(expressions == ["$[0]", "$[0].id", "$[1]", "$[1].id"])
  }

  @Test
  func `Text that isn't laid out as pretty JSON has no places`() {
    #expect(JSONLocation.lines(ofPrettyJSON: ["{", "  not json", "}"]).allSatisfy { $0 == nil })
    #expect(JSONLocation.lines(ofPrettyJSON: ["}"]).allSatisfy { $0 == nil })
  }

  @MainActor
  @Test
  func `A row reads as an exchange without bodies and with the response the client got`() throws {
    let transaction = try HttpTransaction(
      sequenceNumber: 1,
      method: "GET",
      url: #require(URL(string: "https://api.acme.test:8443/v1/me?x=1")),
      host: "api.acme.test:8443",
      requestHeaders: [("Authorization", "Bearer abc")],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
    )
    transaction.statusCode = 200
    transaction.responseHeaders = [("X-Token", "original")]
    transaction.completionTime = Date(timeIntervalSinceReferenceDate: 50)
    var exchange = CapturedExchange(TrafficRow(transaction))
    #expect(exchange.host == "api.acme.test:8443")
    #expect(exchange.path == "/v1/me")
    #expect(exchange.completedAt == 50)
    #expect(exchange.response?.headers == [OrderedRequestHeader(name: "X-Token", value: "original")])

    transaction.modifiedResponse = ModifiedResponse(
      statusCode: 201,
      statusMessage: nil,
      headers: [("X-Token", "modified")],
      body: nil,
    )
    exchange = CapturedExchange(TrafficRow(transaction))
    #expect(exchange.response?.statusCode == 201)
    #expect(exchange.response?.headers == [OrderedRequestHeader(name: "X-Token", value: "modified")])

    let pending = try HttpTransaction(
      sequenceNumber: 2,
      method: "GET",
      url: #require(URL(string: "https://api.acme.test/")),
      host: "api.acme.test",
      requestHeaders: [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
    )
    #expect(CapturedExchange(TrafficRow(pending)).response == nil)
  }
}
