import Testing
@testable import LensFoundation

struct PastedFieldsTests {
  private func pairs(_ fields: [PastedField]?) -> [String]? {
    fields?.map { "\($0.name)=\($0.value)" }
  }

  @Test
  func `headers copied from a browser fill a row each, without the request's first line`() {
    let text = """
      GET /v1/orders?page=2 HTTP/1.1
      Host: api.example.com
      Accept: application/json, text/plain, */*
      Referer: https://example.com/orders
      Authorization: Bearer {{token}}

      """
    #expect(PastedFields.headers(in: text) == [
      PastedField(name: "Host", value: "api.example.com"),
      PastedField(name: "Accept", value: "application/json, text/plain, */*"),
      PastedField(name: "Referer", value: "https://example.com/orders"),
      PastedField(name: "Authorization", value: "Bearer {{token}}"),
    ])
  }

  @Test
  func `the parts of an HTTP 2 request's first line are left out`() {
    let text = """
      :authority: api.example.com
      :method: GET
      :path: /v1/orders?page=2
      :scheme: https
      accept: */*
      x-empty:
      """
    #expect(pairs(PastedFields.headers(in: text)) == ["accept=*/*", "x-empty="])
    #expect(PastedFields.headers(in: ":method: GET\n:scheme: https") == nil)
  }

  @Test
  func `of what curl -v prints, the headers it sent are taken`() {
    let text = """
      * Connected to api.example.com (192.0.2.7) port 443
      * using HTTP/2
      > POST /login HTTP/2
      > Host: api.example.com
      > User-Agent: curl/8.7.1
      >\u{20}
      * Request completely sent off
      < HTTP/2 200
      < content-type: application/json
      <
      {"token": "a"}
      """
    #expect(pairs(PastedFields.headers(in: text)) == ["Host=api.example.com", "User-Agent=curl/8.7.1"])
    #expect(pairs(PastedFields.headers(in: "< HTTP/1.1 200 OK\n< Server: nginx\n< Vary: Origin\n<\n"))
      == ["Server=nginx", "Vary=Origin"])
  }

  @Test
  func `a first line without curl's mark is one of the headers too`() {
    let text = "Authorization: Bearer abc\n> Accept: */*\n> X-Tenant: a"
    #expect(pairs(PastedFields.headers(in: text)) == ["Authorization=Bearer abc", "Accept=*/*", "X-Tenant=a"])
    #expect(pairs(PastedFields.headers(in: "GET / HTTP/1.1\n> Host: a\n> Accept: */*")) == ["Host=a", "Accept=*/*"])
    #expect(PastedFields.headers(in: "earer abc\n> Accept: */*\n> X-Tenant: a") == nil)
    #expect(pairs(PastedFields.headers(in: "$ curl -v localhost:8080\n> GET / HTTP/1.1\n> Host: a\n> Accept: */*"))
      == ["Host=a", "Accept=*/*"])
  }

  @Test
  func `of the requests that curl -v prints, the last one's headers are taken`() {
    let toProxy = """
      > CONNECT api.example.com:443 HTTP/1.1
      > Host: api.example.com:443
      > User-Agent: curl/8.7.1
      > Proxy-Connection: Keep-Alive
      >\u{20}
      < HTTP/1.1 200 Connection Established
      <
      """
    let request = """
      * CONNECT tunnel established, response 200
      > GET /new HTTP/1.1
      > Host: api.example.com
      > User-Agent: curl/8.7.1
      > Accept: */*
      >\u{20}
      < HTTP/1.1 200 OK
      """
    let redirected = """
      > GET /old HTTP/1.1
      > Host: old.example.com
      > User-Agent: curl/8.7.1
      >\u{20}
      < HTTP/1.1 301 Moved Permanently
      < Location: https://api.example.com/new
      <
      """
    let sent = ["Host=api.example.com", "User-Agent=curl/8.7.1", "Accept=*/*"]
    #expect(pairs(PastedFields.headers(in: "\(toProxy)\n\(request)")) == sent)
    #expect(pairs(PastedFields.headers(in: "\(redirected)\n\(toProxy)\n\(request)")) == sent)
    #expect(pairs(PastedFields.headers(in: toProxy))
      == ["Host=api.example.com:443", "User-Agent=curl/8.7.1", "Proxy-Connection=Keep-Alive"])
  }

  @Test(arguments: ["\r\n", "\n", "\r"])
  func `any line end ends a line`(lineEnd: String) {
    let text = ["Accept: */*", "", "X-Tenant: a", ""].joined(separator: lineEnd)
    #expect(pairs(PastedFields.headers(in: text)) == ["Accept=*/*", "X-Tenant=a"])
  }

  @Test
  func `a name, a tab and a value is a row, and so is one line alone`() {
    #expect(pairs(PastedFields.headers(in: "Accept\t*/*\nX-Time\t12:30")) == ["Accept=*/*", "X-Time=12:30"])
    #expect(pairs(PastedFields.headers(in: "Accept\t*/*")) == ["Accept=*/*"])
    #expect(pairs(PastedFields.headers(in: "  Accept: */*  \n")) == ["Accept=*/*"])
    #expect(pairs(PastedFields.headers(in: "X-Column:\ta\tb")) == ["X-Column=a\tb"])
  }

  @Test
  func `in a list the space after the colon can be missing`() {
    #expect(pairs(PastedFields.headers(in: "Accept:*/*\nX-{{tenant}}:a")) == ["Accept=*/*", "X-{{tenant}}=a"])
  }

  @Test(arguments: [
    "",
    "\n\n",
    "Accept",
    "https://api.example.com/v1/orders",
    "https://api.example.com: 8080",
    "localhost:8080",
    "12:30",
    "urn:uuid:0",
    "Accept:",
    "Bearer abc.def",
    "Content Type: text/plain",
    #"{"name": "value"}"#,
    "GET /path HTTP/1.1",
    "Accept: */*\nand then some words\nX-Tenant: a",
    "Accept: */*\nhttps://example.com",
  ])
  func `any other text isn't a list`(text: String) {
    #expect(PastedFields.headers(in: text) == nil)
  }

  @Test
  func `a pasted log is no list of headers`() {
    let line = "level: info\n"
    #expect(PastedFields.headers(in: String(repeating: line, count: PastedFields.limit))?.count == PastedFields.limit)
    #expect(PastedFields.headers(in: String(repeating: line, count: PastedFields.limit + 1)) == nil)
  }

  @Test
  func `a query fills a row for each pair and keeps its spelling`() {
    #expect(PastedFields.parameters(in: "?q=a%20b&lang=ko&flag\n") == [
      PastedField(name: "q", value: "a b", component: "q=a%20b"),
      PastedField(name: "lang", value: "ko", component: "lang=ko"),
      PastedField(name: "flag", value: "", component: "flag"),
    ])
    #expect(pairs(PastedFields.parameters(in: "a=1")) == ["a=1"])
    #expect(pairs(PastedFields.parameters(in: "filter[name]=a=b&page={{page}}")) == ["filter[name]=a=b", "page={{page}}"])
  }

  @Test
  func `lines are parameters too, with what a query would call names in the value`() {
    #expect(pairs(PastedFields.parameters(in: "q: a b\nredirect: https://example.com/?a=1&b=2"))
      == ["q=a b", "redirect=https://example.com/?a=1&b=2"])
    #expect(pairs(PastedFields.parameters(in: "이름\t값")) == ["이름=값"])
  }

  @Test(arguments: [
    "https://example.com/search?a=1&b=2",
    "/search?a=1&b=2",
    "localhost:8080",
    "page",
    "R&D",
    "a sentence with a=b & more",
    "c29tZSB0b2tlbg==",
    "c29tZSB0b2tlbjE=",
  ])
  func `an address and other text stay one value in Params`(text: String) {
    #expect(PastedFields.parameters(in: text) == nil)
  }

  @Test
  func `a rule is a variable's name and where its value is`() {
    #expect(pairs(PastedFields.captures(in: "token: $.data.token\nuser_id\titems[0].id"))
      == ["token=$.data.token", "user_id=items[0].id"])
    #expect(PastedFields.captures(in: "$.data.token") == nil)
    #expect(PastedFields.captures(in: "my token: $.data.token") == nil)
  }
}
