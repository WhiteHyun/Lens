import Foundation
import LensCoreKit
import LensDatabase
import LensFoundation
import LensMCPProtocol
import LensMCPServer
import LensPersistence
import RulesClient
import SpaceAccessClient
import Testing
@testable import Lens
@testable import ProxyEngine

@MainActor
struct RulesFileTests {
  private let client: ClientIdentity = .init(name: "claude-code", version: "2.1.0")

  private func makeAppState() throws -> AppState {
    let persistence = try PersistenceManager(database: LensDatabase.makeTemporary())
    persistence.ensureDefaultSpace()
    return AppState(persistence: persistence, spaceAccess: .personal)
  }

  private func makeControl(_ appState: AppState) throws -> MCPRuleControl {
    let defaults = try #require(UserDefaults(suiteName: "lens.rulesfile.tests.\(UUID().uuidString)"))
    return MCPRuleControl(
      appState: appState,
      activity: MCPActivityLog(),
      networkApproval: MCPNetworkApproval(defaults: defaults) { _ in nil },
      isControlEnabled: { true },
    )
  }

  private let file: LensRulesFile = .init(items: [
    .folder(.init(name: "Checkout", isEnabled: false, items: [
      .rule(.mapLocal(MapLocalRule(name: "Mock orders", matchPattern: "*/orders", responseSource: .inlineBody)))
    ])),
    .rule(.rewrite(RewriteRule(name: "Trace header", matchPattern: "*"))),
    .rule(.breakpoint(BreakpointRule(isEnabled: false, name: "Pause login", matchPattern: "*/login"))),
  ])

  @Test
  func `export writes the Space's rules in tree order, or one folder`() async throws {
    let appState = try makeAppState()
    let folder = UUID()
    let mock = MapLocalRule(name: "Mock orders", matchPattern: "*/orders", responseSource: .inlineBody)
    let trace = RewriteRule(name: "Trace header", matchPattern: "*")
    #expect(await appState.replaceMapLocalRules([mock], forSpace: appState.activeSpaceId))
    #expect(await appState.replaceRewriteRules([trace], forSpace: appState.activeSpaceId))
    #expect(await appState.createRuleFolder(id: folder, name: "Checkout", parentFolderID: nil))
    #expect(await appState.moveRuleTreeItem(.rule(mock.id), toFolder: folder, at: 0))
    #expect(await appState.moveRuleTreeItem(.folder(folder), toFolder: nil, at: 0))

    let everything = try #require(appState.rulesFile())
    let checkout = try #require(appState.rulesFile(folderID: folder))

    #expect(everything.items == [
      .folder(.init(name: "Checkout", isEnabled: true, items: [.rule(.mapLocal(mock))])),
      .rule(.rewrite(trace)),
    ])
    #expect(checkout.items == [.folder(.init(name: "Checkout", isEnabled: true, items: [.rule(.mapLocal(mock))]))])
    #expect(appState.rulesFile(folderID: UUID()) == nil)
  }

  @Test
  func `import adds copies in a switched-off folder and leaves existing rules alone`() async throws {
    let appState = try makeAppState()
    let mine = RewriteRule(name: "Mine", matchPattern: "*")
    #expect(await appState.replaceRewriteRules([mine], forSpace: appState.activeSpaceId))

    let folderID = try #require(await appState.importRulesFile(file, named: "team.lensrules"))

    let tree = appState.ruleTree
    #expect(tree.folder(folderID)?.name == "Imported – team.lensrules")
    #expect(tree.folder(folderID)?.isEnabled == false)
    #expect(appState.rulesFile(folderID: folderID)?.items.first.map { item -> [String] in
      guard case let .folder(folder) = item else { return [] }
      return folder.items.map { child in
        switch child {
        case let .folder(folder): "folder \(folder.name) \(folder.isEnabled)"
        case let .rule(rule): "\(rule.name) \(rule.isEnabled)"
        }
      }
    } == ["folder Checkout false", "Trace header true", "Pause login false"])
    let imported = try #require(appState.rulesFile(folderID: folderID)).rules
    #expect(Set(imported.map(\.id)).isDisjoint(with: file.rules.map(\.id)))
    let inactive = appState.coordinator.rewriteEngine.inactiveRuleIDs
      .union(appState.coordinator.mapLocalEngine.inactiveRuleIDs)
    #expect(imported.filter(\.isEnabled).allSatisfy { inactive.contains($0.id) })
    #expect(appState.coordinator.rewriteEngine.rules.first { $0.id == mine.id } == mine)
    #expect(tree.parent(of: .rule(mine.id)) == nil)
  }

  @Test
  func `rules and folders for some devices come in with the devices still to be chosen`() async throws {
    let appState = try makeAppState()
    let folder = UUID()
    let mock = MapLocalRule(name: "Mock orders", matchPattern: "*/orders", responseSource: .inlineBody)
    let trace = RewriteRule(name: "Trace header", matchPattern: "*")
    let pro = RuleDevice(simulator: TrafficSimulator(udid: "AAAA", name: "iPhone 17 Pro"))
    #expect(await appState.replaceMapLocalRules([mock], forSpace: appState.activeSpaceId))
    #expect(await appState.replaceRewriteRules([trace], forSpace: appState.activeSpaceId))
    #expect(await appState.createRuleFolder(id: folder, name: "Checkout", parentFolderID: nil))
    #expect(await appState.setRuleDevices([pro], for: .rule(mock.id)))
    #expect(await appState.setRuleDevices([pro], for: .folder(folder)))

    let exported = try #require(appState.rulesFile())
    #expect(exported.limitedRuleIDs == [mock.id])
    #expect(try !String(decoding: exported.encoded(), as: UTF8.self).contains("AAAA"))
    let folderID = try #require(await appState.importRulesFile(exported, named: "team"))

    let tree = appState.ruleTree
    let devices = tree.items(in: folderID).map { item -> [RuleDevice]? in tree.ownDevices(of: item) }
    #expect(devices.count(where: { $0 == [] }) == 2)
    #expect(devices.count(where: { $0 == nil }) == 1)
    #expect(tree.ownDevices(of: .rule(mock.id)) == [pro])
  }

  @Test
  func `a folder exported from one that is for some devices says so itself`() async throws {
    let appState = try makeAppState()
    let outer = UUID()
    let inner = UUID()
    let pro = RuleDevice(simulator: TrafficSimulator(udid: "AAAA", name: "iPhone 17 Pro"))
    #expect(await appState.createRuleFolder(id: outer, name: "Checkout", parentFolderID: nil))
    #expect(await appState.createRuleFolder(id: inner, name: "Errors", parentFolderID: outer))
    #expect(await appState.setRuleDevices([pro], for: .folder(outer)))

    #expect(appState.rulesFile(folderID: inner)?.items == [
      .folder(.init(name: "Errors", isEnabled: true, limitsToDevices: true, items: []))
    ])
  }

  @Test
  func `the page hears which folder an import made, or why there is none`() async throws {
    let appState = try makeAppState()

    let imported = try await appState.importRules(file.encoded(), named: "team")
    let folder = try #require(appState.ruleTree.folderIDs.first { appState.ruleTree.folder($0)?.name == "Imported – team" })
    #expect(imported == .imported(folderID: folder))

    let empty = try await appState.importRules(LensRulesFile(items: []).encoded(), named: "empty")
    #expect(empty == .failed("The file holds no rules."))
    let unreadable = await appState.importRules(Data("rules".utf8), named: "notes")
    #expect(unreadable == .failed(LensRulesFile.ReadError.notARulesFile.description))
  }

  @Test
  func `an agent's import lands inside Agent changes and is logged`() async throws {
    let appState = try makeAppState()
    let control = try makeControl(appState)

    let imported = try await control.importRules(file, name: "team.lensrules", client: client)

    let agentFolder = try #require(appState.ruleTree.agentFolderID)
    #expect(imported.folder.parentID == agentFolder)
    #expect(imported.folder.isEnabled == false)
    #expect(imported.ruleCount == 3)
    #expect(appState.ruleTree.agentRuleIDs.count == 3)
  }
}
