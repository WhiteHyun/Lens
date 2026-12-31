import Foundation
import LensCoreKit
import LensDatabase
import LensFoundation
import LensPersistence
import MapLocalEditorFeature
import ProxyEngine
import RulesClient
import SpaceAccessClient
import Testing
import TrafficFeature
import TransactionDetailUI
@testable import Lens

private let allRuleKinds: [RuleTree.Kind] = [.breakpoint, .mapLocal, .rewrite]

@MainActor
struct TransactionRuleDraftTests {
  @Test(arguments: allRuleKinds)
  func `request drafts keep exact URL scope and method`(_ kind: RuleTree.Kind) throws {
    let transaction = makeTransaction()
    let draft = TransactionRuleDraft(kind: kind, transaction: transaction, spaceId: Space.defaultID)
    let pattern: String?
    let method: String?
    let mode: MatchMode
    switch draft.rule {
    case let .mapLocal(rule): (pattern, method, mode) = (rule.matchPattern, rule.matchMethod, rule.matchMode)
    case let .rewrite(rule): (pattern, method, mode) = (rule.matchPattern, rule.matchMethod, rule.matchMode)
    case let .breakpoint(rule): (pattern, method, mode) = (rule.matchPattern, rule.matchMethod, rule.matchMode)
    }
    let value = try #require(pattern)
    #expect(method == "POST")
    let matchingURL = PatternMatcher.constructFullURL(host: transaction.host, uri: transaction.url.absoluteString)
    #expect(PatternMatcher.matches(fullURL: matchingURL, pattern: value, mode: mode))
    for url in [
      "https://api.example.com:8443/orders?item=2&tag=a+b",
      "https://api.example.com:8443/orders/extra?item=1&tag=a+b",
      "https://api.example.com.evil:8443/orders?item=1&tag=a+b",
      "https://api.example.com:9443/orders?item=1&tag=a+b",
    ] {
      #expect(!PatternMatcher.matches(
        fullURL: PatternMatcher.constructFullURL(host: transaction.host, uri: url),
        pattern: value,
        mode: mode,
      ))
    }
    let httpURL = PatternMatcher.constructFullURL(
      host: transaction.host,
      uri: "http://api.example.com:8443/orders?item=1&tag=a+b",
    )
    #expect(PatternMatcher.matches(fullURL: httpURL, pattern: value, mode: mode))
  }

  @Test
  func `map local decodes captured content and keeps its content type`() throws {
    let transaction = makeTransaction()
    transaction.statusCode = 201
    transaction.responseHeaders = [("Content-Type", "application/json; charset=utf-8"), ("Content-Encoding", "br")]
    transaction.responseBody = Data(base64Encoded: "jwaAeyJjb2RlYyI6ImJyIn0D")
    let context = TransactionRuleDraft(kind: .mapLocal, transaction: transaction, spaceId: Space.defaultID)
    let rule = try #require(mapLocal(in: context))
    #expect(rule.responseSource == .inlineBody)
    #expect(rule.responseBody == #"{"codec":"br"}"#)
    #expect(rule.statusCode == 201)
    #expect(rule.responseContentType == "application/json; charset=utf-8")
    #expect(!rule.responseHeaders.contains { $0.0.lowercased() == "content-encoding" })
    #expect(MapLocalEditorDraft(mode: .create(prefill: rule)).makeRule().id == rule.id)
    #expect(MapLocalEditorDraft(mode: .create(prefill: rule)).effectiveName == "POST /orders")
  }

  @Test
  func `binary responses require a file while empty responses stay empty`() throws {
    let transaction = makeTransaction()
    transaction.responseBody = Data([0xFF, 0xFE, 0xFD])
    let binary = TransactionRuleDraft(kind: .mapLocal, transaction: transaction, spaceId: Space.defaultID)
    #expect(try #require(mapLocal(in: binary)).responseSource == .localFile)
    transaction.responseBody = nil
    transaction.responseHeaders = [("Content-Length", "0")]
    transaction.responseSize = 19
    transaction.statusCode = 204
    transaction.connectionState = .completed
    let empty = TransactionRuleDraft(kind: .mapLocal, transaction: transaction, spaceId: Space.defaultID)
    let rule = try #require(mapLocal(in: empty))
    #expect(rule.responseSource == .inlineBody)
    #expect(rule.responseBody == "")
    #expect(!MapLocalEditorDraft(mode: .create(prefill: rule)).isSaveDisabled)
  }

  @Test
  func `headers without a completed response do not imply an empty body`() throws {
    let transaction = makeTransaction()
    transaction.statusCode = 200
    transaction.connectionState = .responseHeaderReceived
    transaction.responseSize = 0
    let context = TransactionRuleDraft(kind: .mapLocal, transaction: transaction, spaceId: Space.defaultID)
    #expect(try #require(mapLocal(in: context)).responseSource == .localFile)
  }

  @Test
  func `draft cancellation changes neither rules nor breakpoint arming`() throws {
    let appState = try AppState(persistence: makePersistence())
    for kind in allRuleKinds {
      _ = TransactionRuleDraft(kind: kind, transaction: makeTransaction(), spaceId: appState.activeSpaceId)
    }
    #expect(appState.coordinator.mapLocalEngine.rules.isEmpty)
    #expect(appState.coordinator.rewriteEngine.rules.isEmpty)
    #expect(appState.coordinator.breakpointEngine.rules.isEmpty)
    #expect(!appState.coordinator.breakpointEngine.isArmed)
  }

  @Test(arguments: allRuleKinds)
  func `save persists once without replacing existing rules or arming breakpoints`(_ kind: RuleTree.Kind) async throws {
    let persistence = try makePersistence()
    let existing = BreakpointRule(name: "Keep me")
    _ = try persistence.replaceBreakpointRules([existing], forSpace: Space.defaultID)
    let appState = AppState(breakpointRules: [existing], persistence: persistence)
    let context = TransactionRuleDraft(kind: kind, transaction: makeTransaction(), spaceId: appState.activeSpaceId)
    let edited = readyToSave(context.rule)
    #expect(await appState.saveRule(edited, isNew: true, inSpace: context.spaceId) != nil)
    #expect(await appState.saveRule(edited, isNew: true, inSpace: context.spaceId) != nil)
    #expect(appState.coordinator.breakpointEngine.rules.first?.id == existing.id)
    #expect(!appState.coordinator.breakpointEngine.isArmed)
    switch context.rule {
    case let .mapLocal(rule):
      #expect(try persistence.reloadMapLocalRules(forSpace: Space.defaultID).map(\.id) == [rule.id])
    case let .rewrite(rule):
      #expect(try persistence.reloadRewriteRules(forSpace: Space.defaultID).map(\.id) == [rule.id])
    case let .breakpoint(rule):
      #expect(try persistence.reloadBreakpointRules(forSpace: Space.defaultID).map(\.id) == [existing.id, rule.id])
    }
  }

  @Test(arguments: allRuleKinds)
  func `wrong Space and viewer access cannot save a request draft`(_ kind: RuleTree.Kind) async throws {
    let appState = try AppState(persistence: makePersistence())
    let otherSpace = TransactionRuleDraft(kind: kind, transaction: makeTransaction(), spaceId: UUID())
    #expect(await appState.saveRule(otherSpace.rule, isNew: true, inSpace: otherSpace.spaceId) == nil)
    let viewer = try AppState(
      persistence: makePersistence(),
      spaceAccess: SpaceAccessClient(access: { _ in .viewer }, requestRefresh: { _ in }),
    )
    let context = TransactionRuleDraft(kind: kind, transaction: makeTransaction(), spaceId: viewer.activeSpaceId)
    #expect(await viewer.saveRule(context.rule, isNew: true, inSpace: context.spaceId) == nil)
    #expect(viewer.coordinator.mapLocalEngine.rules.isEmpty)
    #expect(viewer.coordinator.rewriteEngine.rules.isEmpty)
    #expect(viewer.coordinator.breakpointEngine.rules.isEmpty)
  }

  @Test
  func `list distinguishes queries and reports an in flight response without inventing duration`() {
    let transaction = makeTransaction()
    #expect(TrafficTransactionRow.pathLabel(transaction) == "/orders?item=1&tag=a+b")
    transaction.connectionState = .responseHeaderReceived
    #expect(TrafficTransactionRow.durationLabel(transaction) == "Receiving")
    transaction.connectionState = .breakpointed
    #expect(TrafficTransactionRow.durationLabel(transaction) == "Paused")
    transaction.connectionState = .failed
    transaction.completionTime = transaction.startTime.addingTimeInterval(0.125)
    #expect(TrafficTransactionRow.durationLabel(transaction) == "Failed")
    transaction.connectionState = .completed
    transaction.completionTime = transaction.startTime.addingTimeInterval(0.125)
    #expect(TrafficTransactionRow.durationLabel(transaction) == TransactionTiming.formatDuration(0.125))
  }

  @Test
  func `the row of a cancelled request says so`() async throws {
    let store = TrafficStore()
    let sent = makeTransaction()
    store.recordNewRequest(
      id: sent.id,
      method: sent.method,
      url: sent.url,
      host: sent.host,
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: Date(),
      isSentByLens: true,
    )
    await Task { @MainActor in }.value
    let transaction = try #require(store.transaction(byId: sent.id))
    #expect(TrafficTransactionRow.durationLabel(transaction) == "Pending")
    store.recordCancellation(of: sent.id)
    #expect(TrafficTransactionRow.durationLabel(transaction) == "Cancelled")
  }

  private func readyToSave(_ rule: RuleDraft) -> RuleDraft {
    switch rule {
    case var .rewrite(value):
      value.actions = [RewriteAction(type: .setStatusCode, phase: .response, statusCode: 201)]
      return .rewrite(value)

    case var .mapLocal(value):
      value.responseSource = .inlineBody
      value.responseBody = "{}"
      return .mapLocal(value)

    case .breakpoint:
      return rule
    }
  }

  private func mapLocal(in context: TransactionRuleDraft) -> MapLocalRule? {
    if case let .mapLocal(rule) = context.rule {
      return rule
    }
    return nil
  }

  private func makeTransaction() -> HttpTransaction {
    HttpTransaction(
      sequenceNumber: 1,
      method: "POST",
      url: URL(string: "https://api.example.com:8443/orders?item=1&tag=a+b")!,
      host: "api.example.com",
      requestHeaders: [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
    )
  }

  private func makePersistence() throws -> PersistenceManager {
    let persistence = try PersistenceManager(database: LensDatabase.makeTemporary())
    persistence.ensureDefaultSpace()
    return persistence
  }
}
