import ComposableArchitecture
import Foundation
import LensFoundation
import ProxyEngine
import RulesClient
import Testing

@MainActor
struct MapLocalRuleAheadTests {
  private let url = "api.example.com/v1/items"
  private let added: MapLocalRule = .init(
    id: UUID(9),
    name: "Added",
    matchPattern: #"^api\.example\.com/v1/items$"#,
    matchMethod: "GET",
    matchMode: .regex,
    responseSource: .inlineBody,
    responseBody: "{}",
  )

  private func rule(_ n: Int, _ pattern: String?, method: String? = nil) -> MapLocalRule {
    MapLocalRule(
      id: UUID(n),
      name: "rule \(n)",
      matchPattern: pattern,
      matchMethod: method,
      responseSource: .inlineBody,
      responseBody: "{}",
    )
  }

  private func ahead(among rules: [MapLocalRule], inactive: Set<UUID> = []) -> UUID? {
    RulesSnapshot(mapLocal: rules, inactiveRuleIDs: inactive).mapLocalRule(ahead: added.id, url: url, method: "GET")?.id
  }

  @Test
  func `a rule above it for another device is not in its way`() {
    let pro = RuleDevice(simulator: TrafficSimulator(udid: "AAAA", name: "iPhone 17 Pro"))
    let duo = RuleDevice(simulator: TrafficSimulator(udid: "BBBB", name: "iPhone Duo"))
    let snapshot = RulesSnapshot(
      mapLocal: [rule(1, nil), added],
      tree: RuleTree(folders: [], rules: [
        .init(id: UUID(1), kind: .mapLocal, sortOrder: 0, devices: [pro]),
        .init(id: added.id, kind: .mapLocal, sortOrder: 1),
      ]),
    )

    #expect(snapshot.mapLocalRule(ahead: added.id, url: url, method: "GET", sentBy: pro.id)?.id == UUID(1))
    #expect(snapshot.mapLocalRule(ahead: added.id, url: url, method: "GET", sentBy: duo.id) == nil)
    #expect(snapshot.mapLocalRule(ahead: added.id, url: url, method: "GET") == nil)
  }

  @Test
  func `the first rule above it that matches the request answers first, however wide it is`() {
    #expect(ahead(among: [rule(1, "*/v1/*"), rule(2, nil), added]) == UUID(1))
    #expect(ahead(among: [rule(1, "*/other"), rule(2, nil), added]) == UUID(2))
    #expect(ahead(among: [rule(1, "*/v1/*", method: "get"), added]) == UUID(1))
  }

  @Test
  func `a rule that doesn't answer this request, or not for good, is not in the way`() {
    var off = rule(1, "*/v1/*")
    off.isEnabled = false
    var once = rule(2, "*/v1/*")
    once.matchLimit = 1
    var waitsForFile = rule(3, "*/v1/*")
    waitsForFile.responseSource = .localFile
    let inOffFolder = rule(4, "*/v1/*")
    let rules = [
      off,
      once,
      waitsForFile,
      inOffFolder,
      rule(5, "*/other"),
      rule(6, "*/v1/*", method: "POST"),
      added,
      rule(7, "*/v1/*"),
    ]

    #expect(ahead(among: rules, inactive: [inOffFolder.id]) == nil)
    #expect(ahead(among: rules) == inOffFolder.id)
  }

  @Test
  func `a rule that wouldn't answer the request itself has none ahead`() {
    let snapshot = RulesSnapshot(mapLocal: [rule(1, "*"), added])
    #expect(snapshot.mapLocalRule(ahead: added.id, url: url, method: "GET")?.id == UUID(1))
    #expect(snapshot.mapLocalRule(ahead: added.id, url: "api.example.com/v1/orders", method: "GET") == nil)
    #expect(snapshot.mapLocalRule(ahead: UUID(8), url: url, method: "GET") == nil)

    var off = added
    off.isEnabled = false
    #expect(ahead(among: [rule(1, "*"), off]) == nil)
  }
}
