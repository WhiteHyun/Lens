import Foundation
import Testing
@testable import ProxyEngine

struct TrafficSearchTests {
  private static func subject(
    requestHeaders: [(String, String)] = [("Accept", "application/json"), ("Authorization", "Bearer abc123")],
    requestBody: String? = nil,
    responseHeaders: [(String, String)]? = [("Content-Type", "application/json"), ("Set-Cookie", "sid=1; Path=/")],
    responseBody: String? = #"{"error_code":"E42","message":"Not Found"}"#,
    values: [FilterProperty: String] = [:],
  ) -> TrafficSearchSubject {
    TrafficSearchSubject(
      requestHeaders: requestHeaders,
      requestBody: requestBody.map { Data($0.utf8) },
      responseHeaders: responseHeaders,
      responseBody: responseBody.map { Data($0.utf8) },
      values: values,
    )
  }

  private static func answer(_ query: String, _ subject: TrafficSearchSubject) -> TrafficSearchAnswer {
    let rules = FilterQueryLanguage.parse(query)
    precondition(rules.count == 1, "one rule a query")
    guard let condition = TrafficSearchCondition(rules[0]) else {
      preconditionFailure("\(query) is not a search condition")
    }
    return condition.answer(for: subject)
  }

  private static func matches(_ query: String, _ subject: TrafficSearchSubject) -> Bool {
    answer(query, subject) == .met
  }

  private static func runawayTransaction(_ letter: Character, method: String = "GET", status: Int = 200) -> HttpTransaction {
    let transaction = HttpTransaction(
      sequenceNumber: 1,
      method: method,
      url: URL(string: "https://api.example.com/items")!,
      host: "api.example.com",
      requestHeaders: [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
    )
    transaction.statusCode = status
    transaction.responseHeaders = [("Content-Type", "text/plain")]
    transaction.responseBody = Data((String(repeating: letter, count: 40) + "!").utf8)
    return transaction
  }

  @Test
  func `a header is its line, and is also matches the name alone`() {
    let subject = Self.subject()

    #expect(Self.matches(#"req-header~"authorization: bearer""#, subject))
    #expect(Self.matches("resp-header:set-cookie", subject))
    #expect(Self.matches(#"resp-header:"set-cookie: sid=1; path=/""#, subject))
    #expect(Self.matches("resp-header^content-type", subject))
    #expect(Self.matches("resp-header$path=/", subject))
    #expect(!Self.matches("req-header:set-cookie", subject))
    #expect(!Self.matches("resp-header~bearer", subject))
  }

  @Test
  func `a negative header operator means no line matches`() {
    let subject = Self.subject()

    #expect(!Self.matches("req-header!~authorization", subject))
    #expect(Self.matches("req-header!~x-trace", subject))
    #expect(Self.matches("resp-header!:content-encoding", subject))
    #expect(!Self.matches("resp-header!:set-cookie", subject))
    #expect(Self.matches(#"resp-header!=~"^x-""#, subject))
  }

  @Test
  func `header reads the request and the response`() {
    let subject = Self.subject()

    #expect(Self.matches("header~bearer", subject))
    #expect(Self.matches("header:set-cookie", subject))
    #expect(Self.matches("header!~x-trace", subject))
    #expect(!Self.matches("header!~bearer", subject))
  }

  @Test
  func `a transaction without a response has no response lines`() {
    let pending = Self.subject(responseHeaders: nil, responseBody: nil)

    #expect(!Self.matches("resp-header~content-type", pending))
    #expect(Self.matches("resp-header!~content-type", pending))
    #expect(Self.matches("resp-body!~error", pending))
  }

  @Test
  func `a response condition reads the modified response too`() {
    var subject = Self.subject()
    subject.modifiedResponseHeaders = [("Content-Type", "application/json"), ("X-Debug", "1")]
    subject.modifiedResponseBody = Data(#"{"patched":true}"#.utf8)

    #expect(Self.matches("resp-header:x-debug", subject))
    #expect(Self.matches("resp-body~patched", subject))
    #expect(Self.matches("resp-body~error_code", subject))
    #expect(!Self.matches("resp-body!~patched", subject))
    #expect(!Self.matches("resp-body!~error_code", subject))
    #expect(Self.matches("resp-body!~missing", subject))
  }

  @Test
  func `body operators read the decoded text and ignore case`() {
    let subject = Self.subject(requestBody: "name=Lens&mode=fast")

    #expect(Self.matches("resp-body~ERROR_CODE", subject))
    #expect(Self.matches("resp-body~\"not found\"", subject))
    #expect(Self.matches("resp-body^{\"error", subject))
    #expect(Self.matches("resp-body$found\"}", subject))
    #expect(Self.matches("req-body:name=lens&mode=fast", subject))
    #expect(!Self.matches("req-body~error_code", subject))
    #expect(Self.matches("body~error_code", subject))
    #expect(Self.matches("body~mode=fast", subject))
    #expect(Self.matches("body!~password", subject))
    #expect(!Self.matches("body!~mode=fast", subject))
  }

  @Test
  func `a compressed body is searched as its text`() throws {
    let text = #"{"items":["alpha","beta"],"token":"needle-in-deflate"}"#
    let compressed = try (Data(text.utf8) as NSData).compressed(using: .zlib) as Data
    let subject = TrafficSearchSubject(
      responseHeaders: [("Content-Type", "application/json"), ("Content-Encoding", "deflate")],
      responseBody: compressed,
    )

    #expect(Self.matches("resp-body~needle-in-deflate", subject))
    #expect(!Self.matches("resp-body~gamma", subject))
  }

  @Test
  func `a body in another charset is read in that charset`() throws {
    let eucKR = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
      CFStringEncoding(CFStringEncodings.EUC_KR.rawValue)
    ))
    let body = try #require("주문 번호: 1234".data(using: eucKR))
    let subject = TrafficSearchSubject(
      responseHeaders: [("Content-Type", "text/plain; charset=euc-kr")],
      responseBody: body,
    )

    #expect(Self.matches("resp-body~주문", subject))
    #expect(Self.matches(#"resp-body=~"번호:\\s*\\d+""#, subject))
    #expect(!Self.matches("resp-body~배송", subject))
  }

  @Test
  func `letters outside ASCII ignore case too`() {
    let subject = Self.subject(responseBody: "Größe: ÉCOLE Привет")

    #expect(Self.matches("resp-body~école", subject))
    #expect(Self.matches("resp-body~привет", subject))
    #expect(Self.matches("resp-body^GRÖSSE", subject))
    #expect(Self.matches("resp-body$ПРИВЕТ", subject))
    #expect(Self.matches("resp-body:\"größe: école привет\"", subject))
    #expect(!Self.matches("resp-body~straße", subject))
  }

  @Test
  func `images, binary, multipart and undecodable bodies have no text`() {
    let bytes = Data("needle".utf8)
    let noText: [[(String, String)]] = [
      [("Content-Type", "image/png")],
      [("Content-Type", "application/octet-stream")],
      [("Content-Type", "multipart/form-data; boundary=x")],
      [("Content-Type", "text/plain"), ("Content-Encoding", "gzip")],
    ]
    for headers in noText {
      let subject = TrafficSearchSubject(responseHeaders: headers, responseBody: bytes)
      #expect(!Self.matches("resp-body~needle", subject), "\(headers)")
      #expect(Self.matches("resp-body!~needle", subject), "\(headers)")
    }
  }

  @Test
  func `a body without a content type is text when its bytes look like text`() {
    let text = TrafficSearchSubject(responseHeaders: [], responseBody: Data("plain needle".utf8))
    let binary = TrafficSearchSubject(
      responseHeaders: [],
      responseBody: Data([0, 1, 2, 3, 0, 0, 7, 8]) + Data("needle".utf8),
    )

    #expect(Self.matches("resp-body~needle", text))
    #expect(!Self.matches("resp-body~needle", binary))
  }

  @Test
  func `a body that decodes past the limit is not searched`() throws {
    let text = String(repeating: "a", count: 64 * 1024) + "needle"
    let compressed = try (Data(text.utf8) as NSData).compressed(using: .zlib) as Data

    let withinLimit = HTTPBodyDecoder.searchableData(
      bodyData: compressed,
      contentTypeHeader: "text/plain",
      contentEncodingHeader: "deflate",
      maxDecodedSize: 128 * 1024,
    )
    let pastLimit = HTTPBodyDecoder.searchableData(
      bodyData: compressed,
      contentTypeHeader: "text/plain",
      contentEncodingHeader: "deflate",
      maxDecodedSize: 32 * 1024,
    )

    #expect(withinLimit?.count == text.utf8.count)
    #expect(pastLimit == nil)
  }

  @Test
  func `a regular expression ignores case unless the pattern says otherwise`() {
    let subject = Self.subject()

    #expect(Self.matches(#"resp-body=~"\"ERROR_CODE\":\\s*\"e\\d+\"""#, subject))
    #expect(!Self.matches(#"resp-body=~"(?-i)\"ERROR_CODE\"""#, subject))
    #expect(Self.matches(#"resp-body!=~"\\d{5}""#, subject))
    #expect(!Self.matches(#"resp-body!=~"\\d{2}""#, subject))
  }

  @Test
  func `a pattern that does not compile matches nothing, negated or not`() {
    let subject = Self.subject()

    #expect(!Self.matches("resp-body=~(", subject))
    #expect(!Self.matches("resp-body!=~(", subject))
    #expect(!Self.matches("resp-header!=~[", subject))
  }

  @Test
  func `a pattern that backtracks without end has no answer within the time limit`() throws {
    let text = String(repeating: "a", count: 40) + "!"
    let pattern = try FilterPattern(NSRegularExpression(pattern: "(a+)+$"))
    let clock = ContinuousClock()

    let elapsed = clock.measure {
      #expect(pattern.matches(text) == nil)
    }

    #expect(elapsed < .seconds(2))
  }

  @Test
  func `a pattern that keeps running out of time is given up`() throws {
    let runaway = String(repeating: "a", count: 40) + "!"
    let pattern = try FilterPattern(NSRegularExpression(pattern: "(a+)+$"), window: .seconds(600))
    let clock = ContinuousClock()

    for _ in 0 ..< FilterPattern.runawayLimit {
      #expect(pattern.matches("aaa") == true)
      #expect(pattern.matches(runaway) == nil)
    }
    let elapsed = clock.measure {
      for _ in 0 ..< 200 {
        #expect(pattern.matches(runaway) == nil)
      }
    }
    #expect(elapsed < .milliseconds(20))
    #expect(pattern.matches("aaa") == nil)
  }

  @Test
  func `a given-up pattern is tried again when its window ends`() async throws {
    let runaway = String(repeating: "a", count: 40) + "!"
    let pattern = try FilterPattern(NSRegularExpression(pattern: "(a+)+$"), window: .milliseconds(300))

    for _ in 0 ..< FilterPattern.runawayLimit {
      #expect(pattern.matches(runaway) == nil)
    }

    try await Task.sleep(for: .milliseconds(400))
    #expect(pattern.matches("aaa") == true)
  }

  @Test
  func `comparisons that run out of time in different windows are not added up`() async throws {
    let runaway = String(repeating: "a", count: 40) + "!"
    let pattern = try FilterPattern(NSRegularExpression(pattern: "(a+)+$"), window: .milliseconds(100))

    for _ in 0 ..< FilterPattern.runawayLimit + 1 {
      #expect(pattern.matches(runaway) == nil)
      try await Task.sleep(for: .milliseconds(150))
    }

    #expect(pattern.matches("aaa") == true)
  }

  @Test
  func `the clock is read on every report only while reports are far apart`() {
    #expect(FilterPattern.reportsUntilNextCheck(after: .milliseconds(5), for: 1) == 1)
    #expect(FilterPattern.reportsUntilNextCheck(after: .milliseconds(10), for: 16) == 1)
    #expect(FilterPattern.reportsUntilNextCheck(after: .nanoseconds(200), for: 1) == 16)
    #expect(FilterPattern.reportsUntilNextCheck(after: .microseconds(2), for: 16) == 16)
  }

  @Test
  func `a comparison that did not finish meets neither a pattern nor its negative`() {
    let runaway = String(repeating: "b", count: 40) + "!"
    let subject = Self.subject(
      requestHeaders: [("X-Trace", runaway)],
      responseHeaders: [("Content-Type", "text/plain")],
      responseBody: runaway,
    )

    #expect(!Self.matches("resp-body=~(b+)+$", subject))
    #expect(Self.answer("resp-body!=~(b+)+$", subject) == .unfinished)
    #expect(Self.answer("req-header!=~(b+)+$", subject) == .unfinished)
    #expect(Self.answer("resp-body=~(b+)+$", subject) == .unfinished)
  }

  @Test
  func `one header line that matches answers for the lines that did not finish`() {
    let runaway = String(repeating: "c", count: 40) + "!"
    let subject = Self.subject(requestHeaders: [("X-Trace", runaway), ("X-Short", "ccc")])

    #expect(Self.answer("req-header=~(c+)+$", subject) == .met)
    #expect(Self.answer("req-header!=~(c+)+$", subject) == .notMet)
  }

  @Test
  func `answers join as and and or, and an unfinished one stays only where it could tip the result`() {
    let answers: [TrafficSearchAnswer] = [.met, .notMet, .unfinished]
    let and: [[TrafficSearchAnswer]] = [
      [.met, .notMet, .unfinished],
      [.notMet, .notMet, .notMet],
      [.unfinished, .notMet, .unfinished],
    ]
    let or: [[TrafficSearchAnswer]] = [
      [.met, .met, .met],
      [.met, .notMet, .unfinished],
      [.met, .unfinished, .unfinished],
    ]

    for (row, lhs) in answers.enumerated() {
      for (column, rhs) in answers.enumerated() {
        #expect(lhs.and(rhs) == and[row][column], "\(lhs) and \(rhs)")
        #expect(lhs.or(rhs) == or[row][column], "\(lhs) or \(rhs)")
      }
    }
  }

  @Test
  func `rules that read a comparison that did not finish leave the row unfinished only where it could be kept`() {
    let get = Self.runawayTransaction("d")
    let post = Self.runawayTransaction("e", method: "POST", status: 500)

    #expect(FilterQueryLanguage.parse("resp-body=~(d+)+$ method:GET").answer(for: get) == .unfinished)
    #expect(FilterQueryLanguage.parse("status>=500 resp-body=~(d+)+$").answer(for: get) == .notMet)
    #expect(FilterQueryLanguage.parse("resp-body=~(d+)+$ OR method:GET").answer(for: get) == .met)
    #expect(FilterQueryLanguage.parse("resp-body!=~(e+)+$ OR method:GET").answer(for: post) == .unfinished)
    #expect(!FilterQueryLanguage.parse("resp-body!=~(e+)+$ status>=500").matches(post))
    #expect(FilterQueryLanguage.parse("resp-body!=~(e+)+$ status>=500").answer(for: post) == .unfinished)
  }

  @Test
  func `the filter is unfinished only where the answers it was given could tip it`() throws {
    let row = try HttpTransaction(
      sequenceNumber: 1,
      method: "GET",
      url: #require(URL(string: "https://api.example.com/items")),
      host: "api.example.com",
      requestHeaders: [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
    )
    row.statusCode = 200
    let unfinished: (TrafficSearchCondition) -> TrafficSearchAnswer? = { _ in .unfinished }
    let waiting: (TrafficSearchCondition) -> TrafficSearchAnswer? = { _ in nil }

    #expect(TrafficFilter(rules: FilterQueryLanguage.parse("resp-body=~x+ method:GET")).answer(
      for: row,
      searchMatch: unfinished,
    ) == .unfinished)
    #expect(TrafficFilter(scope: .errors, rules: FilterQueryLanguage.parse("resp-body=~x+")).answer(
      for: row,
      searchMatch: unfinished,
    ) == .notMet)
    #expect(TrafficFilter(searchText: "items", rules: FilterQueryLanguage.parse("resp-body!=~x+")).answer(
      for: row,
      searchMatch: unfinished,
    ) == .unfinished)
    #expect(TrafficFilter(rules: FilterQueryLanguage.parse("resp-body=~x+")).answer(
      for: row,
      searchMatch: waiting,
    ) == .notMet)
    #expect(TrafficFilter(rules: FilterQueryLanguage.parse("method:GET")).answer(for: row, searchMatch: waiting) == .met)
  }

  @Test
  func `a longer text gets a longer time limit`() {
    #expect(FilterPattern.timeLimit(forLength: 200) < .milliseconds(21))
    #expect(FilterPattern.timeLimit(forLength: 1_000_000) == .milliseconds(120))
    #expect(FilterPattern.timeLimit(forLength: 32_000_000) > .seconds(3))
  }

  @Test
  func `a regular expression on any other property reads its value`() throws {
    let transaction = try HttpTransaction(
      sequenceNumber: 1,
      method: "GET",
      url: #require(URL(string: "https://api.example.com/v2/users/42")),
      host: "api.example.com",
      requestHeaders: [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
    )
    transaction.statusCode = 404

    #expect(FilterQueryLanguage.parse(#"url=~/v[0-9]+/users/\d+$"#).matches(transaction))
    #expect(FilterQueryLanguage.parse("host!=~^cdn").matches(transaction))
    #expect(FilterQueryLanguage.parse(#"status=~"^(4|5)""#).matches(transaction))
    #expect(!FilterQueryLanguage.parse("path=~^/v1/").matches(transaction))
    #expect(!FilterQueryLanguage.parse("path!=~(").matches(transaction))
    #expect(FilterQueryLanguage.parse(#"url=~/users/\d+$ method:GET host=~^api\."#).matches(transaction))
  }

  @Test
  func `a subject carries the values its regular expressions are on`() throws {
    let transaction = try HttpTransaction(
      sequenceNumber: 1,
      method: "GET",
      url: #require(URL(string: "https://api.example.com/v2/users/42")),
      host: "api.example.com",
      requestHeaders: [("Accept", "*/*")],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
    )
    transaction.statusCode = 404
    let conditions = FilterQueryLanguage.parse(#"url=~/users/ status!=~^2 resp-body~error method:GET"#).searchConditions

    let subject = transaction.searchSubject(for: conditions)

    #expect(subject.values == [.url: "https://api.example.com/v2/users/42", .status: "404"])
    #expect(subject.requestHeaders.map(\.0) == ["Accept"])
    #expect(conditions.map { $0.answer(for: subject) } == [.met, .met, .notMet])
  }

  @Test
  func `a rule reads the transaction when no answers are given`() throws {
    let transaction = try HttpTransaction(
      sequenceNumber: 1,
      method: "POST",
      url: #require(URL(string: "https://api.example.com/login")),
      host: "api.example.com",
      requestHeaders: [("Content-Type", "application/json")],
      requestBody: Data(#"{"user":"lens"}"#.utf8),
      requestSize: 15,
      isHTTPS: true,
    )
    transaction.responseHeaders = [("Content-Type", "application/json")]
    transaction.responseBody = Data(#"{"token":"t-1"}"#.utf8)

    #expect(FilterQueryLanguage.parse("req-body~lens resp-body~token").matches(transaction))
    #expect(!FilterQueryLanguage.parse("req-body~lens resp-body~missing").matches(transaction))
    #expect(TrafficFilter(rules: FilterQueryLanguage.parse("header~application/json")).matches(transaction))
  }

  @Test
  func `given answers replace reading, and a missing answer does not match`() throws {
    let row = try HttpTransaction(
      sequenceNumber: 1,
      method: "GET",
      url: #require(URL(string: "https://api.example.com/items")),
      host: "api.example.com",
      requestHeaders: [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
    )
    let rules = FilterQueryLanguage.parse("resp-body~needle OR resp-body!~other")
    let conditions = rules.searchConditions
    #expect(conditions.count == 2)

    let answered: (TrafficSearchCondition) -> TrafficSearchAnswer? = { TrafficSearchAnswer($0 == conditions[0]) }
    let unanswered: (TrafficSearchCondition) -> TrafficSearchAnswer? = { _ in nil }

    #expect(rules.matches(row, searchMatch: answered))
    #expect(!rules.matches(row, searchMatch: unanswered))
    #expect(!TrafficFilter(rules: rules).matches(row, searchMatch: unanswered))

    let pattern = FilterQueryLanguage.parse("url=~/items$ method:GET")
    #expect(pattern.matches(row))
    #expect(!pattern.matches(row, searchMatch: unanswered))
    #expect(pattern.matches(row, searchMatch: { _ in .met }))
    #expect(!pattern.matches(row, searchMatch: { _ in .unfinished }))
  }

  @Test
  func `search conditions are the header, body and regular-expression rules, each once`() {
    let rules = FilterQueryLanguage.parse(
      "status>=400 resp-body~error OR header:x-id resp-body~error url=~/v2/ method:GET host!=~^cdn url~/v2/"
    )

    #expect(rules.searchConditions == [
      TrafficSearchCondition(property: .responseBody, operator: .contains, value: "error"),
      TrafficSearchCondition(property: .header, operator: .is, value: "x-id"),
      TrafficSearchCondition(property: .url, operator: .matchesRegex, value: "/v2/"),
      TrafficSearchCondition(property: .host, operator: .doesNotMatchRegex, value: "^cdn"),
    ])
  }

  @Test
  func `the batch answers every condition for every subject in order`() async {
    let subjects = (0 ..< 500).map { index in
      (
        id: UUID(),
        subject: Self.subject(
          requestHeaders: [("X-Index", "\(index)")],
          responseBody: index.isMultiple(of: 3) ? #"{"needle":\#(index)}"# : #"{"hay":\#(index)}"#,
          values: [.path: "/items/\(index)"],
        ),
      )
    }
    let conditions = [
      TrafficSearchCondition(property: .responseBody, operator: .contains, value: "needle"),
      TrafficSearchCondition(property: .requestHeader, operator: .is, value: "x-index: 7"),
      TrafficSearchCondition(property: .body, operator: .doesNotMatchRegex, value: "("),
      TrafficSearchCondition(property: .path, operator: .matchesRegex, value: #"/items/\d*5$"#),
    ]

    let matches = await TrafficSearch.evaluate(conditions, on: subjects)

    #expect(matches.map(\.id) == subjects.map(\.id))
    for (index, match) in matches.enumerated() {
      let expected = [index.isMultiple(of: 3), index == 7, false, index % 10 == 5].map(TrafficSearchAnswer.init)
      #expect(match.answers == expected)
    }
  }

  @Test
  func `the batch says which comparisons did not finish`() async {
    let runaway = String(repeating: "f", count: 40) + "!"
    let subjects = [
      (id: UUID(), subject: Self.subject(responseHeaders: [("Content-Type", "text/plain")], responseBody: runaway)),
      (id: UUID(), subject: Self.subject(responseHeaders: [("Content-Type", "text/plain")], responseBody: "fff")),
    ]
    let conditions = [
      TrafficSearchCondition(property: .responseBody, operator: .matchesRegex, value: "(f+)+$"),
      TrafficSearchCondition(property: .responseBody, operator: .contains, value: "f"),
    ]

    let matches = await TrafficSearch.evaluate(conditions, on: subjects)

    #expect(matches.map(\.answers) == [[.unfinished, .met], [.met, .met]])
  }

  @Test
  func `answers cross the wire as one small number each`() throws {
    let match = TrafficSearchMatch(id: UUID(), answers: [.notMet, .met, .unfinished])

    let data = try JSONEncoder().encode(match)

    #expect(String(decoding: data, as: UTF8.self).contains("[0,1,2]"))
    #expect(try JSONDecoder().decode(TrafficSearchMatch.self, from: data) == match)
  }

  @Test
  func `a cancelled batch leaves the rest out`() async {
    let subjects = (0 ..< 2000).map { _ in (id: UUID(), subject: Self.subject()) }
    let conditions = [TrafficSearchCondition(property: .responseBody, operator: .contains, value: "error")]

    let task = Task { await TrafficSearch.evaluate(conditions, on: subjects) }
    task.cancel()
    let matches = await task.value

    #expect(matches.count <= subjects.count)
    #expect(matches.allSatisfy { $0.answers == [.met] })
  }
}

struct TrafficSearchBenchmarkTests {
  @Test(.enabled(if: ProcessInfo.processInfo.environment["LENS_SEARCH_BENCHMARK"] == "1"), .serialized, arguments: [false, true])
  func `benchmark a search of ten thousand bodies`(_ isEscaped: Bool) async throws {
    let note = isEscaped ? #"\uc528\uc557\ud638\ub5a1"# : "lorem ipsum dolor sit amet"
    let rowCount = 10000
    var subjects = [(id: UUID, subject: TrafficSearchSubject)]()
    subjects.reserveCapacity(rowCount)
    for index in 0 ..< rowCount {
      let items = (0 ..< 220).map { #"{"id":\#(index * 1000 + $0),"name":"Item \#($0)","note":"\#(note)"}"# }
      let text = #"{"row":\#(index),"items":["# + items.joined(separator: ",") + "]"
        + (index.isMultiple(of: 97) ? #","marker":"needle-\#(index)""# : "") + "}"
      var headers = [("Content-Type", "application/json"), ("Cache-Control", "no-store"), ("X-Request-Id", "\(index)")]
      var body = Data(text.utf8)
      if index.isMultiple(of: 3) {
        body = try (body as NSData).compressed(using: .zlib) as Data
        headers.append(("Content-Encoding", "deflate"))
      }
      subjects.append((
        id: UUID(),
        subject: TrafficSearchSubject(
          requestHeaders: (0 ..< 14).map { ("X-Header-\($0)", "value-\($0)-\(index)") },
          responseHeaders: headers + (0 ..< 12).map { ("X-Extra-\($0)", "value \($0)") },
          responseBody: body,
        ),
      ))
    }
    let bytes = subjects.reduce(0) { $0 + ($1.subject.responseBody?.count ?? 0) }

    let cases: [(String, [TrafficSearchCondition])] = [
      ("body-contains", [TrafficSearchCondition(property: .responseBody, operator: .contains, value: "needle-")]),
      (
        "body-regex",
        [TrafficSearchCondition(property: .responseBody, operator: .matchesRegex, value: #""marker":\s*"needle-\d+""#)],
      ),
      ("body-contains-korean", [TrafficSearchCondition(property: .responseBody, operator: .contains, value: "호떡")]),
      ("header-contains", [TrafficSearchCondition(property: .header, operator: .contains, value: "x-request-id: 97")]),
    ]
    let clock = ContinuousClock()
    for (name, conditions) in cases {
      var samples = [Duration]()
      var matched = 0
      for _ in 0 ..< 5 {
        var result = [TrafficSearchMatch]()
        await samples.append(clock.measure { result = await TrafficSearch.evaluate(conditions, on: subjects) })
        matched = result.count { $0.answers == [.met] }
      }
      samples.sort()
      let milliseconds = samples.map { Double($0.components.attoseconds) / 1e15 + Double($0.components.seconds) * 1000 }
      FileHandle.standardError.write(Data(String(
        format: "TRAFFIC_SEARCH_BENCHMARK %@ rows=%d stored_mb=%.1f matched=%d p50_ms=%.1f max_ms=%.1f\n",
        (isEscaped ? "escaped/" : "plain/") + name,
        rowCount,
        Double(bytes) / 1_048_576,
        matched,
        milliseconds[2],
        milliseconds[4],
      ).utf8))
    }
  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["LENS_SEARCH_BENCHMARK"] == "1"))
  func `benchmark a regular expression on ten thousand rows`() async throws {
    let rows = try (0 ..< 10000).map { index in
      let host = "api\(index % 40).example.com"
      return try HttpTransaction(
        sequenceNumber: index,
        method: "GET",
        url: #require(URL(
          string: "https://\(host)/v2/users/\(index)/orders?page=\(index % 7)&sort=created&include=items,customer"
            + "&fields=id,total,currency,status&trace=\(String(index, radix: 16))"
        )),
        host: host,
        requestHeaders: [],
        requestBody: nil,
        requestSize: 0,
        isHTTPS: true,
      )
    }
    let cases = [
      ("row-url-contains", "url~/users/7"),
      ("row-url-regex", #"url=~/v[0-9]+/users/\d*7/orders"#),
      ("row-url-regex-negative", #"url!=~^https://api1\d?\."#),
      ("row-url-regex-sloppy", "url=~.*users.*zzz"),
    ]
    let clock = ContinuousClock()
    func milliseconds(_ samples: [Duration]) -> Double {
      let median = samples.sorted()[samples.count / 2]
      return Double(median.components.attoseconds) / 1e15 + Double(median.components.seconds) * 1000
    }
    for (name, query) in cases {
      let rules = FilterQueryLanguage.parse(query)
      let conditions = rules.searchConditions
      var mainActor = [Duration]()
      var collect = [Duration]()
      var evaluate = [Duration]()
      var matched = 0
      for _ in 0 ..< 5 {
        mainActor.append(clock.measure { matched = rows.count { rules.matches($0) } })
        guard !conditions.isEmpty else { continue }
        var subjects = [(id: UUID, subject: TrafficSearchSubject)]()
        collect.append(clock.measure { subjects = rows.map { (id: $0.id, subject: $0.searchSubject(for: conditions)) } })
        var result = [TrafficSearchMatch]()
        await evaluate.append(clock.measure { result = await TrafficSearch.evaluate(conditions, on: subjects) })
        #expect(result.count { $0.answers == [.met] } == matched)
      }
      FileHandle.standardError.write(Data(String(
        format: "TRAFFIC_SEARCH_BENCHMARK %@ rows=%d matched=%d main_actor_ms=%.1f collect_ms=%.1f evaluate_ms=%.1f\n",
        name,
        rows.count,
        matched,
        milliseconds(mainActor),
        collect.isEmpty ? 0 : milliseconds(collect),
        evaluate.isEmpty ? 0 : milliseconds(evaluate),
      ).utf8))
    }
  }
}
