import Foundation
import Testing
@testable import ProxyEngine

struct FilterableTransactionTests {
  private struct Row: FilterableTransaction {
    var method = "GET"
    var statusCode: Int? = 200
    var host = "api.example.com"
    // swiftformat:disable:next propertyTypes
    var url = URL(string: "https://api.example.com/v1/items")!
    var responseHeaders: [(String, String)]? = [("Content-Type", "application/json")]
    var requestSize = 0
    var responseSize: Int? = 0
    var startTime: Date = .init(timeIntervalSince1970: 0)
    var completionTime: Date? = Date(timeIntervalSince1970: 0.25)
    var isWebSocket = false
    var isHTTPS = true
    var isSentByLens = false
    var isDuplicate = false
    var isNPlusOne = false
    var searchSubject: TrafficSearchSubject = .init()
  }

  @Test
  func `rule list applies combinators left to right`() {
    let rules = FilterQueryLanguage.parse("status>=500 OR method:POST")

    #expect(rules.matches(Row(method: "POST", statusCode: 200)))
    #expect(rules.matches(Row(method: "GET", statusCode: 503)))
    #expect(!rules.matches(Row(method: "GET", statusCode: 200)))
  }

  @Test
  func `empty rule list matches everything`() {
    #expect([FilterRule]().matches(Row()))
  }

  @Test
  func `duration and content type read from the snapshot`() {
    #expect(FilterQueryLanguage.parse("duration>0.2 content-type~json").matches(Row()))
    #expect(!FilterQueryLanguage.parse("duration>0.3").matches(Row()))
  }

  @Test
  func `is-lens keeps only the requests Lens sent`() {
    let rules = FilterQueryLanguage.parse("is-lens")

    #expect(rules.matches(Row(isSentByLens: true)))
    #expect(!rules.matches(Row(isSentByLens: false)))
    #expect(FilterQueryLanguage.serialize(rules) == "is-lens")
  }
}
