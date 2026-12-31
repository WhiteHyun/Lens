import Foundation
import ProxyEngine
import Testing
@testable import LensFoundation

struct CurlCommandParserTests {
  private func parse(_ command: String) throws -> CurlCommandParser.Request {
    try CurlCommandParser.parse(command)
  }

  private func header(_ name: String, in request: CurlCommandParser.Request) -> String? {
    request.headers.first { $0.name.lowercased() == name.lowercased() }?.value
  }

  private func bodyString(_ request: CurlCommandParser.Request) -> String? {
    request.body.map { String(decoding: $0, as: UTF8.self) }
  }

  @Test
  func `detects curl commands ignoring surrounding whitespace`() {
    #expect(CurlCommandParser.looksLikeCurl("  curl https://example.com\n"))
    #expect(CurlCommandParser.looksLikeCurl("curl\t'https://example.com'"))
    #expect(!CurlCommandParser.looksLikeCurl("https://example.com/curl"))
    #expect(!CurlCommandParser.looksLikeCurl("curlew"))
  }

  @Test
  func `bare url defaults to GET without body`() throws {
    let request = try parse("curl https://example.com/api?q=1")
    #expect(request.method == "GET")
    #expect(request.url == "https://example.com/api?q=1")
    #expect(request.headers.isEmpty)
    #expect(request.body == nil)
    #expect(request.ignoredOptions.isEmpty)
  }

  @Test
  func `url without scheme defaults to http like curl`() throws {
    #expect(try parse("curl example.com/path").url == "http://example.com/path")
  }

  @Test
  func `url option is accepted`() throws {
    #expect(try parse("curl --url 'https://example.com/a'").url == "https://example.com/a")
  }

  @Test
  func `explicit method wins and attached short values parse`() throws {
    #expect(try parse("curl -X DELETE https://example.com/1").method == "DELETE")
    #expect(try parse("curl -XPATCH https://example.com/1").method == "PATCH")
    #expect(try parse("curl --request PUT https://example.com/1 -d x").method == "PUT")
  }

  @Test
  func `head flag uses HEAD`() throws {
    #expect(try parse("curl -I https://example.com").method == "HEAD")
  }

  @Test
  func `headers keep order and allow colons in values`() throws {
    let request = try parse("curl https://e.com -H 'Accept: */*' -H 'X-Time: 12:30:00' --header \"X-Id:7\"")
    #expect(request.headers == [
      .init(name: "Accept", value: "*/*"),
      .init(name: "X-Time", value: "12:30:00"),
      .init(name: "X-Id", value: "7"),
    ])
  }

  @Test
  func `semicolon header form sends an empty value`() throws {
    #expect(try parse("curl https://e.com -H 'X-Empty;'").headers == [.init(name: "X-Empty", value: "")])
  }

  @Test
  func `data implies POST and form content type`() throws {
    let request = try parse("curl https://e.com -d 'a=1' -d 'b=2'")
    #expect(request.method == "POST")
    #expect(bodyString(request) == "a=1&b=2")
    #expect(header("Content-Type", in: request) == "application/x-www-form-urlencoded")
  }

  @Test
  func `explicit content type is not overridden`() throws {
    let request = try parse("curl https://e.com -H 'Content-Type: application/json' --data-raw '{\"a\":1}'")
    #expect(bodyString(request) == "{\"a\":1}")
    #expect(request.headers.count(where: { $0.name.lowercased() == "content-type" }) == 1)
    #expect(header("content-type", in: request) == "application/json")
  }

  @Test
  func `data raw keeps a leading at sign`() throws {
    #expect(try bodyString(parse("curl https://e.com --data-raw '@handle'")) == "@handle")
  }

  @Test
  func `data urlencode escapes the content part`() throws {
    let request = try parse("curl https://e.com --data-urlencode 'q=hello world&more' --data-urlencode '=a/b'")
    #expect(bodyString(request) == "q=hello%20world%26more&a%2Fb")
  }

  @Test
  func `json option sets body and json headers`() throws {
    let request = try parse("curl https://e.com --json '{\"a\":1}'")
    #expect(request.method == "POST")
    #expect(bodyString(request) == "{\"a\":1}")
    #expect(header("Content-Type", in: request) == "application/json")
    #expect(header("Accept", in: request) == "application/json")
  }

  @Test
  func `get flag moves data into the query`() throws {
    let request = try parse("curl -G https://e.com/s?x=1 -d q=lens -d n=2")
    #expect(request.method == "GET")
    #expect(request.url == "https://e.com/s?x=1&q=lens&n=2")
    #expect(request.body == nil)
    #expect(header("Content-Type", in: request) == nil)
  }

  @Test
  func `user option becomes basic authorization`() throws {
    let request = try parse("curl -u alice:s3cret https://e.com")
    #expect(header("Authorization", in: request) == "Basic YWxpY2U6czNjcmV0")
  }

  @Test
  func `explicit authorization header wins over user option`() throws {
    let request = try parse("curl -u a:b -H 'Authorization: Bearer t' https://e.com")
    #expect(request.headers == [.init(name: "Authorization", value: "Bearer t")])
  }

  @Test
  func `cookie user agent referer range and bearer map to headers`() throws {
    let request = try parse(
      "curl https://e.com -b 'a=1' --cookie 'b=2' -A 'Lens/1' -e https://ref.example -r 0-99 --oauth2-bearer tok"
    )
    #expect(header("Cookie", in: request) == "a=1; b=2")
    #expect(header("User-Agent", in: request) == "Lens/1")
    #expect(header("Referer", in: request) == "https://ref.example")
    #expect(header("Range", in: request) == "bytes=0-99")
    #expect(header("Authorization", in: request) == "Bearer tok")
  }

  @Test
  func `compressed adds accept encoding unless present`() throws {
    #expect(try header("Accept-Encoding", in: parse("curl https://e.com --compressed")) == "gzip, deflate, br")
    let explicit = try parse("curl https://e.com -H 'Accept-Encoding: gzip' --compressed")
    #expect(explicit.headers == [.init(name: "Accept-Encoding", value: "gzip")])
  }

  @Test
  func `client only options are ignored and reported once`() throws {
    let request = try parse("curl -sSL -k --max-time 10 -o out.json -L https://e.com -v")
    #expect(request.url == "https://e.com")
    #expect(request.ignoredOptions == ["-s", "-S", "-L", "-k", "--max-time", "-o", "-v"])
  }

  @Test
  func `unknown options are ignored rather than mistaken for the url`() throws {
    let request = try parse("curl --some-new-flag https://e.com")
    #expect(request.url == "https://e.com")
    #expect(request.ignoredOptions == ["--some-new-flag"])
  }

  @Test
  func `file and multipart inputs are rejected`() {
    #expect(throws: CurlCommandParser.ParseError.unsupportedOption("-F")) {
      try parse("curl https://e.com -F 'file=@a.png'")
    }
    #expect(throws: CurlCommandParser.ParseError.unsupportedOption("--data-binary @file")) {
      try parse("curl https://e.com --data-binary @body.bin")
    }
    #expect(throws: CurlCommandParser.ParseError.unsupportedOption("-d @file")) {
      try parse("curl https://e.com -d @body.json")
    }
    #expect(throws: CurlCommandParser.ParseError.unsupportedOption("-b file")) {
      try parse("curl https://e.com -b cookies.txt")
    }
    #expect(throws: CurlCommandParser.ParseError.unsupportedOption("-T")) {
      try parse("curl -T a.txt https://e.com")
    }
  }

  @Test
  func `malformed commands report why`() {
    #expect(throws: CurlCommandParser.ParseError.notCurl) { try parse("wget https://e.com") }
    #expect(throws: CurlCommandParser.ParseError.missingURL) { try parse("curl -H 'A: b'") }
    #expect(throws: CurlCommandParser.ParseError.missingValue("-H")) { try parse("curl https://e.com -H") }
    #expect(throws: CurlCommandParser.ParseError.unterminatedQuote) { try parse("curl 'https://e.com") }
  }

  @Test
  func `double quotes honor backslash escapes`() throws {
    let request = try parse(#"curl https://e.com -d "{\"a\":\"\$x \\ y\"}""#)
    #expect(bodyString(request) == #"{"a":"$x \ y"}"#)
  }

  @Test
  func `ansi c quoting decodes escapes and unicode`() throws {
    let request = try parse(#"curl https://e.com --data-raw $'{"note":"it\'s\\né\x21"}\n'"#)
    #expect(bodyString(request) == "{\"note\":\"it's\\né!\"}\n")
  }

  @Test
  func `adjacent quoted segments join into one word`() throws {
    #expect(try parse(#"curl 'https://e.com/'"a b"'?x'"#).url == "https://e.com/a b?x")
  }

  @Test
  func `line continuations and comments are skipped`() throws {
    let request = try parse("curl -X 'PUT' 'https://e.com' \\\r\n  -H 'A: 1' \\\n  -d x # trailing note")
    #expect(request.method == "PUT")
    #expect(request.headers.first == .init(name: "A", value: "1"))
    #expect(bodyString(request) == "x")
  }

  @Test
  func `lens binary body placeholder is rejected as stdin input`() {
    let command = CurlCommandBuilder.command(method: "PUT", url: "https://e.com", headers: [], body: Data([0xFF, 0xFE]))
    #expect(throws: CurlCommandParser.ParseError.unsupportedOption("--data-binary @file")) { try parse(command) }
  }

  @Test
  func `continuations flattened into one line still parse`() throws {
    let request = try parse(#"curl \  'https://e.com' \  -H 'A: 1' \  -d x"#)
    #expect(request.url == "https://e.com")
    #expect(request.headers.first == .init(name: "A", value: "1"))
    #expect(bodyString(request) == "x")
  }

  @Test
  func `chrome copy as curl bash`() throws {
    let command = #"""
      curl 'https://api.example.com/v1/items?page=2' \
        -H 'accept: application/json, text/plain, */*' \
        -H 'accept-language: ko-KR,ko;q=0.9,en-US;q=0.8' \
        -H 'authorization: Bearer abc.def' \
        -H 'content-type: application/json' \
        -b 'sid=123; theme=dark' \
        -H 'origin: https://app.example.com' \
        -H 'priority: u=1, i' \
        -H 'sec-ch-ua: "Chromium";v="130", "Google Chrome";v="130"' \
        -H 'user-agent: Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)' \
        --data-raw $'{"name":"Lens\'s","tags":["a","b"]}'
      """#
    let request = try parse(command)
    #expect(request.method == "POST")
    #expect(request.url == "https://api.example.com/v1/items?page=2")
    #expect(header("sec-ch-ua", in: request) == #""Chromium";v="130", "Google Chrome";v="130""#)
    #expect(header("Cookie", in: request) == "sid=123; theme=dark")
    #expect(header("content-type", in: request) == "application/json")
    #expect(bodyString(request) == #"{"name":"Lens's","tags":["a","b"]}"#)
    #expect(request.headers.count == 9)
    #expect(request.ignoredOptions.isEmpty)
  }

  @Test
  func `firefox copy as curl`() throws {
    let command = """
      curl 'https://e.com/graphql' --compressed -X POST -H 'User-Agent: Mozilla/5.0' \
      -H 'Accept: */*' -H 'Content-Type: application/json' --data-raw '{"query":"{ me { id } }"}'
      """
    let request = try parse(command)
    #expect(request.method == "POST")
    #expect(header("Accept-Encoding", in: request) == "gzip, deflate, br")
    #expect(bodyString(request) == #"{"query":"{ me { id } }"}"#)
  }

  @Test
  func `postman style snippet`() throws {
    let command = """
      curl --location --request POST 'https://e.com/login' \\
      --header 'Content-Type: application/x-www-form-urlencoded' \\
      --data-urlencode 'user=lens' \\
      --data-urlencode 'pass=a b'
      """
    let request = try parse(command)
    #expect(request.method == "POST")
    #expect(bodyString(request) == "user=lens&pass=a%20b")
    #expect(request.ignoredOptions == ["--location"])
  }

  @Test
  func `round trips lens copy as curl output`() throws {
    let command = CurlCommandBuilder.command(
      method: "POST",
      url: "https://e.com/it's",
      headers: [("Accept-Encoding", "gzip"), ("X-Quote", "a'b")],
      body: Data("{\"x\":\"y'z\"}".utf8),
    )
    let request = try parse(command)
    #expect(request.method == "POST")
    #expect(request.url == "https://e.com/it's")
    #expect(request.headers == [
      .init(name: "X-Quote", value: "a'b"),
      .init(name: "Accept-Encoding", value: "gzip, deflate, br"),
      .init(name: "Content-Type", value: "application/x-www-form-urlencoded"),
    ])
    #expect(bodyString(request) == "{\"x\":\"y'z\"}")
  }
}
