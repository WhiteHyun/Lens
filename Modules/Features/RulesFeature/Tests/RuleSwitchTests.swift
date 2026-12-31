import ComposableArchitecture
import Foundation
import LensFoundation
import ProxyEngine
import RulesClient
import Testing

@MainActor
struct RuleSwitchTests {
  private let pause: BreakpointRule = .init(id: UUID(1), name: "Checkout", matchPattern: "*/checkout")
  private let mock: MapLocalRule = .init(id: UUID(2), name: "Orders", matchPattern: "*/orders", responseSource: .inlineBody)
  private let header: RewriteRule = .init(id: UUID(3), name: "Debug header")

  private var rules: RulesSnapshot {
    RulesSnapshot(breakpoints: [pause], mapLocal: [mock], rewrite: [header])
  }

  @Test
  func `a switch changes its rule alone and says which kind to write`() {
    var rules = rules
    var kinds = [RuleTree.Kind?]()
    expectDifference(rules) {
      kinds.append(rules.setRuleEnabled(UUID(1), false))
    } changes: {
      $0.breakpoints[0].isEnabled = false
    }
    expectDifference(rules) {
      kinds.append(rules.setRuleEnabled(UUID(2), false))
    } changes: {
      $0.mapLocal[0].isEnabled = false
    }
    expectDifference(rules) {
      kinds.append(rules.setRuleEnabled(UUID(3), false))
    } changes: {
      $0.rewrite[0].isEnabled = false
    }
    #expect(kinds == [.breakpoint, .mapLocal, .rewrite])
    #expect([pause.id, mock.id, header.id].map { rules.isRuleOn($0) } == [false, false, false])

    let before = rules
    kinds = [rules.setRuleEnabled(UUID(1), false), rules.setRuleEnabled(UUID(9), true)]
    #expect(kinds == [nil, nil])
    expectNoDifference(rules, before)
    #expect(rules.isRuleOn(UUID(9)) == nil)
  }

  @Test
  func `a Map Local rule switched on takes the request from the one that answered it`() {
    let earlier = MapLocalRule(id: UUID(4), name: "Orders", matchPattern: "*/orders", responseSource: .inlineBody)
    var off = mock
    off.isEnabled = false
    var rules = RulesSnapshot(mapLocal: [earlier, off])

    expectDifference(rules) {
      _ = rules.setRuleEnabled(off.id, true)
    } changes: {
      $0.mapLocal[0].isEnabled = false
      $0.mapLocal[1].isEnabled = true
    }
  }

  @Test
  func `a Map Local rule that waits for its file shows as off, however it was left`() {
    var waiting = mock
    waiting.responseSource = .localFile
    waiting.localPath = " "
    #expect(waiting.isEnabled)
    #expect(RulesSnapshot(mapLocal: [waiting]).isRuleOn(waiting.id) == false)

    waiting.localPath = "/tmp/orders.json"
    #expect(RulesSnapshot(mapLocal: [waiting]).isRuleOn(waiting.id) == true)
  }

  @Test
  func `a viewer switches rules only where the switches are this Mac's own`() {
    var rules = rules
    #expect(rules.canSwitch(with: .editor))
    #expect(!rules.canSwitch(with: .viewer))
    rules.localSwitches = true
    #expect(rules.canSwitch(with: .viewer))
    #expect(!rules.canSwitch(with: .unavailable))
  }

  @Test
  func `a saved draft keeps the switch its rule has by then`() {
    var draft = mock
    draft.name = "Orders, empty"
    var off = mock
    off.isEnabled = false
    var kept = draft
    kept.isEnabled = false

    #expect(RuleDraft.mapLocal(draft).keepingSwitch(in: RulesSnapshot(mapLocal: [off])) == .mapLocal(kept))
    #expect(RuleDraft.mapLocal(draft).keepingSwitch(in: RulesSnapshot()) == .mapLocal(draft))
  }
}
