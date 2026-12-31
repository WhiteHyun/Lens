import Foundation
import LensCoreKit
import LensDatabase
import LensFoundation
import LensPersistence
import SpaceAccessClient
import Testing
@testable import Lens
@testable import ProxyEngine

@MainActor
struct RuleFolderEngineTests {
  private let ruleID: UUID = .init()
  private let folderID: UUID = .init()

  private func makeAppState(_ persistence: PersistenceManager? = nil) async throws -> AppState {
    let persistence = try persistence ?? PersistenceManager(database: LensDatabase.makeTemporary())
    persistence.ensureDefaultSpace()
    let appState = AppState(persistence: persistence)
    let rule = MapLocalRule(
      id: ruleID,
      name: "Mock items",
      matchPattern: "*api.example.com/items",
      responseSource: .inlineBody,
      responseBody: "[]",
    )
    #expect(await appState.replaceMapLocalRules([rule], forSpace: appState.activeSpaceId))
    #expect(await appState.createRuleFolder(id: folderID, name: "Checkout", parentFolderID: nil))
    #expect(await appState.moveRuleTreeItem(.rule(ruleID), toFolder: folderID, at: 0))
    return appState
  }

  private func match(_ appState: AppState) -> MapLocalRule? {
    appState.coordinator.mapLocalEngine.matchingRule(fullURL: "api.example.com/items", method: "GET")
  }

  @Test
  func `switching a folder off stops its rules matching, and on brings them back`() async throws {
    let appState = try await makeAppState()
    #expect(match(appState)?.id == ruleID)

    #expect(await appState.setRuleFolderEnabled(id: folderID, isEnabled: false))

    #expect(match(appState) == nil)
    #expect(appState.coordinator.mapLocalEngine.rules.first?.isEnabled == true)

    #expect(await appState.setRuleFolderEnabled(id: folderID, isEnabled: true))

    #expect(match(appState)?.id == ruleID)
  }

  @Test
  func `a folder that is off stays off after the next launch`() async throws {
    let persistence = try PersistenceManager(database: LensDatabase.makeTemporary())
    let appState = try await makeAppState(persistence)
    #expect(await appState.setRuleFolderEnabled(id: folderID, isEnabled: false))

    let relaunched = AppState(
      mapLocalRules: persistence.loadMapLocalRules(forSpace: Space.defaultID),
      persistence: persistence,
    )

    #expect(match(relaunched) == nil)
    #expect(relaunched.coordinator.mapLocalEngine.rules.map(\.id) == [ruleID])
  }

  @Test
  func `a rule for one simulator leaves the others' requests alone`() async throws {
    let persistence = try PersistenceManager(database: LensDatabase.makeTemporary())
    let appState = try await makeAppState(persistence)
    defer { ClientProcessResolver.shared.answersEveryLookup = false }
    let pro = RuleDevice(simulator: TrafficSimulator(udid: "AAAA", name: "iPhone 17 Pro"))
    let duo = RuleDevice(simulator: TrafficSimulator(udid: "BBBB", name: "iPhone Duo"))
    func answers(_ appState: AppState, _ sender: TrafficClientID) -> Bool {
      appState.coordinator.mapLocalEngine
        .matchingRule(fullURL: "api.example.com/items", method: "GET", sentBy: sender) != nil
    }

    #expect(await appState.setRuleDevices([pro], for: .rule(ruleID)))
    #expect(answers(appState, pro.id))
    #expect(!answers(appState, duo.id))
    #expect(!answers(appState, .unknown))
    #expect(ClientProcessResolver.shared.answersEveryLookup)

    #expect(await appState.setRuleDevices([duo], for: .folder(folderID)))
    #expect(!answers(appState, pro.id))
    #expect(answers(appState, duo.id))
    let relaunched = AppState(
      mapLocalRules: persistence.loadMapLocalRules(forSpace: Space.defaultID),
      persistence: persistence,
    )
    #expect(!answers(relaunched, pro.id))
    #expect(answers(relaunched, duo.id))

    #expect(await appState.setRuleDevices(nil, for: .folder(folderID)))
    #expect(answers(appState, pro.id))
    #expect(await appState.setRuleDevices(nil, for: .rule(ruleID)))
    #expect(answers(appState, .unknown))
    #expect(!ClientProcessResolver.shared.answersEveryLookup)
  }

  @Test
  func `somebody who may only view the Space chooses the devices of a limited rule`() async throws {
    let persistence = try PersistenceManager(database: LensDatabase.makeTemporary())
    let owner = try await makeAppState(persistence)
    defer { ClientProcessResolver.shared.answersEveryLookup = false }
    let pro = RuleDevice(simulator: TrafficSimulator(udid: "AAAA", name: "iPhone 17 Pro"))
    #expect(await owner.setRuleDevices([], for: .folder(folderID)))

    let viewer = AppState(
      mapLocalRules: persistence.loadMapLocalRules(forSpace: Space.defaultID),
      persistence: persistence,
      spaceAccess: SpaceAccessClient(access: { _ in .viewer }, requestRefresh: { _ in }),
    )
    #expect(await viewer.setRuleDevices([pro], for: .folder(folderID)))
    #expect(viewer.coordinator.mapLocalEngine
      .matchingRule(fullURL: "api.example.com/items", method: "GET", sentBy: pro.id)?.id == ruleID)

    #expect(await !viewer.setRuleDevices(nil, for: .folder(folderID)))
    #expect(await !viewer.setRuleDevices([pro], for: .rule(ruleID)))
    #expect(viewer.ruleTree.ownDevices(of: .folder(folderID)) == [pro])
    #expect(viewer.ruleTree.ownDevices(of: .rule(ruleID)) == nil)
  }

  @Test
  func `a session snapshot keeps what applied and each rule's folder path`() async throws {
    let appState = try await makeAppState()
    let innerID = UUID()
    let offRuleID = UUID()
    #expect(await appState.createRuleFolder(id: innerID, name: "Errors", parentFolderID: folderID))
    #expect(await appState.moveRuleTreeItem(.rule(ruleID), toFolder: innerID, at: 0))
    #expect(await appState.replaceRewriteRules(
      [RewriteRule(id: offRuleID, name: "Off", actions: [RewriteAction(headerName: "X", headerValue: "1")])],
      forSpace: appState.activeSpaceId,
    ))
    let offFolder = UUID()
    #expect(await appState.createRuleFolder(id: offFolder, name: "Parked", parentFolderID: nil))
    #expect(await appState.moveRuleTreeItem(.rule(offRuleID), toFolder: offFolder, at: 0))
    #expect(await appState.setRuleFolderEnabled(id: offFolder, isEnabled: false))

    let snapshot = appState.currentRuleSnapshot()

    #expect(snapshot.mapLocalRules.map(\.id) == [ruleID])
    #expect(snapshot.rewriteRules.isEmpty)
    #expect(snapshot.folderPaths == [ruleID: "Checkout/Errors"])
  }

  @Test
  func `snapshots saved before folders still open`() throws {
    let legacy = Data(#"{"rewriteRules":[],"mapLocalRules":[],"breakpointRules":[]}"#.utf8)

    let decoded = try JSONDecoder().decode(CapturedRuleSet.self, from: legacy)

    #expect(decoded.isEmpty)
    #expect(decoded.folderPaths.isEmpty)
  }
}
