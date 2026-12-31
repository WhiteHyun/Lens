import Foundation
import Testing
@testable import ProxyEngine

struct FilterRuleSwiftTests {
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
  func `'is' operator matches exactly (case-insensitive)`() {
    let rule = FilterRule(property: .method, operator: .is, value: "GET")
    #expect(rule.evaluate(against: createTransaction(method: "GET")))
    #expect(rule.evaluate(against: createTransaction(method: "get")))
    #expect(!rule.evaluate(against: createTransaction(method: "POST")))
  }

  @Test
  func `'is not' operator`() {
    let rule = FilterRule(property: .method, operator: .isNot, value: "POST")
    #expect(rule.evaluate(against: createTransaction(method: "GET")))
    #expect(!rule.evaluate(against: createTransaction(method: "POST")))
  }

  @Test
  func `'contains' operator (case-insensitive)`() {
    let rule = FilterRule(property: .host, operator: .contains, value: "example")
    #expect(rule.evaluate(against: createTransaction(host: "api.example.com")))
    #expect(rule.evaluate(against: createTransaction(host: "EXAMPLE.com")))
    #expect(!rule.evaluate(against: createTransaction(host: "test.com")))
  }

  @Test
  func `'does not contain' operator`() {
    let rule = FilterRule(property: .host, operator: .doesNotContain, value: "test")
    #expect(rule.evaluate(against: createTransaction(host: "api.example.com")))
    #expect(!rule.evaluate(against: createTransaction(host: "test.example.com")))
  }

  @Test
  func `'starts with' operator`() {
    let rule = FilterRule(property: .host, operator: .startsWith, value: "api")
    #expect(rule.evaluate(against: createTransaction(host: "api.example.com")))
    #expect(!rule.evaluate(against: createTransaction(host: "www.example.com")))
  }

  @Test
  func `'ends with' operator`() {
    let rule = FilterRule(property: .host, operator: .endsWith, value: ".com")
    #expect(rule.evaluate(against: createTransaction(host: "example.com")))
    #expect(!rule.evaluate(against: createTransaction(host: "example.org")))
  }

  @Test
  func `'equals' operator for numbers`() {
    let rule = FilterRule(property: .status, operator: .equals, value: "200")
    #expect(rule.evaluate(against: createTransaction(statusCode: 200)))
    #expect(!rule.evaluate(against: createTransaction(statusCode: 404)))
  }

  @Test
  func `'greater than' operator`() {
    let rule = FilterRule(property: .status, operator: .greaterThan, value: "300")
    #expect(rule.evaluate(against: createTransaction(statusCode: 404)))
    #expect(!rule.evaluate(against: createTransaction(statusCode: 200)))
  }

  @Test
  func `'less than' operator`() {
    let rule = FilterRule(property: .status, operator: .lessThan, value: "300")
    #expect(rule.evaluate(against: createTransaction(statusCode: 200)))
    #expect(!rule.evaluate(against: createTransaction(statusCode: 404)))
  }

  @Test
  func `'greater than or equal' operator`() {
    let rule = FilterRule(property: .status, operator: .greaterThanOrEqual, value: "400")
    #expect(rule.evaluate(against: createTransaction(statusCode: 400)))
    #expect(rule.evaluate(against: createTransaction(statusCode: 500)))
    #expect(!rule.evaluate(against: createTransaction(statusCode: 200)))
  }

  @Test
  func `'less than or equal' operator`() {
    let rule = FilterRule(property: .status, operator: .lessThanOrEqual, value: "400")
    #expect(rule.evaluate(against: createTransaction(statusCode: 400)))
    #expect(rule.evaluate(against: createTransaction(statusCode: 200)))
    #expect(!rule.evaluate(against: createTransaction(statusCode: 500)))
  }

  @Test
  func `'is true' operator`() {
    let rule = FilterRule(property: .isHTTPS, operator: .isTrue, value: "")
    #expect(rule.evaluate(against: createTransaction(isHTTPS: true)))
    #expect(!rule.evaluate(against: createTransaction(isHTTPS: false)))
  }

  @Test
  func `'is false' operator`() {
    let rule = FilterRule(property: .isWebSocket, operator: .isFalse, value: "")
    #expect(rule.evaluate(against: createTransaction(isWebSocket: false)))
    #expect(!rule.evaluate(against: createTransaction(isWebSocket: true)))
  }

  @Test
  func `Extract method property`() {
    let rule = FilterRule(property: .method, operator: .is, value: "POST")
    #expect(rule.evaluate(against: createTransaction(method: "POST")))
  }

  @Test
  func `Extract status property`() {
    let rule = FilterRule(property: .status, operator: .equals, value: "404")
    #expect(rule.evaluate(against: createTransaction(statusCode: 404)))
  }

  @Test
  func `Extract host property`() {
    let rule = FilterRule(property: .host, operator: .is, value: "api.example.com")
    #expect(rule.evaluate(against: createTransaction(host: "api.example.com")))
  }

  @Test
  func `Extract path property`() {
    let rule = FilterRule(property: .path, operator: .is, value: "/api/test")
    #expect(rule.evaluate(against: createTransaction(url: "https://example.com/api/test")))
  }

  @Test
  func `Extract URL property`() {
    let rule = FilterRule(property: .url, operator: .contains, value: "example.com")
    #expect(rule.evaluate(against: createTransaction(url: "https://example.com/api/test")))
  }

  @Test
  func `Extract request size property`() {
    let rule = FilterRule(property: .requestSize, operator: .equals, value: "1024")
    #expect(rule.evaluate(against: createTransaction(requestSize: 1024)))
  }

  @Test
  func `Extract response size property`() {
    let rule = FilterRule(property: .responseSize, operator: .equals, value: "2048")
    #expect(rule.evaluate(against: createTransaction(responseSize: 2048)))
  }

  @Test
  func `Nil status code returns false for status filter`() {
    let rule = FilterRule(property: .status, operator: .equals, value: "200")
    #expect(!rule.evaluate(against: createTransaction(statusCode: nil)))
  }

  @Test
  func `Invalid numeric value returns false`() {
    let rule = FilterRule(property: .status, operator: .greaterThan, value: "invalid")
    #expect(!rule.evaluate(against: createTransaction(statusCode: 200)))
  }

  @Test
  func `Empty value doesn't match non-empty property`() {
    let rule = FilterRule(property: .method, operator: .is, value: "")
    #expect(!rule.evaluate(against: createTransaction(method: "GET")))
  }

  @Test
  func `Display text formatting`() {
    let rule1 = FilterRule(property: .method, operator: .is, value: "GET")
    #expect(rule1.displayText == "Method is GET")

    let rule2 = FilterRule(property: .host, operator: .contains, value: "example")
    #expect(rule2.displayText == "Host contains example")

    let rule3 = FilterRule(property: .status, operator: .greaterThanOrEqual, value: "400")
    #expect(rule3.displayText == "Status >= 400")
  }

  @Test
  func `Codable roundtrip preserves all fields`() throws {
    let original = FilterRule(
      property: .method,
      operator: .is,
      value: "GET",
      combinator: .or,
    )

    let data = try JSONEncoder().encode(original)
    let decoded = try JSONDecoder().decode(FilterRule.self, from: data)

    #expect(decoded.id == original.id)
    #expect(decoded.property == original.property)
    #expect(decoded.operator == original.operator)
    #expect(decoded.value == original.value)
    #expect(decoded.combinator == original.combinator)
  }

  @Test
  func `Available operators for string properties`() {
    let operators = FilterOperator.availableOperators(for: .string)
    #expect(operators.contains(.is))
    #expect(operators.contains(.isNot))
    #expect(operators.contains(.contains))
    #expect(operators.contains(.doesNotContain))
    #expect(operators.contains(.startsWith))
    #expect(operators.contains(.endsWith))
    #expect(operators.contains(.matchesRegex))
    #expect(operators.contains(.doesNotMatchRegex))
    #expect(operators.count == 8)
  }

  @Test
  func `Available operators for numeric properties`() {
    let operators = FilterOperator.availableOperators(for: .numeric)
    #expect(operators.contains(.equals))
    #expect(operators.contains(.greaterThan))
    #expect(operators.contains(.lessThan))
    #expect(operators.contains(.greaterThanOrEqual))
    #expect(operators.contains(.lessThanOrEqual))
    #expect(operators.count == 5)
  }

  @Test
  func `Available operators for boolean properties`() {
    let operators = FilterOperator.availableOperators(for: .boolean)
    #expect(operators.contains(.isTrue))
    #expect(operators.contains(.isFalse))
    #expect(operators.count == 2)
  }

  @Test
  func `FilterCombinator enum values`() {
    #expect(FilterCombinator.and.displayText == "and")
    #expect(FilterCombinator.or.displayText == "or")
    #expect(FilterCombinator.and.rawValue == "AND")
    #expect(FilterCombinator.or.rawValue == "OR")
  }

  @Test
  func `Default combinator is AND`() {
    let rule = FilterRule(property: .method, operator: .is, value: "GET")
    #expect(rule.combinator == .and)
  }
}
