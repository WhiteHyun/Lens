import Foundation
import LensFoundation
import Testing

struct TrafficVariableSourceTests {
  private func header(_ name: String, _ value: String) -> OrderedRequestHeader {
    OrderedRequestHeader(name: name, value: value)
  }

  private func source(
    _ kind: TrafficVariableSource.Kind,
    _ expression: String,
    host: String = "api.acme.test",
    path: String? = nil,
    scheme: String? = nil,
  ) -> TrafficVariableSource {
    TrafficVariableSource(
      id: UUID(),
      variable: "token",
      host: host,
      path: path,
      kind: kind,
      expression: expression,
      scheme: scheme,
    )
  }

  private func exchange(
    _ url: String = "https://api.acme.test/v1/users?page=2",
    host: String = "api.acme.test",
    requestHeaders: [OrderedRequestHeader] = [],
    requestBody: String? = nil,
    status: Int? = 200,
    responseHeaders: [OrderedRequestHeader] = [],
    responseBody: String? = nil,
    isSentByLens: Bool = false,
    completedAt: Double? = 100,
  ) throws -> CapturedExchange {
    try CapturedExchange(
      host: host,
      url: #require(URL(string: url)),
      requestHeaders: requestHeaders,
      requestBody: requestBody.map { Data($0.utf8) },
      response: status.map {
        CapturedResponse(statusCode: $0, headers: responseHeaders, body: responseBody.map { Data($0.utf8) })
      },
      isSentByLens: isSentByLens,
      completedAt: completedAt,
    )
  }

  @Test
  func `each kind reads its own place`() throws {
    let exchange = try exchange(
      "https://api.acme.test/v1/login?tenant=acme%20co",
      requestHeaders: [header("authorization", "Bearer abc"), header("Cookie", "theme=dark; sid=\"s-1\"")],
      requestBody: #"{"refresh":{"token":"r-1"}}"#,
      responseHeaders: [header("X-Request-Id", "req-9"), header("Set-Cookie", "session=s-2; Path=/; HttpOnly")],
      responseBody: #"{"data":{"access_token":"a-1"}}"#,
    )

    #expect(source(.requestHeader, "Authorization").value(in: exchange) == "Bearer abc")
    #expect(source(.requestCookie, "sid").value(in: exchange) == "s-1")
    #expect(source(.query, "tenant").value(in: exchange) == "acme co")
    #expect(source(.requestJSON, "$.refresh.token").value(in: exchange) == "r-1")
    #expect(source(.responseHeader, "x-request-id").value(in: exchange) == "req-9")
    #expect(source(.responseCookie, "session").value(in: exchange) == "s-2")
    #expect(source(.responseJSON, "data.access_token").value(in: exchange) == "a-1")
  }

  @Test
  func `a missing value is not found`() throws {
    let exchange = try exchange(responseBody: "<html>")

    for kind in TrafficVariableSource.Kind.allCases {
      #expect(source(kind, "missing").value(in: exchange) == nil)
    }
  }

  @Test
  func `an empty value is not found`() throws {
    let exchange = try exchange(
      "https://api.acme.test/v1/users?token=",
      requestHeaders: [header("X-Token", ""), header("Cookie", "sid=")],
      requestBody: #"{"token":""}"#,
      responseHeaders: [header("X-Token", ""), header("Set-Cookie", "session=; Max-Age=0")],
      responseBody: #"{"token":""}"#,
    )
    let sources = [
      source(.requestHeader, "X-Token"),
      source(.requestCookie, "sid"),
      source(.query, "token"),
      source(.requestJSON, "$.token"),
      source(.responseHeader, "X-Token"),
      source(.responseCookie, "session"),
      source(.responseJSON, "$.token"),
    ]

    for source in sources {
      #expect(source.value(in: exchange) == nil)
      #expect(
        TrafficVariableUpdate.decision(for: source, exchange: exchange, current: .init(value: "good", referenceTime: 1))
          == .notFound
      )
    }
  }

  @Test
  func `a source with an empty path is not complete`() {
    #expect(source(.responseJSON, "$.token", path: "/v1/login").isComplete)
    #expect(source(.responseJSON, "$.token").isComplete)
    #expect(!source(.responseJSON, "$.token", path: "").isComplete)
  }

  @Test
  func `a request without a response has no response values`() throws {
    let exchange = try exchange(status: nil)

    #expect(source(.responseHeader, "X-Request-Id").value(in: exchange) == nil)
    #expect(source(.responseCookie, "session").value(in: exchange) == nil)
    #expect(source(.responseJSON, "$.a").value(in: exchange) == nil)
  }

  @Test
  func `a scheme and its credentials are two tokens with one space`() {
    #expect(TrafficVariableSource.schemeAndCredentials(of: "Bearer abc")?.credentials == "abc")
    #expect(TrafficVariableSource.schemeAndCredentials(of: "Basic dXNlcjpwdw==")?.scheme == "Basic")
    #expect(TrafficVariableSource.schemeAndCredentials(of: "abc") == nil)
    #expect(TrafficVariableSource.schemeAndCredentials(of: "Bearer  abc") == nil)
    #expect(TrafficVariableSource.schemeAndCredentials(of: "Bearer abc ") == nil)
    #expect(TrafficVariableSource.schemeAndCredentials(of: "Mozilla/5.0 (Macintosh) Safari") == nil)
    #expect(TrafficVariableSource.schemeAndCredentials(of: "Digest username=\"a\", realm=\"b\"") == nil)
    #expect(TrafficVariableSource.schemeAndCredentials(of: "1234 abc") == nil)
    #expect(TrafficVariableSource.schemeAndCredentials(of: "Bearer\tabc") == nil)
  }

  @Test
  func `a list or a media type is not a scheme and its credentials`() {
    #expect(TrafficVariableSource.schemeAndCredentials(of: "no-cache, no-store") == nil)
    #expect(TrafficVariableSource.schemeAndCredentials(of: "text/html; charset=utf-8") == nil)
    #expect(TrafficVariableSource.schemeAndCredentials(of: "Mozilla/5.0 Safari") == nil)
    #expect(TrafficVariableSource.schemeAndCredentials(of: "AWS4-HMAC-SHA256 abc")?.scheme == "AWS4-HMAC-SHA256")
  }

  @Test
  func `an empty scheme keeps the whole value`() throws {
    let whole = source(.requestHeader, "Authorization", scheme: "")

    #expect(try whole.value(in: exchange(requestHeaders: [header("Authorization", "Bearer abc")])) == "Bearer abc")
  }

  @Test
  func `a source with a scheme keeps only that scheme's credentials`() throws {
    let bearer = source(.requestHeader, "Authorization", scheme: "Bearer")

    #expect(try bearer.value(in: exchange(requestHeaders: [header("Authorization", "bearer abc")])) == "abc")
    #expect(try bearer.value(in: exchange(requestHeaders: [header("Authorization", "Basic dXNlcjpwdw==")])) == nil)
    #expect(try bearer.value(in: exchange(requestHeaders: [header("Authorization", "abc")])) == nil)
  }

  @Test
  func `the host matches with its port and without regard to case`() throws {
    let local = source(.requestHeader, "Authorization", host: "localhost:3000")

    #expect(try local.matches(exchange("http://localhost:3000/a", host: "LOCALHOST:3000")))
    #expect(try !local.matches(exchange("http://localhost:8080/a", host: "localhost:8080")))
    #expect(try !local.matches(exchange("http://localhost/a", host: "localhost")))
    #expect(try !source(.requestHeader, "Authorization", host: "acme.test").matches(exchange()))
  }

  @Test
  func `a path matches whole and without the query`() throws {
    let login = source(.responseJSON, "$.token", path: "/v1/login")

    #expect(try login.matches(exchange("https://api.acme.test/v1/login?next=%2F")))
    #expect(try !login.matches(exchange("https://api.acme.test/v1/login/refresh")))
    #expect(try !login.matches(exchange("https://api.acme.test/v1/Login")))
    #expect(try source(.responseJSON, "$.token", path: "/").matches(exchange("https://api.acme.test")))
    #expect(try CapturedExchange.path(of: #require(URL(string: "https://api.acme.test/a%20b?x=1"))) == "/a%20b")
  }

  @Test
  func `a new source starts on one path only for a value in a body`() {
    let onePath = TrafficVariableSource.Kind.allCases.filter(\.startsOnOnePath)

    #expect(onePath == [.requestJSON, .responseJSON])
  }

  @Test
  func `a new value is set with the time its transaction ended`() throws {
    let source = source(.requestHeader, "Authorization", scheme: "Bearer")
    let exchange = try exchange(requestHeaders: [header("Authorization", "Bearer new")], completedAt: 200)

    #expect(
      TrafficVariableUpdate.decision(for: source, exchange: exchange, current: nil)
        == .set(value: "new", completedAt: 200)
    )
    #expect(
      TrafficVariableUpdate.decision(
        for: source,
        exchange: exchange,
        current: .init(value: "old", referenceTime: 150),
      ) == .set(value: "new", completedAt: 200)
    )
  }

  @Test
  func `the value the variable holds is left unwritten`() throws {
    let source = source(.requestHeader, "Authorization", scheme: "Bearer")
    let exchange = try exchange(requestHeaders: [header("Authorization", "Bearer same")], completedAt: 200)

    #expect(
      TrafficVariableUpdate.decision(
        for: source,
        exchange: exchange,
        current: .init(value: "same", referenceTime: 150),
      ) == .unchanged
    )
  }

  @Test
  func `traffic that ended before the variable last changed is not read`() throws {
    let source = source(.requestHeader, "Authorization")
    let exchange = try exchange(requestHeaders: [header("Authorization", "old")], completedAt: 100)

    for referenceTime in [100.0, 150.0] {
      #expect(
        TrafficVariableUpdate.decision(
          for: source,
          exchange: exchange,
          current: .init(value: "typed", referenceTime: referenceTime),
        ) == .notFound
      )
    }
  }

  @Test
  func `a request still in flight, or sent by Lens, is not read`() throws {
    let source = source(.requestHeader, "Authorization")
    let headers = [header("Authorization", "{{token}}")]

    #expect(
      try TrafficVariableUpdate.decision(
        for: source,
        exchange: exchange(requestHeaders: headers, completedAt: nil),
        current: nil,
      ) == .notFound
    )
    #expect(
      try TrafficVariableUpdate.decision(
        for: source,
        exchange: exchange(requestHeaders: headers, isSentByLens: true),
        current: nil,
      ) == .notFound
    )
  }

  @Test(arguments: [401, 403, nil] as [Int?])
  func `what the client sent is kept only when the server took it`(status: Int?) throws {
    let exchange = try exchange(
      requestHeaders: [header("Authorization", "abc")],
      status: status,
      responseHeaders: [header("X-Reason", "expired")],
    )

    #expect(
      TrafficVariableUpdate.decision(for: source(.requestHeader, "Authorization"), exchange: exchange, current: nil)
        == .notFound
    )
  }

  @Test
  func `what the server sent is kept whatever the status`() throws {
    let exchange = try exchange(status: 401, responseHeaders: [header("X-Reason", "expired")])

    #expect(
      TrafficVariableUpdate.decision(for: source(.responseHeader, "X-Reason"), exchange: exchange, current: nil)
        == .set(value: "expired", completedAt: 100)
    )
  }

  @Test
  func `another host or path is not read`() throws {
    let source = source(.responseJSON, "$.token", path: "/v1/login")
    let elsewhere = try exchange("https://api.acme.test/v1/me", responseBody: #"{"token":"t"}"#)

    #expect(TrafficVariableUpdate.decision(for: source, exchange: elsewhere, current: nil) == .notFound)
    #expect(!TrafficVariableUpdate.readable(elsewhere, by: source, after: nil))
  }

  @Test
  func `a sweep reads what it can, the latest to end first`() throws {
    let source = source(.requestHeader, "Authorization")
    let exchanges = try [
      exchange(requestHeaders: [header("Authorization", "a")], completedAt: 10),
      exchange(requestHeaders: [header("Authorization", "c")], completedAt: 30),
      exchange(requestHeaders: [header("Authorization", "lens")], isSentByLens: true, completedAt: 40),
      exchange(requestHeaders: [header("Authorization", "b")], completedAt: 20),
      exchange("https://other.acme.test/", host: "other.acme.test", completedAt: 50),
      exchange(requestHeaders: [header("Authorization", "flying")], completedAt: nil),
    ]

    let order = TrafficVariableUpdate.sweepOrder(of: exchanges, for: source, after: 10) { $0 }

    #expect(order.map { source.value(in: $0) } == ["c", "b"])
  }
}
