import Foundation
import LensCoreKit
import LensDatabase
import LensFoundation
import ProxyEngine
import SQLiteData
import Testing

@MainActor
struct MapLocalMatchCountTests {
  @MainActor
  private final class Written {
    var counts: [UUID: MapLocalMatchCount] = [:]
    var saves = 0

    var store: MapLocalMatchCountStore {
      MapLocalMatchCountStore(
        load: { self.counts },
        save: {
          self.counts = $0
          self.saves += 1
        },
      )
    }
  }

  private let url = "https://api.example.com/login"

  private func rule(_ name: String, limit: Int?) -> MapLocalRule {
    MapLocalRule(
      name: name,
      matchPattern: "*api.example.com/login",
      responseSource: .inlineBody,
      responseBody: "{}",
      matchLimit: limit,
    )
  }

  private func waitUntil(_ condition: () -> Bool) async {
    for _ in 0 ..< 400 where !condition() {
      try? await Task.sleep(for: .milliseconds(5))
    }
  }

  @Test
  func `a core that starts again carries the counts on`() async {
    let written = Written()
    let once = rule("once", limit: 1)
    let first = ProxyCoordinator()
    first.keepMatchCounts(in: written.store)
    first.setRules(mapLocal: [once])

    #expect(first.mapLocalEngine.claimMatchingRule(fullURL: url, method: "POST") != nil)
    await waitUntil { written.counts[once.id] != nil }
    #expect(written.counts == [once.id: MapLocalMatchCount(used: 1, limit: 1)])

    let second = ProxyCoordinator()
    second.keepMatchCounts(in: written.store)
    second.setRules(mapLocal: [once])

    #expect(second.mapLocalEngine.matchesLeft(for: once) == 0)
    #expect(second.mapLocalEngine.claimMatchingRule(fullURL: url, method: "POST") == nil)
  }

  @Test
  func `nothing is written until a count changes, and Reset Count is written too`() async {
    let written = Written()
    let once = rule("once", limit: 1)
    let core = ProxyCoordinator()
    core.keepMatchCounts(in: written.store)
    core.setRules(mapLocal: [once, rule("always", limit: nil)])

    for _ in 0 ..< 20 {
      await Task.yield()
    }
    #expect(written.saves == 0)

    _ = core.mapLocalEngine.claimMatchingRule(fullURL: url, method: "POST")
    await waitUntil { written.saves == 1 }
    _ = core.mapLocalEngine.claimMatchingRule(fullURL: url, method: "POST")
    for _ in 0 ..< 20 {
      await Task.yield()
    }
    #expect(written.saves == 1)

    core.resetMapLocalMatchCounts([once.id])
    await waitUntil { written.counts.isEmpty }
    #expect(written.counts.isEmpty)
  }

  @Test
  func `a limit changed while the core was away starts the count over`() {
    let written = Written()
    var relimited = rule("relimited", limit: 1)
    written.counts = [relimited.id: MapLocalMatchCount(used: 1, limit: 1)]
    relimited.matchLimit = 3

    let core = ProxyCoordinator()
    core.keepMatchCounts(in: written.store)
    core.setRules(mapLocal: [relimited])

    #expect(core.mapLocalEngine.matchesLeft(for: relimited) == 3)
  }

  @Test
  func `a deleted rule's count goes, and another Space's stays`() async throws {
    let database = try LensDatabase.makeTemporary()
    let otherSpace = UUID()
    let here = rule("here", limit: 1)
    let deleted = rule("deleted", limit: 1)
    let elsewhere = rule("elsewhere", limit: 2)
    try await database.write { db in
      try SpaceRecord.insert {
        SpaceRecord(from: Space(id: otherSpace, name: "Other", sortOrder: 1))
      }.execute(db)
      try MapLocalRuleRecord.insert { MapLocalRuleRecord(from: here, sortOrder: 0) }.execute(db)
      try MapLocalRuleRecord.insert { MapLocalRuleRecord(from: deleted, sortOrder: 1) }.execute(db)
      try MapLocalRuleRecord.insert {
        MapLocalRuleRecord(from: elsewhere, sortOrder: 0, spaceId: otherSpace)
      }.execute(db)
    }
    let written = Written()
    written.counts = [
      here.id: MapLocalMatchCount(used: 1, limit: 1),
      deleted.id: MapLocalMatchCount(used: 1, limit: 1),
      elsewhere.id: MapLocalMatchCount(used: 2, limit: 2),
    ]
    let core = ProxyCoordinator()
    core.keepMatchCounts(in: written.store)
    core.readRules(from: database)
    core.rulesChanged(inSpace: Space.defaultID)
    #expect(core.mapLocalEngine.matchCounts.count == 3)

    var sent = 0
    let feed = Task {
      for await _ in core.mapLocalMatchCounts() {
        sent += 1
      }
    }
    defer { feed.cancel() }
    await waitUntil { sent == 1 }
    core.rulesChanged(inSpace: Space.defaultID)
    core.rulesChanged(inSpace: Space.defaultID)
    for _ in 0 ..< 20 {
      await Task.yield()
    }
    #expect(sent == 1)

    try await database.write { db in try MapLocalRuleRecord.find(deleted.id).delete().execute(db) }
    core.rulesChanged(inSpace: Space.defaultID)

    #expect(Set(core.mapLocalEngine.matchCounts.keys) == [here.id, elsewhere.id])
    await waitUntil { sent == 2 }
    #expect(sent == 2)
  }

  @Test
  func `the counts are one value in Lens's defaults`() throws {
    let suite = "com.whitehyun.Lens.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = MapLocalMatchCountStore.defaults(defaults, key: "counts")
    let id = UUID()

    #expect(store.load().isEmpty)
    store.save([id: MapLocalMatchCount(used: 2, limit: 3)])
    #expect(store.load() == [id: MapLocalMatchCount(used: 2, limit: 3)])

    store.save([:])
    #expect(defaults.object(forKey: "counts") == nil)

    defaults.set(Data("not json".utf8), forKey: "counts")
    #expect(store.load().isEmpty)
  }
}
