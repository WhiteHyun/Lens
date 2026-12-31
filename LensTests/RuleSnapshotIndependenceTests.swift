import Foundation
import LensDatabase
import LensFoundation
import LensPersistence
import Testing
@testable import Lens
@testable import ProxyEngine

@MainActor
struct RuleSnapshotIndependenceTests {
  @Test
  func `saved run rule snapshot is unaffected by later space rule edits`() throws {
    let database = try LensDatabase.makeTemporary()
    SpaceStore(database: database).ensureDefaultSpace()
    let captureStore = CaptureStore(database: database)
    let ruleStore = RuleStore(database: database)

    let rewrite = RewriteRule(name: "Add header", matchPattern: "*/api/*")
    let mapLocal = MapLocalRule(name: "Stub", matchPattern: "*/users")
    let breakpoint = BreakpointRule(name: "Pause", matchPattern: "*/checkout")
    ruleStore.saveRewriteRules([rewrite], forSpace: Space.defaultID)
    ruleStore.saveMapLocalRules([mapLocal], forSpace: Space.defaultID)
    ruleStore.saveBreakpointRules([breakpoint], forSpace: Space.defaultID)

    let snapshot = CapturedRuleSet(
      rewriteRules: [rewrite],
      mapLocalRules: [mapLocal],
      breakpointRules: [breakpoint],
    )
    let runId = UUID()
    let transaction = try HttpTransaction(
      sequenceNumber: 1,
      method: "GET",
      url: #require(URL(string: "https://example.com")),
      host: "example.com",
      requestHeaders: [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
    )
    try captureStore.saveSnapshot(
      run: CaptureRunRecord(id: runId, name: "Run", ruleSnapshot: snapshot),
      transactions: [transaction],
    )

    let editedRewrite = RewriteRule(id: rewrite.id, name: "CHANGED", matchPattern: "*/changed/*")
    ruleStore.saveRewriteRules([editedRewrite], forSpace: Space.defaultID)
    ruleStore.saveMapLocalRules([], forSpace: Space.defaultID)
    ruleStore.saveBreakpointRules([], forSpace: Space.defaultID)

    let maybeReloaded = try captureStore.loadRuleSnapshot(runID: runId)
    let reloaded = try #require(maybeReloaded)
    #expect(reloaded == snapshot)
    #expect(reloaded.rewriteRules.first?.name == "Add header")
    #expect(reloaded.mapLocalRules.count == 1)
    #expect(reloaded.breakpointRules.count == 1)

    #expect(ruleStore.loadRewriteRules(forSpace: Space.defaultID).first?.name == "CHANGED")
    #expect(ruleStore.loadMapLocalRules(forSpace: Space.defaultID).isEmpty)
    #expect(ruleStore.loadBreakpointRules(forSpace: Space.defaultID).isEmpty)
  }
}
