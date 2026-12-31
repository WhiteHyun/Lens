import ProxyEngine
import Testing
@testable import TrafficFeature

struct FilterRuleLabelsTests {
  @Test
  func `labels are the raw values in english`() {
    for property in FilterProperty.allCases {
      #expect(property.label == property.rawValue)
    }
    for comparison in FilterOperator.allCases {
      #expect(comparison.label == comparison.rawValue)
    }
  }

  @Test
  func `a condition reads as the engine describes it`() {
    for property in FilterProperty.allCases where property.propertyType != .boolean {
      for comparison in FilterOperator.allCases {
        let rule = FilterRule(property: property, operator: comparison, value: "42")
        #expect(rule.label == rule.displayText)
      }
    }
  }

  @Test
  func `a yes-or-no condition reads as what it asks for`() {
    let conditions: [(FilterProperty, String, String)] = [
      (.isWebSocket, "WebSocket", "Not WebSocket"),
      (.isHTTPS, "HTTPS", "Not HTTPS"),
      (.isSentByLens, "Sent by Lens", "Not Sent by Lens"),
      (.isDuplicate, "Duplicates", "No Duplicates"),
      (.isNPlusOne, "N+1 Calls", "No N+1 Calls"),
    ]
    #expect(Set(conditions.map(\.0)) == Set(FilterProperty.allCases.filter { $0.propertyType == .boolean }))
    for (property, yes, no) in conditions {
      #expect(FilterRule(property: property, operator: .isTrue).label == yes)
      #expect(FilterRule(property: property, operator: .isFalse).label == no)
    }
  }

  @Test(arguments: ["abc", "4XX", "4", "1.5", "700", "200"])
  func `validation messages are the engine's`(value: String) {
    for property in FilterProperty.allCases {
      for comparison in FilterOperator.allCases {
        let rule = FilterRule(property: property, operator: comparison, value: value)
        #expect(rule.validationMessage == rule.validationError)
      }
    }
  }

  @Test
  func `nothing is said of a value that isn't typed yet`() {
    for property in FilterProperty.allCases {
      for comparison in FilterOperator.allCases {
        #expect(FilterRule(property: property, operator: comparison, value: " ").validationMessage == nil)
      }
    }
  }

  @Test
  func `response types keep their names in english`() {
    for type in ContentType.filterOptions + [.unknown] {
      #expect(type.label == type.displayName)
    }
  }
}
