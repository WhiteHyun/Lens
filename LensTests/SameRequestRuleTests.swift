import CustomDump
import Foundation
import LensDatabase
import LensFoundation
import LensPersistence
import ProxyEngine
import RulesClient
import Testing
@testable import Lens

@MainActor
struct SameRequestRuleTests {
  private let space: UUID = Space.defaultID

  @Test
  func `a new rule switches the earlier one off in one write, and names it`() async throws {
    let writes = Writes()
    let appState = try makeAppState(writes: writes)
    let earlier = rule("Items, empty")
    #expect(await save(earlier, in: appState) == SavedRule())

    let added = rule("Items, full")
    #expect(await save(added, in: appState) == SavedRule(switchedOff: [earlier.id: "Items, empty"]))

    #expect(switches(in: appState) == [earlier.id: false, added.id: true])
    #expect(writes.count == 2)
    #expect(await appState.replaceMapLocalRules([earlier, added], forSpace: space))
    #expect(await save(added, isNew: false, in: appState) == SavedRule())
    #expect(switches(in: appState) == [earlier.id: true, added.id: true])
  }

  @Test
  func `a rule with a match limit steps aside by itself, so it switches nothing off`() async throws {
    let appState = try makeAppState()
    let earlier = rule("Items")
    #expect(await save(earlier, in: appState) != nil)

    var once = rule("Items, once")
    once.matchLimit = 1
    #expect(await save(once, in: appState) == SavedRule())
    #expect(switches(in: appState) == [earlier.id: true, once.id: true])

    let next = rule("Items, next")
    #expect(await save(next, in: appState) == SavedRule(switchedOff: [earlier.id: "Items"]))
    #expect(switches(in: appState) == [earlier.id: false, once.id: true, next.id: true])
  }

  @Test
  func `a new rule for one simulator switches off the earlier one for it, and not the one for every device`() async throws {
    let appState = try makeAppState()
    defer { ClientProcessResolver.shared.answersEveryLookup = false }
    let pro = RuleDevice(simulator: TrafficSimulator(udid: "AAAA", name: "iPhone 17 Pro"))
    let everyDevice = rule("Items")
    #expect(await save(everyDevice, in: appState) != nil)

    let first = rule("Items, for iPhone 17 Pro")
    #expect(await appState.rulesClient.setDevices([pro], .rule(first.id)))
    #expect(await save(first, in: appState) == SavedRule())
    #expect(appState.ruleTree.ownDevices(of: .rule(first.id)) == [pro])

    let next = rule("Items, broken")
    #expect(await appState.rulesClient.setDevices([pro], .rule(next.id)))
    #expect(await save(next, in: appState) == SavedRule(switchedOff: [first.id: "Items, for iPhone 17 Pro"]))
    #expect(switches(in: appState) == [everyDevice.id: true, first.id: false, next.id: true])
  }

  @Test
  func `a rule switched on, or saved without its limit, takes the request over`() async throws {
    let appState = try makeAppState()
    var off = rule("Off")
    off.isEnabled = false
    var limited = rule("Limited")
    limited.matchLimit = 3
    let on = rule("On")
    #expect(await appState.replaceMapLocalRules([on, off, limited], forSpace: space))

    await appState.setRuleEnabled(off.id, true, inSpace: space)
    #expect(switches(in: appState) == [on.id: false, off.id: true, limited.id: true])

    limited.matchLimit = nil
    #expect(await save(limited, isNew: false, in: appState) == SavedRule(switchedOff: [off.id: "Off"]))
    #expect(switches(in: appState) == [on.id: false, off.id: false, limited.id: true])
  }

  @Test
  func `saving a rule that was there keeps the switch it has by then`() async throws {
    let appState = try makeAppState()
    var mock = rule("Items")
    #expect(await save(mock, in: appState) != nil)
    await appState.setRuleEnabled(mock.id, false, inSpace: space)

    mock.name = "Items, renamed"
    #expect(mock.isEnabled)
    #expect(await save(mock, isNew: false, in: appState) == SavedRule())
    #expect(appState.activeRules.mapLocal.map(\.name) == ["Items, renamed"])
    #expect(switches(in: appState) == [mock.id: false])

    await appState.setRuleEnabled(mock.id, true, inSpace: UUID())
    #expect(switches(in: appState) == [mock.id: false])
  }

  @Test
  func `a rule in a folder stays on, and is the one that answers first`() async throws {
    let appState = try makeAppState()
    let folder = UUID()
    let inFolder = rule("In a folder")
    #expect(await save(inFolder, in: appState) != nil)
    #expect(await appState.createRuleFolder(id: folder, name: "Items", parentFolderID: nil))
    #expect(await appState.moveRuleTreeItem(.rule(inFolder.id), toFolder: folder, at: 0))

    let added = rule("Added")
    #expect(await save(added, in: appState) == SavedRule())
    #expect(switches(in: appState) == [inFolder.id: true, added.id: true])

    let url = "api.example.com/v1/items"
    #expect(appState.rulesClient.mapLocalRuleAhead(added.id, url, "GET", .unknown)?.id == inFolder.id)
    #expect(appState.rulesClient.mapLocalRuleAhead(inFolder.id, url, "GET", .unknown) == nil)
    #expect(appState.rulesClient.mapLocalRule(inFolder.id, space) != nil)

    #expect(await appState.setRuleFolderEnabled(id: folder, isEnabled: false))
    #expect(appState.rulesClient.mapLocalRule(inFolder.id, space) == nil)
    #expect(appState.rulesClient.mapLocalRuleAhead(added.id, url, "GET", .unknown) == nil)
  }

  @Test
  func `Traffic finds the rule as it is now, in the active Space only`() async throws {
    let appState = try makeAppState()
    var mock = rule("Items")
    #expect(await save(mock, in: appState) != nil)
    mock.name = "Items, renamed"
    #expect(await save(mock, isNew: false, in: appState) != nil)
    await appState.setRuleEnabled(mock.id, false, inSpace: space)

    expectNoDifference(appState.rulesClient.mapLocalRule(mock.id, space)?.name, "Items, renamed")
    #expect(appState.rulesClient.mapLocalRule(mock.id, space)?.isEnabled == false)
    #expect(appState.rulesClient.mapLocalRule(mock.id, UUID()) == nil)

    #expect(await appState.deleteRules(.rule(mock.id), inSpace: space))
    #expect(appState.rulesClient.mapLocalRule(mock.id, space) == nil)
    #expect(await save(mock, isNew: false, in: appState) == nil)
    #expect(appState.activeRules.mapLocal.isEmpty)
  }

  @MainActor
  private final class Writes {
    var count = 0
  }

  private func rule(_ name: String) -> MapLocalRule {
    MapLocalRule(
      name: name,
      matchPattern: #"^api\.example\.com/v1/items$"#,
      matchMethod: "GET",
      matchMode: .regex,
      responseSource: .inlineBody,
      responseBody: "{}",
    )
  }

  private func save(_ rule: MapLocalRule, isNew: Bool = true, in appState: AppState) async -> SavedRule? {
    await appState.saveRule(.mapLocal(rule), isNew: isNew, inSpace: space)
  }

  private func switches(in appState: AppState) -> [UUID: Bool] {
    Dictionary(uniqueKeysWithValues: appState.activeRules.mapLocal.map { ($0.id, $0.isEnabled) })
  }

  private func makeAppState(writes: Writes = Writes()) throws -> AppState {
    let persistence = try PersistenceManager(database: LensDatabase.makeTemporary())
    persistence.ensureDefaultSpace()
    var runtime = SpaceRuntimePersistenceClient(persistence: persistence)
    let replace = runtime.replaceMapLocalRules
    runtime.replaceMapLocalRules = { rules, spaceId in
      MainActor.assumeIsolated { writes.count += 1 }
      return try replace(rules, spaceId)
    }
    return AppState(persistence: persistence, spaceRuntimePersistence: runtime)
  }
}
