import CustomDump
import Foundation
import LensFoundation
import ProxyEngine
import RulesFeature
import Testing
@testable import Lens

struct MapLocalRuleSearchTests {
  private let ruleID: UUID = .init(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1))

  @Test(arguments: ["Order-Success.json", "/Mocks/Orders/", "  ORDER-SUCCESS.JSON\n"])
  func `local file rules match displayed filenames and full paths`(query: String) {
    let rule = MapLocalRule(id: ruleID, name: "Successful order", localPath: "/Mocks/Orders/Order-Success.json")

    expectNoDifference(MapLocalRuleSummary.filteredRules([rule], searchText: query), [rule])
  }

  @Test
  func `inline rules do not match an unused local path`() {
    let rule = MapLocalRule(
      id: ruleID,
      name: "Inline",
      responseSource: .inlineBody,
      localPath: "/Mocks/old.json",
      responseBody: "{}",
    )

    expectNoDifference(MapLocalRuleSummary.filteredRules([rule], searchText: "old.json"), [])
  }

  @Test(arguments: ["checkout", "api.example.com", "post", "application/json", "localFile"])
  func `existing searchable fields remain searchable`(query: String) {
    let rule = MapLocalRule(
      id: ruleID,
      name: "Checkout",
      matchPattern: "https://api.example.com/*",
      matchMethod: "POST",
      localPath: "/Mocks/order.json",
      responseContentType: "application/json",
    )

    expectNoDifference(MapLocalRuleSummary.filteredRules([rule], searchText: query), [rule])
  }

  @Test
  func `empty search preserves order and unmatched search returns no rules`() {
    let rules = [MapLocalRule(id: ruleID, name: "First"), MapLocalRule(id: ruleID, name: "Second")]

    expectNoDifference(MapLocalRuleSummary.filteredRules(rules, searchText: " \n"), rules)
    expectNoDifference(MapLocalRuleSummary.filteredRules(rules, searchText: "absent.json"), [])
  }
}
