import Foundation
import RuleEditorFeature
import RulesClient
import Testing
import TransactionDetailUI
@testable import TrafficFeature

@MainActor
struct AddedRuleToastTests {
  @Test(arguments: [
    (AddedRule.mapLocal(UUID()), "Map Local rule added", "Show"),
    (.rewrite(UUID()), "Rewrite rule added", "Show"),
    (.breakpoint(UUID(), isArmed: true), "Breakpoint added", "Show"),
    (.breakpoint(UUID(), isArmed: false), "Breakpoint added. Breakpoints are off", "Turn On"),
    (.savedMapLocal(UUID()), "Map Local rule saved", "Show"),
  ])
  func `each kind of rule is named, and a breakpoint says when it can't pause`(
    rule: AddedRule,
    message: String,
    action: String,
  ) {
    let toast = AddedRuleToast(rule)
    #expect(toast.message == message)
    #expect(toast.actionTitle == action)
    #expect(toast.ruleID == rule.id)
  }

  @Test
  func `a Map Local rule says what went off for it, or which rule still answers first`() {
    func message(_ switchedOff: [String], ahead: String? = nil) -> String {
      let rivals = Dictionary(uniqueKeysWithValues: switchedOff.map { (UUID(), $0) })
      return AddedRuleToast(.mapLocal(UUID(), switchedOff: rivals), ahead: ahead).message
    }

    #expect(message([]) == "Map Local rule added")
    #expect(message(["GET /v1/items"]) == "Map Local rule added. “GET /v1/items” is off now")
    #expect(message(["Items", "Items", "Items"]) == "Map Local rule added. 3 others are off now")
    #expect(message([], ahead: "Everything") == "Map Local rule added. “Everything” answers first")
    #expect(message(["Items"], ahead: "Everything") == "Map Local rule added. “Everything” answers first")
  }

  @Test
  func `a rule that was there says the same when it is saved`() {
    func message(_ switchedOff: [String], ahead: String? = nil) -> String {
      let rivals = Dictionary(uniqueKeysWithValues: switchedOff.map { (UUID(), $0) })
      return AddedRuleToast(.savedMapLocal(UUID(), switchedOff: rivals), ahead: ahead).message
    }

    #expect(message(["GET /v1/items"]) == "Map Local rule saved. “GET /v1/items” is off now")
    #expect(message(["Items", "Items"]) == "Map Local rule saved. 2 others are off now")
    #expect(message(["Items"], ahead: "Everything") == "Map Local rule saved. “Everything” answers first")
  }

  @Test
  func `a long rule name gives up its middle`() {
    let name = "GET /" + String(repeating: "a", count: 200) + "/items"
    for toast in [
      AddedRuleToast(.mapLocal(UUID(), switchedOff: [UUID(): name])),
      AddedRuleToast(.mapLocal(UUID()), ahead: name),
    ] {
      #expect(toast.message.count < 90)
      #expect(toast.message.contains("“GET /aaa"))
      #expect(toast.message.contains("aaa/items”"))
    }
  }

  @Test
  func `Show opens the rule and arms nothing`() {
    let taps = Taps()
    AddedRuleToast(.breakpoint(taps.rule, isArmed: true)).actionTapped(rules: taps.rules, ruleLinks: taps.links)
    #expect(taps.opened == [taps.rule])
    #expect(taps.armed.isEmpty)
  }

  @Test
  func `Turn On arms breakpoints and stays on the page`() {
    let taps = Taps()
    AddedRuleToast(.breakpoint(taps.rule, isArmed: false)).actionTapped(rules: taps.rules, ruleLinks: taps.links)
    #expect(taps.armed == [true])
    #expect(taps.opened.isEmpty)
  }

  @MainActor
  private final class Taps {
    let rule: UUID = .init()
    private(set) var opened: [UUID] = []
    private(set) var armed: [Bool] = []

    var rules: RulesClient {
      var client = RulesClient()
      client.setBreakpointsArmed = { [self] in armed.append($0) }
      return client
    }

    var links: RuleLinks {
      RuleLinks(places: { _ in [:] }, open: { [self] in opened.append($0) })
    }
  }
}
