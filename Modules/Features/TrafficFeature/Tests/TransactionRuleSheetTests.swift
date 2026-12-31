import ComposableArchitecture
import Foundation
import LensFoundation
import MapLocalEditorFeature
import ProxyEngine
import RuleEditorFeature
import RulesClient
import Testing
@testable import TrafficFeature

@MainActor
struct TransactionRuleSheetTests {
  @Test
  func `Save in Create Rule reaches the rules client it was given`() async throws {
    let saved = LockIsolated<[(RuleDraft, Bool, UUID)]>([])
    var rules = RulesClient()
    rules.saveRule = { draft, isNew, spaceId in
      saved.withValue { $0.append((draft, isNew, spaceId)) }
      return SavedRule()
    }
    let spaceId = UUID()
    let context = TransactionRuleDraft(kind: .mapLocal, transaction: Self.transaction(), spaceId: spaceId)
    let store = TransactionRuleEditor.makeStore(for: context, isBreakpointArmed: false, rules: rules)

    await store.send(.editor(.mapLocal(.saveTapped))).finish()

    let save = try #require(saved.value.first)
    #expect(save.1)
    #expect(save.2 == spaceId)
    guard case .mapLocal = save.0 else {
      Issue.record("saved \(save.0) instead of a Map Local rule")
      return
    }
  }

  @Test
  func `the rule that answered the request opens in place of a second one like it`() {
    let transaction = Self.transaction()
    let mock = MapLocalRule(replaying: transaction)
    transaction.appliedRules = [Self.applied(mock)]
    var stored = mock
    stored.name = "Empty search"
    stored.isEnabled = false

    #expect(Self.ruleToEdit(for: transaction, among: [stored]) == stored)
    #expect(Self.ruleToEdit(for: transaction, among: []) == nil)

    let context = TransactionRuleDraft(editing: stored, transaction: transaction, spaceId: UUID())
    #expect(context.title == "Edit Map Local Rule")
    let store = TransactionRuleEditor.makeStore(for: context, isBreakpointArmed: false, rules: RulesClient())
    #expect(!store.editor.isNew)
    #expect(!store.editor.hasChanges)
    guard case let .mapLocal(editor) = store.editor else {
      Issue.record("opened \(store.editor) instead of the Map Local rule")
      return
    }
    #expect(editor.draft.makeRule() == stored)
  }

  @Test
  func `a rule with a wider condition or a match limit stays, and a new one is made`() {
    let transaction = Self.transaction()
    let exact = MapLocalRule(replaying: transaction)
    var anyMethod = exact
    anyMethod.matchMethod = nil
    var wider = exact
    wider.matchPattern = "*/search/*"
    wider.matchMode = .glob
    var once = exact
    once.matchLimit = 1

    for rule in [anyMethod, wider, once] {
      transaction.appliedRules = [Self.applied(rule)]
      #expect(Self.ruleToEdit(for: transaction, among: [rule]) == nil)
    }
  }

  @Test
  func `only the Map Local rule that answered the request is looked up`() {
    let transaction = Self.transaction()
    let mock = MapLocalRule(replaying: transaction)
    let looked = LockIsolated<[UUID]>([])
    var rules = RulesClient()
    rules.mapLocalRule = { id, _ in
      looked.withValue { $0.append(id) }
      return mock
    }

    #expect(TransactionRuleDraft.ruleToEdit(for: transaction, in: UUID(), rules: rules) == nil)
    transaction.appliedRules = [AppliedRule(ruleID: UUID(), ruleName: "Header", kind: .rewrite, phase: .request)]
    #expect(TransactionRuleDraft.ruleToEdit(for: transaction, in: UUID(), rules: rules) == nil)
    #expect(looked.value.isEmpty)

    transaction.appliedRules.append(Self.applied(mock))
    #expect(TransactionRuleDraft.ruleToEdit(for: transaction, in: UUID(), rules: rules) == mock)
    #expect(looked.value == [mock.id])
  }

  private static func applied(_ rule: MapLocalRule) -> AppliedRule {
    AppliedRule(ruleID: rule.id, ruleName: rule.name, kind: .mapLocal, phase: .response)
  }

  private static func ruleToEdit(for transaction: HttpTransaction, among stored: [MapLocalRule]) -> MapLocalRule? {
    let spaceId = UUID()
    var rules = RulesClient()
    rules.mapLocalRule = { id, space in space == spaceId ? stored.first { $0.id == id } : nil }
    return TransactionRuleDraft.ruleToEdit(for: transaction, in: spaceId, rules: rules)
  }

  private static func transaction() -> HttpTransaction {
    let transaction = HttpTransaction(
      sequenceNumber: 0,
      method: "GET",
      url: URL(string: "https://staging.example.com/search/stores?sort=ORDER_RANKING")!,
      host: "staging.example.com",
      requestHeaders: [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
    )
    transaction.statusCode = 200
    transaction.responseHeaders = [("Content-Type", "application/json")]
    transaction.responseBody = Data(#"{"story_count":0}"#.utf8)
    return transaction
  }
}
