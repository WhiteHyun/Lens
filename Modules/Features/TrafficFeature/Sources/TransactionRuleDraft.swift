import Foundation
import LensFoundation
import ProxyEngine
import RulesClient
import SpaceAccessClient

public struct TransactionRuleDraft: Identifiable {
  public let id: UUID = .init()
  public let spaceId: UUID
  public let rule: RuleDraft
  let isSaved: Bool
  let source: RuleSourceRequest

  public var title: String {
    switch rule {
    case .mapLocal where isSaved: String(localized: "Edit Map Local Rule")
    case .mapLocal: String(localized: "Create Map Local Rule")
    case .rewrite: String(localized: "Create Rewrite Rule")
    case .breakpoint: String(localized: "Create Breakpoint Rule")
    }
  }

  public init(kind: RuleTree.Kind, transaction: HttpTransaction, spaceId: UUID) {
    self.init(rule: Self.newRule(kind, for: transaction), isSaved: false, transaction: transaction, spaceId: spaceId)
  }

  init(editing rule: MapLocalRule, transaction: HttpTransaction, spaceId: UUID) {
    self.init(rule: .mapLocal(rule), isSaved: true, transaction: transaction, spaceId: spaceId)
  }

  private init(rule: RuleDraft, isSaved: Bool, transaction: HttpTransaction, spaceId: UUID) {
    self.rule = rule
    self.isSaved = isSaved
    self.spaceId = spaceId
    source = RuleSourceRequest(transaction)
  }

  @MainActor
  static func ruleToEdit(for transaction: HttpTransaction, in spaceId: UUID, rules: RulesClient?) -> MapLocalRule? {
    guard
      let applied = transaction.appliedRules.first(where: { $0.kind == .mapLocal }),
      let rule = rules?.mapLocalRule(applied.ruleID, spaceId),
      rule.matchLimit == nil,
      rule.matchMode == .regex,
      rule.matchMethod?.uppercased() == transaction.method.uppercased(),
      rule.matchPattern == TransactionRuleSource(transaction).pattern
    else { return nil }
    return rule
  }

  private static func newRule(_ kind: RuleTree.Kind, for transaction: HttpTransaction) -> RuleDraft {
    let source = TransactionRuleSource(transaction)
    let name = source.name
    let pattern = source.pattern
    switch kind {
    case .mapLocal:
      return .mapLocal(MapLocalRule(replaying: transaction))

    case .rewrite:
      return .rewrite(RewriteRule(
        name: name,
        matchPattern: pattern,
        matchMethod: transaction.method,
        matchMode: .regex,
      ))

    case .breakpoint:
      return .breakpoint(BreakpointRule(
        name: name,
        matchPattern: pattern,
        matchMethod: transaction.method,
        matchMode: .regex,
      ))
    }
  }
}
