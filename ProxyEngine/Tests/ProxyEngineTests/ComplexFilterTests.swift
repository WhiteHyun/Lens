import Foundation
import Testing
@testable import ProxyEngine

struct ComplexFilterTests {
  private func createTransaction(
    method: String = "GET",
    url: String = "https://example.com/api/test",
    host: String = "example.com",
    statusCode: Int? = 200,
    requestSize: Int = 1024,
    responseSize: Int = 2048,
    isHTTPS: Bool = true,
    isWebSocket: Bool = false,
    completionTime: Date? = Date(),
  ) -> HttpTransaction {
    let transaction = HttpTransaction(
      sequenceNumber: 1,
      method: method,
      url: URL(string: url)!,
      host: host,
      requestHeaders: [("Content-Type", "application/json")],
      requestBody: nil,
      requestSize: requestSize,
      isHTTPS: isHTTPS,
    )
    transaction.statusCode = statusCode
    transaction.responseHeaders = [("Content-Type", "application/json")]
    transaction.responseSize = responseSize
    transaction.completionTime = completionTime
    transaction.isWebSocket = isWebSocket
    return transaction
  }

  @Test
  func `Four rules with mixed AND/OR operators`() {
    let rules = [
      FilterRule(property: .host, operator: .contains, value: "api", combinator: .and),
      FilterRule(property: .method, operator: .is, value: "POST", combinator: .or),
      FilterRule(property: .status, operator: .greaterThanOrEqual, value: "400", combinator: .and),
      FilterRule(property: .status, operator: .lessThan, value: "500"),
    ]
    let filter = TrafficFilter(rules: rules)

    #expect(filter.matches(createTransaction(
      method: "POST",
      url: "https://api.example.com/data",
      host: "api.example.com",
      statusCode: 200,
    )))

    #expect(filter.matches(createTransaction(
      method: "GET",
      url: "https://example.com/data",
      host: "example.com",
      statusCode: 404,
    )))

    #expect(!filter.matches(createTransaction(
      method: "GET",
      url: "https://example.com/data",
      host: "example.com",
      statusCode: 200,
    )))

    #expect(filter.matches(createTransaction(
      method: "POST",
      url: "https://api.example.com/data",
      host: "api.example.com",
      statusCode: 404,
    )))

    #expect(!filter.matches(createTransaction(
      method: "GET",
      url: "https://api.example.com/data",
      host: "api.example.com",
      statusCode: 500,
    )))
  }

  @Test
  func `Five rules: API monitoring scenario`() {
    let rules = [
      FilterRule(property: .host, operator: .contains, value: "api", combinator: .and),
      FilterRule(property: .method, operator: .is, value: "POST", combinator: .and),
      FilterRule(property: .status, operator: .greaterThanOrEqual, value: "200", combinator: .or),
      FilterRule(property: .responseSize, operator: .greaterThan, value: "1000000", combinator: .or),
      FilterRule(property: .status, operator: .is, value: "503"),
    ]
    let filter = TrafficFilter(rules: rules)

    #expect(filter.matches(createTransaction(
      method: "POST",
      url: "https://api.example.com/create",
      host: "api.example.com",
      statusCode: 201,
    )))

    #expect(filter.matches(createTransaction(
      method: "GET",
      url: "https://example.com/download",
      host: "example.com",
      statusCode: 200,
      responseSize: 2_000_000,
    )))

    #expect(filter.matches(createTransaction(
      method: "GET",
      url: "https://example.com/test",
      host: "example.com",
      statusCode: 503,
    )))

    #expect(!filter.matches(createTransaction(
      method: "GET",
      url: "https://example.com/test",
      host: "example.com",
      statusCode: 200,
      responseSize: 1024,
    )))
  }

  @Test
  func `Nested-like logic with five rules`() {
    let rules = [
      FilterRule(property: .method, operator: .is, value: "GET", combinator: .or),
      FilterRule(property: .method, operator: .is, value: "POST", combinator: .and),
      FilterRule(property: .status, operator: .greaterThanOrEqual, value: "200", combinator: .or),
      FilterRule(property: .host, operator: .contains, value: "admin", combinator: .and),
      FilterRule(property: .status, operator: .is, value: "403"),
    ]
    let filter = TrafficFilter(rules: rules)

    #expect(!filter.matches(createTransaction(
      method: "GET",
      host: "example.com",
      statusCode: 200,
    )))

    #expect(!filter.matches(createTransaction(
      method: "POST",
      host: "example.com",
      statusCode: 200,
    )))

    #expect(filter.matches(createTransaction(
      method: "DELETE",
      host: "admin.example.com",
      statusCode: 403,
    )))

    #expect(!filter.matches(createTransaction(
      method: "GET",
      host: "admin.example.com",
      statusCode: 200,
    )))

    #expect(filter.matches(createTransaction(
      method: "PUT",
      host: "admin.example.com",
      statusCode: 403,
    )))
  }

  @Test
  func `E-commerce checkout debugging`() {
    let rules = [
      FilterRule(property: .path, operator: .contains, value: "checkout", combinator: .or),
      FilterRule(property: .path, operator: .contains, value: "payment", combinator: .and),
      FilterRule(property: .status, operator: .greaterThanOrEqual, value: "400", combinator: .or),
      FilterRule(property: .responseSize, operator: .greaterThan, value: "500000"),
    ]
    let filter = TrafficFilter(rules: rules)

    #expect(filter.matches(createTransaction(
      url: "https://shop.com/checkout/confirm",
      statusCode: 500,
    )))

    #expect(filter.matches(createTransaction(
      url: "https://shop.com/payment/process",
      statusCode: 200,
      responseSize: 600_000,
    )))

    #expect(!filter.matches(createTransaction(
      url: "https://shop.com/home",
      statusCode: 200,
      responseSize: 50000,
    )))
  }

  @Test
  func `API rate limiting detection`() {
    let rules = [
      FilterRule(property: .status, operator: .is, value: "429", combinator: .or),
      FilterRule(property: .status, operator: .is, value: "503", combinator: .and),
      FilterRule(property: .host, operator: .contains, value: "api"),
    ]
    let filter = TrafficFilter(rules: rules)

    #expect(filter.matches(createTransaction(
      host: "api.example.com",
      statusCode: 429,
    )))

    #expect(filter.matches(createTransaction(
      host: "api.example.com",
      statusCode: 503,
    )))

    #expect(!filter.matches(createTransaction(
      host: "example.com",
      statusCode: 429,
    )))

    #expect(!filter.matches(createTransaction(
      host: "api.example.com",
      statusCode: 200,
    )))
  }

  @Test
  func `WebSocket connection filtering`() {
    let rules = [
      FilterRule(property: .isWebSocket, operator: .isTrue, value: "", combinator: .and),
      FilterRule(property: .host, operator: .contains, value: "ws", combinator: .or),
      FilterRule(property: .method, operator: .is, value: "GET", combinator: .and),
      FilterRule(property: .status, operator: .is, value: "101"),
    ]
    let filter = TrafficFilter(rules: rules)

    #expect(filter.matches(createTransaction(
      method: "GET",
      host: "ws.example.com",
      statusCode: 101,
      isWebSocket: true,
    )))

    #expect(filter.matches(createTransaction(
      method: "GET",
      host: "example.com",
      statusCode: 101,
      isWebSocket: false,
    )))

    #expect(!filter.matches(createTransaction(
      method: "GET",
      host: "example.com",
      statusCode: 200,
      isWebSocket: false,
    )))
  }

  @Test
  func `Security audit filter`() {
    let rules = [
      FilterRule(property: .isHTTPS, operator: .isFalse, value: "", combinator: .or),
      FilterRule(property: .status, operator: .is, value: "401", combinator: .or),
      FilterRule(property: .status, operator: .is, value: "403", combinator: .or),
      FilterRule(property: .path, operator: .contains, value: "admin", combinator: .and),
      FilterRule(property: .method, operator: .is, value: "POST"),
    ]
    let filter = TrafficFilter(rules: rules)

    #expect(!filter.matches(createTransaction(
      url: "http://example.com/test",
      isHTTPS: false,
    )))

    #expect(!filter.matches(createTransaction(
      statusCode: 401
    )))

    #expect(filter.matches(createTransaction(
      method: "POST",
      url: "https://example.com/admin/users",
    )))

    #expect(!filter.matches(createTransaction(
      method: "GET",
      url: "https://example.com/test",
      statusCode: 200,
      isHTTPS: true,
    )))

    #expect(!filter.matches(createTransaction(
      method: "GET",
      url: "https://example.com/test",
      statusCode: 403,
      isHTTPS: true,
    )))

    #expect(filter.matches(createTransaction(
      method: "POST",
      url: "http://example.com/admin/users",
      isHTTPS: false,
    )))
  }

  @Test
  func `Performance profiling filter`() {
    let rules = [
      FilterRule(property: .responseSize, operator: .greaterThan, value: "1000000", combinator: .or),
      FilterRule(property: .requestSize, operator: .greaterThan, value: "1000000", combinator: .or),
      FilterRule(property: .method, operator: .is, value: "POST", combinator: .or),
      FilterRule(property: .method, operator: .is, value: "PUT", combinator: .and),
      FilterRule(property: .status, operator: .greaterThanOrEqual, value: "200", combinator: .and),
      FilterRule(property: .status, operator: .lessThan, value: "300"),
    ]
    let filter = TrafficFilter(rules: rules)

    #expect(filter.matches(createTransaction(
      method: "GET",
      statusCode: 200,
      responseSize: 2_000_000,
    )))

    #expect(filter.matches(createTransaction(
      method: "POST",
      statusCode: 200,
      requestSize: 2_000_000,
      responseSize: 1024,
    )))

    #expect(filter.matches(createTransaction(
      method: "POST",
      statusCode: 201,
      requestSize: 1024,
      responseSize: 1024,
    )))

    #expect(filter.matches(createTransaction(
      method: "PUT",
      statusCode: 200,
      requestSize: 1024,
      responseSize: 1024,
    )))

    #expect(!filter.matches(createTransaction(
      method: "POST",
      statusCode: 400,
      requestSize: 1024,
      responseSize: 1024,
    )))
  }

  @Test
  func `All rules with OR - any match passes`() {
    let rules = [
      FilterRule(property: .method, operator: .is, value: "GET", combinator: .or),
      FilterRule(property: .method, operator: .is, value: "POST", combinator: .or),
      FilterRule(property: .method, operator: .is, value: "PUT", combinator: .or),
      FilterRule(property: .method, operator: .is, value: "DELETE", combinator: .or),
      FilterRule(property: .status, operator: .greaterThanOrEqual, value: "500"),
    ]
    let filter = TrafficFilter(rules: rules)

    #expect(filter.matches(createTransaction(method: "GET", statusCode: 200)))
    #expect(filter.matches(createTransaction(method: "POST", statusCode: 200)))
    #expect(filter.matches(createTransaction(method: "PATCH", statusCode: 500)))
    #expect(!filter.matches(createTransaction(method: "PATCH", statusCode: 200)))
  }

  @Test
  func `All rules with AND - all must match`() {
    let rules = [
      FilterRule(property: .method, operator: .is, value: "POST", combinator: .and),
      FilterRule(property: .host, operator: .contains, value: "api", combinator: .and),
      FilterRule(property: .status, operator: .greaterThanOrEqual, value: "200", combinator: .and),
      FilterRule(property: .status, operator: .lessThan, value: "300", combinator: .and),
      FilterRule(property: .isHTTPS, operator: .isTrue, value: ""),
    ]
    let filter = TrafficFilter(rules: rules)

    #expect(filter.matches(createTransaction(
      method: "POST",
      host: "api.example.com",
      statusCode: 201,
      isHTTPS: true,
    )))

    #expect(!filter.matches(createTransaction(
      method: "GET",
      host: "api.example.com",
      statusCode: 201,
      isHTTPS: true,
    )))

    #expect(!filter.matches(createTransaction(
      method: "POST",
      host: "example.com",
      statusCode: 201,
      isHTTPS: true,
    )))
  }

  @Test
  func `Complex filter with search text`() {
    let rules = [
      FilterRule(property: .method, operator: .is, value: "POST", combinator: .and),
      FilterRule(property: .status, operator: .greaterThanOrEqual, value: "400", combinator: .or),
      FilterRule(property: .responseSize, operator: .greaterThan, value: "100000"),
    ]
    let filter = TrafficFilter(searchText: "payment", rules: rules)

    #expect(filter.matches(createTransaction(
      method: "POST",
      url: "https://example.com/payment/process",
      statusCode: 500,
      responseSize: 1024,
    )))

    #expect(filter.matches(createTransaction(
      method: "GET",
      url: "https://example.com/payment/confirm",
      statusCode: 200,
      responseSize: 150_000,
    )))

    #expect(!filter.matches(createTransaction(
      method: "POST",
      url: "https://example.com/checkout",
      statusCode: 500,
    )))

    #expect(!filter.matches(createTransaction(
      method: "GET",
      url: "https://example.com/payment/info",
      statusCode: 200,
      responseSize: 1024,
    )))
  }

  @Test
  func `Empty rules list matches everything`() {
    let filter = TrafficFilter(rules: [])

    #expect(filter.matches(createTransaction(method: "GET")))
    #expect(filter.matches(createTransaction(method: "POST")))
    #expect(filter.matches(createTransaction(statusCode: 404)))
    #expect(filter.matches(createTransaction(statusCode: nil)))
  }

  @Test
  func `Single rule with combinator (combinator ignored)`() {
    let rule = FilterRule(property: .method, operator: .is, value: "GET", combinator: .or)
    let filter = TrafficFilter(rules: [rule])

    #expect(filter.matches(createTransaction(method: "GET")))
    #expect(!filter.matches(createTransaction(method: "POST")))
  }
}
