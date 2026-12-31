import Foundation
import Testing
@testable import ProxyEngine

struct TrafficFilterTests {
  private func makeTransaction(
    method: String = "GET",
    urlString: String = "https://example.com/path",
    host: String = "example.com",
    statusCode: Int? = 200,
    isBreakpointed: Bool = false,
  ) -> HttpTransaction {
    let transaction = HttpTransaction(
      sequenceNumber: 1,
      method: method,
      url: URL(string: urlString)!,
      host: host,
      requestHeaders: [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
    )
    transaction.statusCode = statusCode
    transaction.isBreakpointed = isBreakpointed
    return transaction
  }

  @Test
  func `empty filter matches everything`() {
    let filter = TrafficFilter()
    let transaction = makeTransaction()
    #expect(filter.matches(transaction))
  }

  @Test
  func `empty filter matches transaction without status code`() {
    let filter = TrafficFilter()
    let transaction = makeTransaction(statusCode: nil)
    #expect(filter.matches(transaction))
  }

  @Test
  func `search text filters by URL case insensitive`() {
    let filter = TrafficFilter(searchText: "EXAMPLE")
    let transaction = makeTransaction(urlString: "https://example.com/test", host: "example.com")
    #expect(filter.matches(transaction))
  }

  @Test
  func `search text filters by host case insensitive`() {
    let filter = TrafficFilter(searchText: "EXAMPLE")
    let transaction = makeTransaction(urlString: "https://other.com/test", host: "example.com")
    #expect(filter.matches(transaction))
  }

  @Test
  func `search text rejects non matching`() {
    let filter = TrafficFilter(searchText: "notfound")
    let transaction = makeTransaction(urlString: "https://example.com/test", host: "example.com")
    #expect(!filter.matches(transaction))
  }

  @Test
  func `the search looks in the URL and host until another place is chosen`() {
    let filter = TrafficFilter(searchText: "token")
    #expect(filter.searchTarget == .urlAndHost)
    #expect(filter.searchRule == nil)
    #expect(filter.searchConditions.isEmpty)
  }

  @Test
  func `a search in headers or bodies is a condition the core answers`() throws {
    let headers = try #require(TrafficFilter(searchText: "Bearer", searchTarget: .headers).searchRule)
    #expect(headers.property == .header)
    #expect(headers.operator == .contains)
    #expect(headers.value == "Bearer")

    let bodies = TrafficFilter(searchText: "error_code", searchTarget: .bodies)
    #expect(bodies.searchConditions == [TrafficSearchCondition(
      property: .body,
      operator: .contains,
      value: "error_code",
    )])
  }

  @Test
  func `no search text is no condition, wherever it looks`() {
    #expect(TrafficFilter(searchTarget: .bodies).searchRule == nil)
    #expect(TrafficFilter(searchTarget: .headers).searchConditions.isEmpty)
  }

  @Test
  func `a search in bodies takes the core's answer and leaves the URL out`() {
    let filter = TrafficFilter(searchText: "example", searchTarget: .bodies)
    let transaction = makeTransaction(urlString: "https://example.com/test", host: "example.com")
    var asked = [TrafficSearchCondition]()

    #expect(!filter.matches(transaction, searchMatch: { asked.append($0); return .notMet }))
    #expect(asked == filter.searchConditions)
    #expect(filter.matches(transaction, searchMatch: { _ in .met }))
    #expect(!filter.matches(transaction, searchMatch: { _ in nil }))
  }

  @Test
  func `without the core's answers a search reads the transaction`() {
    let transaction = makeTransaction(urlString: "https://example.com/orders", host: "example.com")
    transaction.responseHeaders = [("Content-Type", "application/json")]
    transaction.responseBody = Data(#"{"error_code":"E42"}"#.utf8)

    #expect(TrafficFilter(searchText: "E42", searchTarget: .bodies).matches(transaction))
    #expect(!TrafficFilter(searchText: "orders", searchTarget: .bodies).matches(transaction))
    #expect(TrafficFilter(searchText: "content-type: application", searchTarget: .headers).matches(transaction))
  }

  @Test
  func `the search's condition comes first and isn't asked twice`() {
    let filter = TrafficFilter(
      searchText: "token",
      searchTarget: .bodies,
      rules: [
        FilterRule(property: .responseBody, operator: .contains, value: "error"),
        FilterRule(property: .body, operator: .contains, value: "token"),
      ],
    )
    #expect(filter.searchConditions == [
      TrafficSearchCondition(property: .body, operator: .contains, value: "token"),
      TrafficSearchCondition(property: .responseBody, operator: .contains, value: "error"),
    ])
  }

  @Test
  func `status code filter all matches any`() {
    let filter = TrafficFilter(statusCodeFilter: .all)
    #expect(filter.matches(makeTransaction(statusCode: 200)))
    #expect(filter.matches(makeTransaction(statusCode: 404)))
    #expect(filter.matches(makeTransaction(statusCode: 500)))
  }

  @Test
  func `status code filter success matches2xx`() {
    let filter = TrafficFilter(statusCodeFilter: .success)
    #expect(filter.matches(makeTransaction(statusCode: 200)))
    #expect(filter.matches(makeTransaction(statusCode: 201)))
    #expect(filter.matches(makeTransaction(statusCode: 299)))
    #expect(!filter.matches(makeTransaction(statusCode: 100)))
    #expect(!filter.matches(makeTransaction(statusCode: 301)))
    #expect(!filter.matches(makeTransaction(statusCode: 404)))
    #expect(!filter.matches(makeTransaction(statusCode: 500)))
  }

  @Test
  func `status code filter informational matches1xx`() {
    let filter = TrafficFilter(statusCodeFilter: .informational)
    #expect(filter.matches(makeTransaction(statusCode: 100)))
    #expect(filter.matches(makeTransaction(statusCode: 199)))
    #expect(!filter.matches(makeTransaction(statusCode: 200)))
    #expect(!filter.matches(makeTransaction(statusCode: 99)))
  }

  @Test
  func `status code filter redirection matches3xx`() {
    let filter = TrafficFilter(statusCodeFilter: .redirection)
    #expect(filter.matches(makeTransaction(statusCode: 301)))
    #expect(filter.matches(makeTransaction(statusCode: 399)))
    #expect(!filter.matches(makeTransaction(statusCode: 200)))
    #expect(!filter.matches(makeTransaction(statusCode: 400)))
  }

  @Test
  func `status code filter client error matches4xx`() {
    let filter = TrafficFilter(statusCodeFilter: .clientError)
    #expect(filter.matches(makeTransaction(statusCode: 400)))
    #expect(filter.matches(makeTransaction(statusCode: 404)))
    #expect(filter.matches(makeTransaction(statusCode: 499)))
    #expect(!filter.matches(makeTransaction(statusCode: 200)))
    #expect(!filter.matches(makeTransaction(statusCode: 500)))
  }

  @Test
  func `status code filter server error matches5xx`() {
    let filter = TrafficFilter(statusCodeFilter: .serverError)
    #expect(filter.matches(makeTransaction(statusCode: 500)))
    #expect(filter.matches(makeTransaction(statusCode: 503)))
    #expect(filter.matches(makeTransaction(statusCode: 599)))
    #expect(!filter.matches(makeTransaction(statusCode: 200)))
    #expect(!filter.matches(makeTransaction(statusCode: 404)))
  }

  @Test
  func `status code filter specific code matches exact`() {
    let filter = TrafficFilter(statusCodeFilter: .specificCode(418))
    #expect(filter.matches(makeTransaction(statusCode: 418)))
    #expect(!filter.matches(makeTransaction(statusCode: 200)))
    #expect(!filter.matches(makeTransaction(statusCode: 419)))
  }

  @Test
  func `transaction without status code with non all filter returns false`() {
    let filters: [TrafficFilter] = [
      TrafficFilter(statusCodeFilter: .success),
      TrafficFilter(statusCodeFilter: .clientError),
      TrafficFilter(statusCodeFilter: .serverError),
      TrafficFilter(statusCodeFilter: .specificCode(200)),
    ]
    let transaction = makeTransaction(statusCode: nil)
    for filter in filters {
      #expect(!filter.matches(transaction))
    }
  }

  @Test
  func `selected methods matches single method`() {
    let filter = TrafficFilter(selectedMethods: ["POST"])
    #expect(filter.matches(makeTransaction(method: "POST")))
    #expect(!filter.matches(makeTransaction(method: "GET")))
  }

  @Test
  func `selected methods empty matches any`() {
    let filter = TrafficFilter(selectedMethods: [])
    #expect(filter.matches(makeTransaction(method: "GET")))
    #expect(filter.matches(makeTransaction(method: "POST")))
    #expect(filter.matches(makeTransaction(method: "DELETE")))
  }

  @Test
  func `selected methods multiple methods matches all`() {
    let filter = TrafficFilter(selectedMethods: ["GET", "POST"])
    #expect(filter.matches(makeTransaction(method: "GET")))
    #expect(filter.matches(makeTransaction(method: "POST")))
    #expect(!filter.matches(makeTransaction(method: "DELETE")))
    #expect(!filter.matches(makeTransaction(method: "PUT")))
  }

  @Test
  func `host filter matches exact host`() {
    let filter = TrafficFilter(hostFilter: "api.example.com")
    #expect(filter.matches(makeTransaction(host: "api.example.com")))
    #expect(!filter.matches(makeTransaction(host: "other.com")))
  }

  @Test
  func `host filter nil matches any`() {
    let filter = TrafficFilter(hostFilter: nil)
    #expect(filter.matches(makeTransaction(host: "example.com")))
    #expect(filter.matches(makeTransaction(host: "other.com")))
  }

  @Test
  func `content type filter matches JSON`() {
    let filter = TrafficFilter(contentTypeFilter: .json)
    let transaction = makeTransaction()
    transaction.contentType = .json
    #expect(filter.matches(transaction))
  }

  @Test
  func `content type filter rejects non matching`() {
    let filter = TrafficFilter(contentTypeFilter: .json)
    let transaction = makeTransaction()
    transaction.contentType = .html
    #expect(!filter.matches(transaction))
  }

  @Test
  func `content type filter image matches any subtype`() {
    let filter = TrafficFilter(contentTypeFilter: .image(""))
    let transaction = makeTransaction()
    transaction.contentType = .image("png")
    #expect(filter.matches(transaction))
  }

  @Test
  func `content type filter nil matches any`() {
    let filter = TrafficFilter(contentTypeFilter: nil)
    let transaction = makeTransaction()
    transaction.contentType = .json
    #expect(filter.matches(transaction))
  }

  @Test
  func `show only breakpointed filters non breakpointed`() {
    let filter = TrafficFilter(showOnlyBreakpointed: true)
    #expect(!filter.matches(makeTransaction(isBreakpointed: false)))
    #expect(filter.matches(makeTransaction(isBreakpointed: true)))
  }

  @Test
  func `show only breakpointed false does not filter`() {
    let filter = TrafficFilter(showOnlyBreakpointed: false)
    #expect(filter.matches(makeTransaction(isBreakpointed: false)))
    #expect(filter.matches(makeTransaction(isBreakpointed: true)))
  }

  @Test(arguments: [AppliedRule.Kind.mapLocal, .rewrite])
  func `other applied rules do not satisfy the breakpoint filter`(kind: AppliedRule.Kind) {
    let filter = TrafficFilter(showOnlyBreakpointed: true)
    let transaction = makeTransaction()
    transaction.noteAppliedRule(
      AppliedRule(ruleID: UUID(), ruleName: "Other rule", kind: kind, phase: .response)
    )
    #expect(!filter.matches(transaction))
  }

  @Test
  func `combined search status method`() {
    let filter = TrafficFilter(
      searchText: "api",
      statusCodeFilter: .success,
      selectedMethods: ["POST"],
    )

    let matching = makeTransaction(
      method: "POST",
      urlString: "https://api.example.com/data",
      host: "api.example.com",
      statusCode: 200,
    )
    #expect(filter.matches(matching))

    let noURLMatch = makeTransaction(
      method: "POST",
      urlString: "https://other.com/data",
      host: "other.com",
      statusCode: 200,
    )
    #expect(!filter.matches(noURLMatch))

    let wrongStatus = makeTransaction(
      method: "POST",
      urlString: "https://api.example.com/data",
      host: "api.example.com",
      statusCode: 404,
    )
    #expect(!filter.matches(wrongStatus))

    let wrongMethod = makeTransaction(
      method: "GET",
      urlString: "https://api.example.com/data",
      host: "api.example.com",
      statusCode: 200,
    )
    #expect(!filter.matches(wrongMethod))
  }

  @Test
  func `combined host and breakpointed`() {
    let filter = TrafficFilter(
      hostFilter: "example.com",
      showOnlyBreakpointed: true,
    )

    #expect(filter.matches(makeTransaction(host: "example.com", isBreakpointed: true)))

    #expect(!filter.matches(makeTransaction(host: "example.com", isBreakpointed: false)))

    #expect(!filter.matches(makeTransaction(host: "other.com", isBreakpointed: true)))
  }

  @Test
  func `web socket transaction matches empty filter`() {
    let transaction = makeTransaction()
    transaction.isWebSocket = true
    let filter = TrafficFilter()
    #expect(filter.matches(transaction))
  }

  @Test
  func `web socket transaction matches selected method GET`() {
    let transaction = makeTransaction(method: "GET")
    transaction.isWebSocket = true
    let filter = TrafficFilter(selectedMethods: ["GET"])
    #expect(filter.matches(transaction))
  }

  @Test
  func `empty rules matches everything`() {
    let filter = TrafficFilter(rules: [])
    #expect(filter.matches(makeTransaction()))
  }

  @Test
  func `single rule matches`() {
    let rule = FilterRule(property: .method, operator: .is, value: "POST")
    let filter = TrafficFilter(rules: [rule])

    #expect(filter.matches(makeTransaction(method: "POST")))
    #expect(!filter.matches(makeTransaction(method: "GET")))
  }

  @Test
  func `multiple rules with AND logic`() {
    let rules = [
      FilterRule(property: .method, operator: .is, value: "POST"),
      FilterRule(property: .status, operator: .greaterThanOrEqual, value: "400"),
    ]
    let filter = TrafficFilter(rules: rules)

    #expect(filter.matches(makeTransaction(method: "POST", statusCode: 404)))

    #expect(!filter.matches(makeTransaction(method: "POST", statusCode: 200)))

    #expect(!filter.matches(makeTransaction(method: "GET", statusCode: 404)))

    #expect(!filter.matches(makeTransaction(method: "GET", statusCode: 200)))
  }

  @Test
  func `rules work with selected methods`() {
    let rules = [
      FilterRule(property: .status, operator: .greaterThanOrEqual, value: "400")
    ]
    let filter = TrafficFilter(
      searchText: "api",
      selectedMethods: ["POST"],
      rules: rules,
    )

    let matching = makeTransaction(
      method: "POST",
      urlString: "https://api.example.com/data",
      host: "api.example.com",
      statusCode: 404,
    )
    #expect(filter.matches(matching))

    let noSearch = makeTransaction(
      method: "POST",
      urlString: "https://other.com/data",
      host: "other.com",
      statusCode: 404,
    )
    #expect(!filter.matches(noSearch))

    let noMethod = makeTransaction(
      method: "GET",
      urlString: "https://api.example.com/data",
      host: "api.example.com",
      statusCode: 404,
    )
    #expect(!filter.matches(noMethod))

    let noRule = makeTransaction(
      method: "POST",
      urlString: "https://api.example.com/data",
      host: "api.example.com",
      statusCode: 200,
    )
    #expect(!filter.matches(noRule))
  }

  @Test
  func `complex rule combination`() {
    let rules = [
      FilterRule(property: .host, operator: .contains, value: "api"),
      FilterRule(property: .status, operator: .greaterThanOrEqual, value: "200"),
      FilterRule(property: .status, operator: .lessThan, value: "300"),
    ]
    let filter = TrafficFilter(rules: rules)

    #expect(filter.matches(makeTransaction(
      urlString: "https://api.example.com/data",
      host: "api.example.com",
      statusCode: 200,
    )))

    #expect(!filter.matches(makeTransaction(
      urlString: "https://example.com/data",
      host: "example.com",
      statusCode: 200,
    )))

    #expect(!filter.matches(makeTransaction(
      urlString: "https://api.example.com/data",
      host: "api.example.com",
      statusCode: 404,
    )))
  }

  @Test
  func `rule with boolean operator`() {
    let rule = FilterRule(property: .isHTTPS, operator: .isTrue, value: "")
    let filter = TrafficFilter(rules: [rule])

    let httpsTransaction = makeTransaction(urlString: "https://example.com/test")
    #expect(filter.matches(httpsTransaction))
  }

  @Test
  func `removing middle condition preserves following AND`() {
    let first = FilterRule(property: .method, operator: .is, value: "GET", combinator: .or)
    let middle = FilterRule(property: .method, operator: .is, value: "POST", combinator: .and)
    let last = FilterRule(property: .status, operator: .is, value: "500")
    var filter = TrafficFilter(rules: [first, middle, last])

    filter.removeRule(id: middle.id)

    #expect(filter.matches(makeTransaction(method: "GET", statusCode: 500)))
    #expect(!filter.matches(makeTransaction(method: "GET", statusCode: 200)))
    #expect(!filter.matches(makeTransaction(method: "POST", statusCode: 500)))
  }

  @Test
  func `removing middle condition preserves following OR`() {
    let first = FilterRule(property: .method, operator: .is, value: "GET", combinator: .and)
    let middle = FilterRule(property: .host, operator: .contains, value: "api", combinator: .or)
    let last = FilterRule(property: .status, operator: .is, value: "500")
    var filter = TrafficFilter(rules: [first, middle, last])

    filter.removeRule(id: middle.id)

    #expect(filter.matches(makeTransaction(method: "GET", statusCode: 200)))
    #expect(filter.matches(makeTransaction(method: "POST", statusCode: 500)))
    #expect(!filter.matches(makeTransaction(method: "POST", statusCode: 200)))
  }

  @Test
  func `removing first condition preserves remaining expression`() {
    let first = FilterRule(property: .method, operator: .is, value: "GET", combinator: .or)
    let middle = FilterRule(property: .method, operator: .is, value: "POST", combinator: .and)
    let last = FilterRule(property: .status, operator: .is, value: "500")
    var filter = TrafficFilter(rules: [first, middle, last])

    filter.removeRule(id: first.id)

    #expect(filter.matches(makeTransaction(method: "POST", statusCode: 500)))
    #expect(!filter.matches(makeTransaction(method: "POST", statusCode: 200)))
    #expect(!filter.matches(makeTransaction(method: "GET", statusCode: 500)))
  }

  @Test
  func `removing last condition preserves preceding expression`() {
    let first = FilterRule(property: .method, operator: .is, value: "GET", combinator: .or)
    let middle = FilterRule(property: .method, operator: .is, value: "POST", combinator: .and)
    let last = FilterRule(property: .status, operator: .is, value: "500")
    var filter = TrafficFilter(rules: [first, middle, last])

    filter.removeRule(id: last.id)

    #expect(filter.matches(makeTransaction(method: "GET", statusCode: 200)))
    #expect(filter.matches(makeTransaction(method: "POST", statusCode: 200)))
    #expect(!filter.matches(makeTransaction(method: "DELETE", statusCode: 500)))
  }

  @Test
  func `two rules with OR`() {
    let rule1 = FilterRule(property: .method, operator: .is, value: "GET", combinator: .or)
    let rule2 = FilterRule(property: .method, operator: .is, value: "POST")
    let filter = TrafficFilter(rules: [rule1, rule2])

    #expect(filter.matches(makeTransaction(method: "GET")))

    #expect(filter.matches(makeTransaction(method: "POST")))

    #expect(!filter.matches(makeTransaction(method: "DELETE")))
  }

  @Test
  func `three rules with mixed ANDOR`() {
    let rule1 = FilterRule(property: .method, operator: .is, value: "POST", combinator: .and)
    let rule2 = FilterRule(property: .status, operator: .greaterThanOrEqual, value: "400", combinator: .or)
    let rule3 = FilterRule(property: .method, operator: .is, value: "DELETE")
    let filter = TrafficFilter(rules: [rule1, rule2, rule3])

    #expect(filter.matches(makeTransaction(method: "POST", statusCode: 404)))

    #expect(!filter.matches(makeTransaction(method: "POST", statusCode: 200)))

    #expect(!filter.matches(makeTransaction(method: "GET", statusCode: 404)))

    #expect(filter.matches(makeTransaction(method: "DELETE", statusCode: 200)))

    #expect(filter.matches(makeTransaction(method: "DELETE", statusCode: 404)))
  }

  @Test
  func `all OR logic`() {
    let rule1 = FilterRule(property: .method, operator: .is, value: "GET", combinator: .or)
    let rule2 = FilterRule(property: .method, operator: .is, value: "POST", combinator: .or)
    let rule3 = FilterRule(property: .method, operator: .is, value: "DELETE")
    let filter = TrafficFilter(rules: [rule1, rule2, rule3])

    #expect(filter.matches(makeTransaction(method: "GET")))
    #expect(filter.matches(makeTransaction(method: "POST")))
    #expect(filter.matches(makeTransaction(method: "DELETE")))
    #expect(!filter.matches(makeTransaction(method: "PUT")))
  }

  @Test
  func `complex OR logic with status and host`() {
    let rule1 = FilterRule(property: .status, operator: .greaterThanOrEqual, value: "400", combinator: .or)
    let rule2 = FilterRule(property: .host, operator: .contains, value: "api")
    let filter = TrafficFilter(rules: [rule1, rule2])

    #expect(filter.matches(makeTransaction(
      urlString: "https://example.com/data",
      host: "example.com",
      statusCode: 500,
    )))

    #expect(filter.matches(makeTransaction(
      urlString: "https://api.example.com/data",
      host: "api.example.com",
      statusCode: 200,
    )))

    #expect(filter.matches(makeTransaction(
      urlString: "https://api.example.com/data",
      host: "api.example.com",
      statusCode: 404,
    )))

    #expect(!filter.matches(makeTransaction(
      urlString: "https://example.com/data",
      host: "example.com",
      statusCode: 200,
    )))
  }

  @Test
  func `OR logic with search text`() {
    let rule1 = FilterRule(property: .method, operator: .is, value: "GET", combinator: .or)
    let rule2 = FilterRule(property: .method, operator: .is, value: "POST")
    let filter = TrafficFilter(
      searchText: "api",
      rules: [rule1, rule2],
    )

    #expect(filter.matches(makeTransaction(
      method: "GET",
      urlString: "https://api.example.com/data",
      host: "api.example.com",
    )))

    #expect(filter.matches(makeTransaction(
      method: "POST",
      urlString: "https://api.example.com/data",
      host: "api.example.com",
    )))

    #expect(!filter.matches(makeTransaction(
      method: "GET",
      urlString: "https://example.com/data",
      host: "example.com",
    )))

    #expect(!filter.matches(makeTransaction(
      method: "DELETE",
      urlString: "https://api.example.com/data",
      host: "api.example.com",
    )))
  }

  @Test
  func `showing only duplicates changes that one rule, joined with AND`() {
    var filter = TrafficFilter()
    let host = FilterRule(property: .host, operator: .contains, value: "api", combinator: .or)
    let notDuplicate = FilterRule(property: .isDuplicate, operator: .isFalse)
    filter.rules = [host]

    filter.setShowsOnlyDuplicates(true)
    #expect(filter.showsOnlyDuplicates)
    #expect(filter.rules.map(\.property) == [.host, .isDuplicate])
    #expect(filter.rules[0].combinator == .and)

    filter.setShowsOnlyDuplicates(true)
    #expect(filter.rules.count == 2)

    filter.rules.append(notDuplicate)
    filter.setShowsOnlyDuplicates(false)
    #expect(!filter.showsOnlyDuplicates)
    #expect(filter.rules.map(\.id) == [host.id, notDuplicate.id])
  }
}
