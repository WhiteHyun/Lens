import CustomDump
import Foundation
import LensDatabase
import LensFoundation
import LensPersistence
import ProxyEngine
import SQLiteData
import Testing
@testable import Lens

@MainActor
struct RulePersistenceCommandTests {
  private func makeSystem() throws -> (database: any DatabaseWriter, persistence: PersistenceManager) {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    return (database, persistence)
  }

  @Test
  func `a rule's schema is kept with it, replaced, removed, and goes when the rule does`() throws {
    let (database, persistence) = try makeSystem()
    let kept = MapLocalRule(name: "Kept", responseSource: .inlineBody, responseBody: "{}")
    let other = MapLocalRule(name: "Other", responseSource: .inlineBody, responseBody: "{}")
    try persistence.replaceMapLocalRules([kept, other], forSpace: Space.defaultID)
    let schema = Data(#"{"k":"object"}"#.utf8)
    let stranger = UUID()

    try persistence.setMapLocalSchemas([kept.id: schema, other.id: schema, stranger: schema], forSpace: Space.defaultID)
    #expect(try persistence.mapLocalSchemas(forSpace: Space.defaultID) == [kept.id: schema, other.id: schema])
    #expect(try persistence.mapLocalSchema(forRule: kept.id) == schema)
    #expect(try persistence.mapLocalSchema(forRule: stranger) == nil)

    let newer = Data(#"{"k":"array"}"#.utf8)
    try persistence.setMapLocalSchemas([kept.id: newer, other.id: nil], forSpace: Space.defaultID)
    #expect(try persistence.mapLocalSchemas(forSpace: Space.defaultID) == [kept.id: newer])

    try persistence.setMapLocalSchemas([other.id: schema], forSpace: Space.defaultID)
    var renamed = kept
    renamed.name = "Renamed"
    try persistence.replaceMapLocalRules([renamed, other], forSpace: Space.defaultID)
    #expect(try persistence.mapLocalSchemas(forSpace: Space.defaultID) == [kept.id: newer, other.id: schema])
    try persistence.replaceMapLocalRules([other], forSpace: Space.defaultID)
    #expect(try persistence.mapLocalSchemas(forSpace: Space.defaultID) == [other.id: schema])
    try persistence.replaceMapLocalRules([], forSpace: Space.defaultID)
    let left = try database.read { db in try MapLocalRuleSchemaRecord.fetchAll(db) }
    #expect(left.isEmpty)
  }

  @Test
  func `throwing replacements commit first and return authoritative order`() throws {
    let (_, persistence) = try makeSystem()
    let breakpointRules = [
      BreakpointRule(name: "Second"),
      BreakpointRule(name: "First"),
    ]
    let mapLocalRules = [
      MapLocalRule(name: "Map B", responseSource: .inlineBody, responseBody: "B"),
      MapLocalRule(name: "Map A", responseSource: .inlineBody, responseBody: "A"),
    ]
    let rewriteRules = [RewriteRule(name: "Rewrite")]

    let committedBreakpoints = try persistence.replaceBreakpointRules(breakpointRules, forSpace: Space.defaultID)
    let committedMapLocal = try persistence.replaceMapLocalRules(mapLocalRules, forSpace: Space.defaultID)
    let committedRewrites = try persistence.replaceRewriteRules(rewriteRules, forSpace: Space.defaultID)

    expectNoDifference(committedBreakpoints, breakpointRules)
    expectNoDifference(committedMapLocal, mapLocalRules)
    expectNoDifference(committedRewrites, rewriteRules)
    try expectNoDifference(persistence.reloadBreakpointRules(forSpace: Space.defaultID), breakpointRules)
    try expectNoDifference(persistence.reloadMapLocalRules(forSpace: Space.defaultID), mapLocalRules)
    try expectNoDifference(persistence.reloadRewriteRules(forSpace: Space.defaultID), rewriteRules)
  }

  @Test
  func `replacement cannot move a rule out of another Space`() throws {
    let (_, persistence) = try makeSystem()
    let otherSpaceId = UUID()
    persistence.saveSpace(Space(id: otherSpaceId, name: "Other"))

    let breakpoint = BreakpointRule(name: "Breakpoint")
    let mapLocal = MapLocalRule(name: "Map", responseSource: .inlineBody, responseBody: "{}")
    let rewrite = RewriteRule(name: "Rewrite")
    try persistence.replaceBreakpointRules([breakpoint], forSpace: Space.defaultID)
    try persistence.replaceMapLocalRules([mapLocal], forSpace: Space.defaultID)
    try persistence.replaceRewriteRules([rewrite], forSpace: Space.defaultID)

    #expect(throws: RulePersistenceError.ruleBelongsToAnotherSpace) {
      try persistence.replaceBreakpointRules(
        [BreakpointRule(id: breakpoint.id, name: "Stolen")],
        forSpace: otherSpaceId,
      )
    }
    #expect(throws: RulePersistenceError.ruleBelongsToAnotherSpace) {
      try persistence.replaceMapLocalRules(
        [MapLocalRule(id: mapLocal.id, name: "Stolen", responseSource: .inlineBody, responseBody: "")],
        forSpace: otherSpaceId,
      )
    }
    #expect(throws: RulePersistenceError.ruleBelongsToAnotherSpace) {
      try persistence.replaceRewriteRules(
        [RewriteRule(id: rewrite.id, name: "Stolen")],
        forSpace: otherSpaceId,
      )
    }

    try expectNoDifference(persistence.reloadBreakpointRules(forSpace: Space.defaultID), [breakpoint])
    try expectNoDifference(persistence.reloadMapLocalRules(forSpace: Space.defaultID), [mapLocal])
    try expectNoDifference(persistence.reloadRewriteRules(forSpace: Space.defaultID), [rewrite])
    #expect(try persistence.reloadBreakpointRules(forSpace: otherSpaceId).isEmpty)
    #expect(try persistence.reloadMapLocalRules(forSpace: otherSpaceId).isEmpty)
    #expect(try persistence.reloadRewriteRules(forSpace: otherSpaceId).isEmpty)
  }

  @Test
  func `binding-only command leaves the shared Map Local record unchanged`() throws {
    let (database, persistence) = try makeSystem()
    let rule = MapLocalRule(name: "Fixture", matchPattern: "*example.com*", responseSource: .localFile)
    try persistence.replaceMapLocalRules([rule], forSpace: Space.defaultID)
    let before = try database.read { db in
      let record = try MapLocalRuleRecord.find(rule.id).fetchOne(db)
      return try #require(record)
    }

    let committed = try persistence.setMapLocalFileBinding(
      "/tmp/fixture.json",
      forRule: rule.id,
      inSpace: Space.defaultID,
    )

    let after = try database.read { db in
      let record = try MapLocalRuleRecord.find(rule.id).fetchOne(db)
      return try #require(record)
    }
    expectNoDifference(after, before)
    #expect(committed.localPath == "/tmp/fixture.json")
    #expect(try persistence.loadMapLocalFileBinding(forRule: rule.id, inSpace: Space.defaultID) == "/tmp/fixture.json")
    #expect(try persistence.reloadMapLocalRules(forSpace: Space.defaultID).first?.localPath == "/tmp/fixture.json")

    let cleared = try persistence.setMapLocalFileBinding(nil, forRule: rule.id, inSpace: Space.defaultID)
    #expect(cleared.localPath.isEmpty)
    #expect(try persistence.loadMapLocalFileBinding(forRule: rule.id, inSpace: Space.defaultID) == nil)
  }

  @Test
  func `binding-only command verifies rule Space and response source`() throws {
    let (_, persistence) = try makeSystem()
    let otherSpaceId = UUID()
    persistence.saveSpace(Space(id: otherSpaceId, name: "Other"))
    let inlineRule = MapLocalRule(name: "Inline", responseSource: .inlineBody, responseBody: "{}")
    try persistence.replaceMapLocalRules([inlineRule], forSpace: Space.defaultID)

    #expect(throws: RulePersistenceError.mapLocalRuleRequiresLocalFile) {
      try persistence.setMapLocalFileBinding("/tmp/inline.json", forRule: inlineRule.id, inSpace: Space.defaultID)
    }
    #expect(throws: RulePersistenceError.mapLocalRuleUnavailable) {
      try persistence.setMapLocalFileBinding("/tmp/wrong.json", forRule: inlineRule.id, inSpace: otherSpaceId)
    }
    #expect(try persistence.loadMapLocalFileBinding(forRule: inlineRule.id, inSpace: Space.defaultID) == nil)
  }

  @Test
  func `runtime compatibility flush saves only private muted hosts`() throws {
    let (_, persistence) = try makeSystem()
    let breakpoints = [BreakpointRule(name: "Stored breakpoint")]
    let mapLocal = [MapLocalRule(name: "Stored map", responseSource: .inlineBody, responseBody: "{}")]
    let rewrites = [RewriteRule(name: "Stored rewrite")]
    try persistence.replaceBreakpointRules(breakpoints, forSpace: Space.defaultID)
    try persistence.replaceMapLocalRules(mapLocal, forSpace: Space.defaultID)
    try persistence.replaceRewriteRules(rewrites, forSpace: Space.defaultID)
    let client = SpaceRuntimePersistenceClient(persistence: persistence)

    try client.save(
      Space.defaultID,
      SpaceRuntimeSnapshot(
        breakpointRules: [],
        mapLocalRules: [],
        mutedHosts: ["quiet.test"],
        rewriteRules: [],
      ),
    )

    try expectNoDifference(persistence.reloadBreakpointRules(forSpace: Space.defaultID), breakpoints)
    try expectNoDifference(persistence.reloadMapLocalRules(forSpace: Space.defaultID), mapLocal)
    try expectNoDifference(persistence.reloadRewriteRules(forSpace: Space.defaultID), rewrites)
    #expect(persistence.loadMutedHosts(forSpace: Space.defaultID) == ["quiet.test"])
  }
}
