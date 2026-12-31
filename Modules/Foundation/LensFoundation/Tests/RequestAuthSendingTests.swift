import Foundation
import ProxyEngine
import Testing
@testable import LensFoundation

struct RequestAuthSendingTests {
  private let outer: UUID = .init()
  private let inner: UUID = .init()

  private func request(
    _ url: String = "https://api.acme.test/v1/me",
    headers: [OrderedRequestHeader] = [],
    auth: RequestAuth? = nil,
  ) -> RepeatableRequest {
    RepeatableRequest(id: UUID(), source: .new, name: "Me", method: "GET", urlString: url, headers: headers, auth: auth)
  }

  private func sent(
    _ request: RepeatableRequest,
    in layers: [SharedHeaders.Layer] = [],
    values: [String: String] = [:],
  ) -> RepeatableRequest {
    request.inheriting(SharedHeaders.inheritance(from: layers)).resolvingVariables(values)
  }

  private func header(_ name: String, _ value: String) -> OrderedRequestHeader {
    OrderedRequestHeader(name: name, value: value)
  }

  @Test
  func `a request goes with its own setting, else the nearest collection's`() {
    let layers = [
      SharedHeaders.Layer(collectionID: outer, auth: .bearer(token: "outer")),
      SharedHeaders.Layer(collectionID: inner, auth: .apiKey(name: "X-API-Key", value: "k1", placement: .header)),
    ]
    #expect(sent(request(), in: layers).headers == [header("X-API-Key", "k1")])
    #expect(sent(request(), in: [layers[0], .init(collectionID: inner)]).headers == [header("Authorization", "Bearer outer")])
    #expect(sent(request(auth: .bearer(token: "own")), in: layers).headers == [header("Authorization", "Bearer own")])
    #expect(SharedHeaders.inheritance(from: layers).auth?.collectionID == inner)
    #expect(SharedHeaders.inheritance(from: []).auth == nil)
  }

  @Test
  func `an OAuth 2_0 setting goes out as the token in its variable`() {
    let setting = RequestAuth.oauth2(.init(
      tokenURL: "https://{{host}}/token",
      clientID: "lens",
      clientSecret: "{{secret}}",
      tokenVariable: "orders_token",
    ))
    let layers = [SharedHeaders.Layer(collectionID: outer, auth: setting)]
    let values = ["orders_token": "abc", "secret": "s3cret", "host": "auth.acme.test"]
    #expect(sent(request(), in: layers, values: values).headers == [header("Authorization", "Bearer abc")])
    #expect(sent(request(), in: layers).headers == [header("Authorization", "Bearer {{orders_token}}")])
    #expect(request(auth: setting).variableNames == ["orders_token"])
  }

  @Test
  func `a header the request writes itself takes the setting's place on it`() {
    let setting = RequestAuth.oauth2(.init(tokenURL: "https://auth.acme.test/token", clientID: "lens"))
    #expect(request(auth: setting).attachedAuth == setting)
    #expect(request(headers: [header("authorization", "mine")], auth: setting).attachedAuth == nil)
    #expect(request(headers: [header("Accept", "*/*")], auth: setting).attachedAuth == setting)
    #expect(request(auth: RequestAuth.none).attachedAuth == RequestAuth.none)
    #expect(request().attachedAuth == nil)
  }

  @Test
  func `No Auth stops there: nothing further out is attached`() {
    let layers = [
      SharedHeaders.Layer(collectionID: outer, auth: .bearer(token: "outer")),
      SharedHeaders.Layer(collectionID: inner, auth: RequestAuth.none),
    ]
    #expect(sent(request(), in: layers).headers.isEmpty)
    #expect(sent(request(auth: RequestAuth.none), in: [layers[0]]).headers.isEmpty)
  }

  @Test
  func `No Auth leaves an inherited header alone`() {
    let layers = [SharedHeaders.Layer(collectionID: outer, headers: [header("Authorization", "Bearer shared")])]
    #expect(sent(request(auth: RequestAuth.none), in: layers).headers == [header("Authorization", "Bearer shared")])
  }

  @Test
  func `a setting with a blank field attaches nothing and doesn't fall back to the one outside`() {
    let layers = [
      SharedHeaders.Layer(collectionID: outer, auth: .bearer(token: "outer")),
      SharedHeaders.Layer(collectionID: inner, auth: .bearer(token: "")),
    ]
    #expect(sent(request(), in: layers).headers.isEmpty)
    #expect(sent(request(auth: .basic(username: " ", password: "x")), in: [layers[0]]).headers.isEmpty)
    #expect(sent(request(auth: .bearer(token: "{{token}}")), values: ["token": ""]).headers.isEmpty)
  }

  @Test
  func `the setting's header replaces the same name from a collection further out`() {
    let layers = [
      SharedHeaders.Layer(collectionID: outer, headers: [header("authorization", "Bearer old"), header("Accept", "*/*")]),
      SharedHeaders.Layer(collectionID: inner, auth: .bearer(token: "new")),
    ]
    #expect(sent(request(), in: layers).headers == [header("Authorization", "Bearer new"), header("Accept", "*/*")])
    #expect(
      sent(request(auth: .bearer(token: "own")), in: [layers[0]]).headers
        == [header("Authorization", "Bearer own"), header("Accept", "*/*")]
    )
  }

  @Test
  func `a header written in the setting's collection or inside it is sent instead`() {
    let written = header("Authorization", "Bearer written")
    let same = [SharedHeaders.Layer(collectionID: outer, headers: [written], auth: .bearer(token: "set"))]
    #expect(sent(request(), in: same).headers == [written])
    #expect(SharedHeaders.inheritance(from: same).auth?.isReplacedByHeader == true)

    let inside = [
      SharedHeaders.Layer(collectionID: outer, auth: .bearer(token: "set")),
      SharedHeaders.Layer(collectionID: inner, headers: [written]),
    ]
    #expect(sent(request(), in: inside).headers == [written])

    let layers = [SharedHeaders.Layer(collectionID: outer, auth: .bearer(token: "set"))]
    #expect(sent(request(headers: [written]), in: layers).headers == [written])
    #expect(sent(request(headers: [written], auth: .bearer(token: "own"))).headers == [written])
    #expect(
      sent(request(headers: [header("Accept", "*/*")]), in: layers).headers
        == [header("Authorization", "Bearer set"), header("Accept", "*/*")]
    )
  }

  @Test
  func `a replaced setting doesn't take the outer header away`() {
    let layers = [
      SharedHeaders.Layer(collectionID: outer, headers: [header("X-API-Key", "outer")]),
      SharedHeaders.Layer(
        collectionID: inner,
        headers: [header("x-api-key", "written")],
        auth: .apiKey(name: "X-API-Key", value: "set", placement: .header),
      ),
    ]
    #expect(sent(request(), in: layers).headers == [header("x-api-key", "written")])
  }

  @Test
  func `variables are filled first, then Basic is encoded`() {
    let auth = RequestAuth.basic(username: "{{user}}", password: "{{password}}")
    let template = request(auth: auth)
    #expect(template.variableNames == ["user", "password"])
    let resolved = template.resolvingVariables(["user": "admin", "password": "s3cret"])
    #expect(resolved.headers == [header("Authorization", "Basic YWRtaW46czNjcmV0")])
    #expect(resolved.auth == nil)
    let missing = template.resolvingVariables(["user": "admin"])
    #expect(missing.headers == [header("Authorization", "Basic \(Data("admin:{{password}}".utf8).base64EncodedString())")])
  }

  @Test
  func `a setting is attached with no variables at all`() {
    #expect(request(auth: .bearer(token: "abc")).resolvingVariables([:]).headers == [header("Authorization", "Bearer abc")])
  }

  @Test
  func `a value can't start a header line of its own`() {
    let resolved = request(auth: .bearer(token: "{{token}}")).resolvingVariables(["token": "abc\r\nX-Evil: 1"])
    #expect(resolved.headers == [header("Authorization", "Bearer abcX-Evil: 1")])
  }

  @Test
  func `an API key named as a header Lens sets itself adds nothing, as written or once filled`() {
    let written = request(auth: .apiKey(name: "Host", value: "evil.example.com", placement: .header))
    #expect(written.resolvingVariables([:]).headers.isEmpty)
    let filled = request(auth: .apiKey(name: "{{name}}", value: "1", placement: .header))
    #expect(filled.resolvingVariables(["name": "content-length"]).headers.isEmpty)
    #expect(filled.resolvingVariables(["name": "X-API-Key"]).headers == [header("X-API-Key", "1")])
  }

  @Test
  func `an API key in the query is added to the filled address, encoded`() {
    let auth = RequestAuth.apiKey(name: "api key", value: "{{key}}", placement: .query)
    #expect(
      request("{{base}}/users?page=1#top", auth: auth)
        .resolvingVariables(["base": "https://api.acme.test", "key": "a&b=c"]).urlString
        == "https://api.acme.test/users?page=1&api%20key=a%26b%3Dc#top"
    )
    #expect(
      request("https://api.acme.test", auth: .apiKey(name: "k", value: "v", placement: .query))
        .resolvingVariables([:]).urlString == "https://api.acme.test?k=v"
    )
    #expect(
      request("https://api.acme.test/x?", auth: .apiKey(name: "k", value: "v", placement: .query))
        .resolvingVariables([:]).urlString == "https://api.acme.test/x?k=v"
    )
    #expect(
      request("https://api.acme.test/{{missing}}?q=a+b%20c", auth: .apiKey(name: "k", value: "v", placement: .query))
        .resolvingVariables([:]).urlString == "https://api.acme.test/{{missing}}?q=a+b%20c&k=v"
    )
    #expect(request(auth: auth).resolvingVariables(["key": "v"]).headers.isEmpty)
  }

  @Test
  func `an API key isn't added to a query that already names it`() {
    let auth = RequestAuth.apiKey(name: "api_key", value: "set", placement: .query)
    #expect(
      request("https://api.acme.test/x?api_key=written", auth: auth).resolvingVariables([:]).urlString
        == "https://api.acme.test/x?api_key=written"
    )
    #expect(
      request("https://api.acme.test/x?api%5Fkey=written", auth: auth).resolvingVariables([:]).urlString
        == "https://api.acme.test/x?api%5Fkey=written"
    )
    let layers = [SharedHeaders.Layer(collectionID: outer, headers: [header("api_key", "h")], auth: auth)]
    let resolved = sent(request(), in: layers)
    #expect(resolved.headers == [header("api_key", "h")])
    #expect(resolved.urlString == "https://api.acme.test/v1/me?api_key=set")
  }

  @Test
  func `a request written before auth settings, or with a type this build doesn't know, inherits`() throws {
    let saved = request(auth: .apiKey(name: "k", value: "v", placement: .query))
    let data = try JSONEncoder().encode(saved)
    #expect(try JSONDecoder().decode(RepeatableRequest.self, from: data) == saved)

    var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    object["auth"] = ["type": "digest"]
    let unknown = try JSONDecoder().decode(RepeatableRequest.self, from: JSONSerialization.data(withJSONObject: object))
    #expect(unknown.auth == nil)
    object["auth"] = nil
    let old = try JSONDecoder().decode(RepeatableRequest.self, from: JSONSerialization.data(withJSONObject: object))
    #expect(old.auth == nil)
  }
}
