import Foundation
import Testing
@testable import LensFoundation

struct RequestVariablesTests {
  @Test
  func `a template's names are listed once each, in order`() {
    #expect(RequestVariables.names(in: "{{baseUrl}}/users/{{ id }}?t={{baseUrl}}") == ["baseUrl", "id"])
  }

  @Test
  func `variables with values are put in and the rest stay as written`() {
    let text = "Bearer {{token}} for {{user}}"
    #expect(RequestVariables.substitute(text, values: ["token": "abc"]) == "Bearer abc for {{user}}")
  }

  @Test
  func `text that only looks like a template goes out unchanged`() {
    let values = ["token": "abc"]
    #expect(RequestVariables.substitute("{{ not a name }}", values: values) == "{{ not a name }}")
    #expect(RequestVariables.substitute("{{token", values: values) == "{{token")
    #expect(RequestVariables.substitute("{{}}", values: values) == "{{}}")
  }

  @Test
  func `a name inside extra braces is still found`() {
    #expect(RequestVariables.substitute("{{{token}}}", values: ["token": "abc"]) == "{abc}")
  }

  @Test
  func `names take letters, numbers, underscores, hyphens and dots`() {
    #expect(RequestVariables.isValidName("access_token"))
    #expect(RequestVariables.isValidName("api.v2-key"))
    #expect(RequestVariables.isValidName("토큰"))
    #expect(!RequestVariables.isValidName(""))
    #expect(!RequestVariables.isValidName("two words"))
    #expect(!RequestVariables.isValidName("a{b"))
  }

  @Test
  func `names that hold credentials look secret`() {
    #expect(RequestVariables.looksSecret("accessToken"))
    #expect(RequestVariables.looksSecret("API_KEY"))
    #expect(!RequestVariables.looksSecret("baseUrl"))
  }

  @Test
  func `only query replacements are escaped`() {
    let template = "{{base}}/orders/{{path}}?flag&{{name}}={{value}}&v={{value}}&k=a+b%2fc&m={{missing}}#{{page}}"
    let request = RepeatableRequest(id: UUID(), source: .new, name: "Search", method: "GET", urlString: template)
    let sent = request.resolvingVariables([
      "base": "https://qa.lens.test",
      "path": "one/two",
      "name": "a=b",
      "page": "p/q",
      "value": "A&B +#%2F=50%",
    ])
    let value = "A%26B%20%2B%23%2F%3D50%25"
    #expect(sent.urlString == "https://qa.lens.test/orders/one/two?flag&a%3Db=\(value)&v=\(value)&k=a+b%2fc&m={{missing}}#p/q")
    #expect(request.urlString == template)
  }

  @Test
  func `form variables respect the resolved media type`() {
    let request = RepeatableRequest(
      id: UUID(),
      source: .new,
      name: "Save",
      method: "POST",
      urlString: "https://qa.lens.test",
      headers: [.init(name: "content-type", value: "{{type}}; charset=UTF-8")],
      body: Data("{{key}}={{ value }}&fixed=one+two&empty=&other={{missing}}".utf8),
    )
    var values = ["key": "a=b", "value": "a +&=한%2f", "type": "Application/X-WWW-Form-Urlencoded"]
    let body = request.resolvingVariables(values).body
    #expect(body == Data("a%3Db=a+%2B%26%3D%ED%95%9C%2f&fixed=one+two&empty=&other={{missing}}".utf8))
    values["type"] = "text/plain"
    #expect(request.resolvingVariables(values).body == Data("a=b=a +&=한%2f&fixed=one+two&empty=&other={{missing}}".utf8))
  }

  @Test
  func `whole query and body templates remain raw`() {
    let request = RepeatableRequest(
      id: UUID(),
      source: .new,
      name: "Search",
      method: "POST",
      urlString: "{{base}}?{{query}}",
      headers: [.init(name: "Content-Type", value: "application/x-www-form-urlencoded")],
      body: Data("{{query}}".utf8),
    )
    let sent = request.resolvingVariables(["base": "https://qa.lens.test", "query": "a=x+y&b=2"])
    #expect(sent.urlString == "https://qa.lens.test?a=x+y&b=2")
    #expect(sent.body == Data("a=x+y&b=2".utf8))
  }

  @Test
  func `a request is sent with its URL, headers and text body filled in`() {
    let request = RepeatableRequest(
      id: UUID(),
      source: .new,
      name: "Me",
      method: "POST",
      urlString: "{{baseUrl}}/me",
      headers: [
        OrderedRequestHeader(name: "Authorization", value: "Bearer {{token}}"),
        OrderedRequestHeader(name: "X-{{header}}", value: "1"),
      ],
      body: Data(#"{"token":"{{token}}","missing":"{{nope}}"}"#.utf8),
    )

    #expect(request.variableNames == ["baseUrl", "token", "header", "nope"])
    let resolved = request.resolvingVariables([
      "baseUrl": "https://api.example.com",
      "token": "abc",
      "header": "Trace",
    ])

    #expect(resolved.urlString == "https://api.example.com/me")
    #expect(resolved.url != nil)
    #expect(resolved.headers == [
      OrderedRequestHeader(name: "Authorization", value: "Bearer abc"),
      OrderedRequestHeader(name: "X-Trace", value: "1"),
    ])
    #expect(resolved.body == Data(#"{"token":"abc","missing":"{{nope}}"}"#.utf8))
  }

  @Test
  func `a value can't add a header line of its own`() {
    let request = RepeatableRequest(
      id: UUID(),
      source: .new,
      name: "Me",
      method: "GET",
      urlString: "https://example.com",
      headers: [OrderedRequestHeader(name: "Authorization", value: "Bearer {{token}}")],
      body: Data("{{token}}".utf8),
    )
    let resolved = request.resolvingVariables(["token": "abc\r\nX-Lens-Bypass-Rules: 1\n\0"])
    #expect(resolved.headers == [OrderedRequestHeader(name: "Authorization", value: "Bearer abcX-Lens-Bypass-Rules: 1")])
    #expect(resolved.body == Data("abc\r\nX-Lens-Bypass-Rules: 1\n\0".utf8))
  }

  @Test
  func `a binary body is never rewritten`() {
    var bytes = Data("{{token}}".utf8)
    bytes.append(0xFF)
    let request = RepeatableRequest(id: UUID(), source: .new, name: "Upload", method: "POST", urlString: "", body: bytes)
    #expect(request.resolvingVariables(["token": "abc"]).body == bytes)
  }

  @Test
  func `a request saved before rules existed decodes with none`() throws {
    let id = UUID()
    let json = """
      {"id":"\(id.uuidString)","source":{"new":{}},"name":"Old","method":"GET",\
      "urlString":"https://example.com","headers":[]}
      """
    let request = try JSONDecoder().decode(RepeatableRequest.self, from: Data(json.utf8))
    #expect(request.captures.isEmpty)
    #expect(request.name == "Old")
  }

  @Test
  func `rules survive the round trip a request takes to the core and back`() throws {
    let request = RepeatableRequest(
      id: UUID(),
      source: .saved(UUID()),
      name: "Login",
      method: "POST",
      urlString: "https://example.com/login",
      captures: [VariableCapture(id: UUID(), variable: "token", kind: .jsonPath, expression: "$.access_token")],
    )
    let decoded = try JSONDecoder().decode(RepeatableRequest.self, from: JSONEncoder().encode(request))
    #expect(decoded == request)
  }

  private func response(
    headers: [OrderedRequestHeader] = [],
    body: String? = nil,
  ) -> CapturedResponse {
    CapturedResponse(statusCode: 200, headers: headers, body: body.map { Data($0.utf8) })
  }

  private func capture(_ kind: VariableCapture.Kind, _ expression: String) -> VariableCapture {
    VariableCapture(id: UUID(), variable: "value", kind: kind, expression: expression)
  }

  @Test
  func `a JSON path reads nested keys and array items`() {
    let body = #"{"data":{"access_token":"abc","items":[{"id":7},{"id":8}],"user name":"Kim"}}"#
    let login = response(body: body)
    #expect(capture(.jsonPath, "$.data.access_token").value(in: login) == "abc")
    #expect(capture(.jsonPath, "data.access_token").value(in: login) == "abc")
    #expect(capture(.jsonPath, "$.data.items[1].id").value(in: login) == "8")
    #expect(capture(.jsonPath, "$.data.items[-1].id").value(in: login) == "8")
    #expect(capture(.jsonPath, #"$.data["user name"]"#).value(in: login) == "Kim")
    #expect(capture(.jsonPath, "$['data']['access_token']").value(in: login) == "abc")
    #expect(capture(.jsonPath, ".data.access_token").value(in: login) == "abc")
    #expect(capture(.jsonPath, "[ 'data' ].items[ 0 ].id").value(in: login) == "7")
  }

  @Test
  func `a quoted key may hold brackets and dots`() {
    let body = #"{"a]b":{"c.d":"x"}}"#
    #expect(capture(.jsonPath, #"$["a]b"]["c.d"]"#).value(in: response(body: body)) == "x")
    #expect(capture(.jsonPath, #"$["a]b"#).value(in: response(body: body)) == nil)
  }

  @Test
  func `numbers and booleans are saved as JSON writes them, objects as compact JSON`() {
    let body = #"{"expires":3600,"ratio":0.5,"admin":true,"user":{"name":"Kim","id":1},"tags":["a","b"]}"#
    let login = response(body: body)
    #expect(capture(.jsonPath, "expires").value(in: login) == "3600")
    #expect(capture(.jsonPath, "ratio").value(in: login) == "0.5")
    #expect(capture(.jsonPath, "admin").value(in: login) == "true")
    #expect(capture(.jsonPath, "user").value(in: login) == #"{"id":1,"name":"Kim"}"#)
    #expect(capture(.jsonPath, "tags").value(in: login) == #"["a","b"]"#)
  }

  @Test
  func `a number keeps its spelling, by itself and in an object`() {
    let order = response(body: #"{"total":19.99,"tax":1.0,"lines":[{"price":10.50,"id":7}],"note":"5.0"}"#)
    #expect(capture(.jsonPath, "total").value(in: order) == "19.99")
    #expect(capture(.jsonPath, "tax").value(in: order) == "1.0")
    #expect(capture(.jsonPath, "note").value(in: order) == "5.0")
    #expect(capture(.jsonPath, "lines").value(in: order) == #"[{"id":7,"price":10.50}]"#)
    #expect(capture(.jsonPath, "$").value(in: response(body: "0.10")) == "0.10")
  }

  @Test
  func `a missing value, a null and a body that isn't JSON find nothing`() {
    let login = response(body: #"{"token":null,"items":[]}"#)
    #expect(capture(.jsonPath, "token").value(in: login) == nil)
    #expect(capture(.jsonPath, "refresh").value(in: login) == nil)
    #expect(capture(.jsonPath, "items[0]").value(in: login) == nil)
    #expect(capture(.jsonPath, "token.value").value(in: login) == nil)
    #expect(capture(.jsonPath, "token").value(in: response(body: "<html>")) == nil)
    #expect(capture(.jsonPath, "token").value(in: response()) == nil)
    #expect(capture(.jsonPath, "$.[").value(in: login) == nil)
  }

  @Test
  func `a header is found whatever its case`() {
    let login = response(headers: [OrderedRequestHeader(name: "X-Auth-Token", value: "abc")])
    #expect(capture(.header, "x-auth-token").value(in: login) == "abc")
    #expect(capture(.header, "X-Other").value(in: login) == nil)
  }

  @Test
  func `a cookie is the last value the response sets for its name`() {
    let login = response(headers: [
      OrderedRequestHeader(name: "Set-Cookie", value: "session=old; Path=/"),
      OrderedRequestHeader(name: "Content-Type", value: "application/json"),
      OrderedRequestHeader(name: "set-cookie", value: "theme=dark"),
      OrderedRequestHeader(name: "Set-Cookie", value: #"session="new value"; HttpOnly; Secure"#),
    ])
    #expect(capture(.cookie, "session").value(in: login) == "new value")
    #expect(capture(.cookie, "theme").value(in: login) == "dark")
    #expect(capture(.cookie, "Session").value(in: login) == nil)
  }

  @Test
  func `a rule needs a valid name and something to look for`() {
    #expect(VariableCapture(id: UUID(), variable: "token", expression: "$.token").isComplete)
    #expect(!VariableCapture(id: UUID(), variable: "", expression: "$.token").isComplete)
    #expect(!VariableCapture(id: UUID(), variable: "my token", expression: "$.token").isComplete)
    #expect(!VariableCapture(id: UUID(), variable: "token", expression: " ").isComplete)
  }
}
