import Foundation
import Testing
@testable import ProxyEngine

struct FilterRuleValidationTests {
  @Test(arguments: ["", "  ", "\n"])
  func `empty text conditions report an error`(value: String) {
    let rule = FilterRule(property: .url, operator: .contains, value: value)
    #expect(rule.validationError != nil)
  }

  @Test(arguments: ["abc", "-1", "NaN", "nan", "inf", "Infinity", "1e309", "1,000"])
  func `invalid numeric conditions report an error`(value: String) {
    let rule = FilterRule(property: .duration, operator: .greaterThan, value: value)
    #expect(rule.validationError != nil)
  }

  @Test(arguments: ["0", "0.5", "1024", " 12.5 "])
  func `nonnegative finite numeric conditions are valid`(value: String) {
    let rule = FilterRule(property: .duration, operator: .greaterThan, value: value)
    #expect(rule.validationError == nil)
  }

  @Test
  func `status supports exact prefixes and numeric comparisons`() {
    #expect(FilterRule(property: .status, operator: .is, value: "404").validationError == nil)
    #expect(FilterRule(property: .status, operator: .startsWith, value: "4").validationError == nil)
    #expect(FilterRule(property: .status, operator: .greaterThanOrEqual, value: "400").validationError == nil)
    #expect(FilterRule(property: .status, operator: .is, value: "4XX").validationError != nil)
    #expect(FilterRule(property: .status, operator: .is, value: "4").validationError != nil)
    #expect(FilterRule(property: .status, operator: .is, value: "999").validationError != nil)
    #expect(FilterRule(property: .status, operator: .greaterThan, value: "400.5").validationError != nil)
  }

  @Test
  func `boolean filters need no input and show no trailing value`() {
    let rule = FilterRule(property: .isWebSocket, operator: .isTrue)
    #expect(rule.validationError == nil)
    #expect(rule.displayText == "Is WebSocket is true")
  }

  @Test
  func `numeric filter labels expose their units`() {
    #expect(FilterRule(property: .duration, operator: .greaterThan, value: "0.5").displayText == "Duration > 0.5 seconds")
    #expect(FilterRule(property: .responseSize, operator: .equals, value: "1024").displayText == "Response Size = 1024 bytes")
  }

  @Test
  func `advanced OR conditions cannot override quick filters or search`() throws {
    let filter = TrafficFilter(
      searchText: "example",
      selectedMethods: ["GET"],
      rules: [
        FilterRule(property: .status, operator: .is, value: "200", combinator: .or),
        FilterRule(property: .isHTTPS, operator: .isTrue),
      ],
    )
    let transaction = try HttpTransaction(
      sequenceNumber: 1,
      method: "POST",
      url: #require(URL(string: "https://example.com/api")),
      host: "example.com",
      requestHeaders: [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
    )
    transaction.statusCode = 200
    #expect(!filter.matches(transaction))
  }

  @Test(arguments: ["(", "[a-", "a{2,1}", "(?<name"])
  func `a pattern that does not compile reports an error`(value: String) {
    for op in [FilterOperator.matchesRegex, .doesNotMatchRegex] {
      let rule = FilterRule(property: .responseBody, operator: op, value: value)
      #expect(rule.validationIssue == .invalidPattern)
      #expect(rule.validationError != nil)
    }
  }

  @Test
  func `a status pattern is not held to the digits rule`() {
    #expect(FilterRule(property: .status, operator: .matchesRegex, value: "^(4|5)").validationIssue == nil)
    #expect(FilterRule(property: .status, operator: .doesNotMatchRegex, value: "^2..$").validationIssue == nil)
    #expect(FilterRule(property: .status, operator: .matchesRegex, value: "(").validationIssue == .invalidPattern)
  }

  @Test
  func `a pattern is checked as it is stored, spaces at its ends included`() {
    #expect(FilterRule(property: .path, operator: .matchesRegex, value: #"a\ "#).validationIssue == nil)
    #expect(FilterRule(property: .path, operator: .matchesRegex, value: "  ").validationIssue == .missingValue)
  }

  @Test
  func `header and body conditions need a value`() {
    #expect(FilterRule(property: .responseBody, operator: .contains, value: " ").validationIssue == .missingValue)
    #expect(FilterRule(property: .requestHeader, operator: .is, value: "authorization").validationIssue == nil)
  }
}
