import Testing
@testable import ProxyEngine
@testable import TrafficFeature

@MainActor
struct FilterSummaryTests {
  @Test
  func `no filters returns nil`() {
    let result = TrafficListView.buildFilterSummary(scope: .all, contentTypeFilter: nil)
    #expect(result == nil)
  }

  @Test(arguments: [(TrafficScope.api, "API"), (.errors, "Errors"), (.slow, "Slow")])
  func `a scope other than all is named`(scope: TrafficScope, name: String) {
    let result = TrafficListView.buildFilterSummary(scope: scope, contentTypeFilter: nil)
    #expect(result == name)
  }

  @Test
  func `content type filter json`() {
    let result = TrafficListView.buildFilterSummary(scope: .all, contentTypeFilter: .json)
    #expect(result == "JSON")
  }

  @Test
  func `content type filter html`() {
    let result = TrafficListView.buildFilterSummary(scope: .all, contentTypeFilter: .html)
    #expect(result == "HTML")
  }

  @Test
  func `scope and content type combined`() {
    let result = TrafficListView.buildFilterSummary(scope: .errors, contentTypeFilter: .xml)
    #expect(result == "Errors, XML")
  }
}
