import AppFeature
import BreakpointEditorFeature
import ComposableArchitecture
import CustomDump
import Foundation
import LensDatabase
import LensFoundation
import LensMCPServer
import LensPersistence
import ProxyEngine
import RuleEditorFeature
import RulesClient
import RulesFeature
import Testing
@testable import Lens
@testable import ToastUI

@MainActor
struct DuplicateRuleTests {
  private let space: UUID = Space.defaultID
  private let pause: BreakpointRule = .init(name: "Pause orders", matchPattern: "*/orders", interceptResponse: true)
  private let mock: MapLocalRule = .init(
    name: "Mock orders",
    matchPattern: "*/orders",
    matchMethod: "GET",
    responseSource: .inlineBody,
    responseBody: "[]",
    statusCode: 404,
    responseHeaders: [("X-Mock", "1")],
    matchLimit: 2,
  )
  private let header: RewriteRule = .init(
    name: "Debug header",
    matchPattern: "*/orders",
    actions: [RewriteAction(type: .addHeader, headerName: "X-Debug", headerValue: "1")],
  )

  @Test
  func `a copy of any kind of rule goes right under it in its folder, switched off`() async throws {
    let appState = try makeAppState(makePersistence())
    let folder = UUID()
    #expect(await appState.replaceMapLocalRules([mock], forSpace: space))
    #expect(await appState.replaceBreakpointRules([pause], forSpace: space))
    #expect(await appState.replaceRewriteRules([header], forSpace: space))
    #expect(await appState.createRuleFolder(id: folder, name: "Orders", parentFolderID: nil))
    #expect(await appState.moveRuleTreeItem(.rule(mock.id), toFolder: folder, at: 0))
    #expect(await appState.moveRuleTreeItem(.rule(pause.id), toFolder: folder, at: 1))
    #expect(await appState.moveRuleTreeItem(.rule(header.id), toFolder: folder, at: 2))

    let mockCopy = try #require(await appState.duplicateRule(mock.id, inSpace: space))
    let pauseCopy = try #require(await appState.duplicateRule(pause.id, inSpace: space))
    let headerCopy = try #require(await appState.duplicateRule(header.id, inSpace: space))

    expectNoDifference(
      appState.ruleTree.items(in: folder),
      [mock.id, mockCopy, pause.id, pauseCopy, header.id, headerCopy].map(RuleTree.Item.rule),
    )
    let rules = appState.activeRules
    var mocked = try #require(rules.mapLocal.first { $0.id == mockCopy })
    var paused = try #require(rules.breakpoints.first { $0.id == pauseCopy })
    var headed = try #require(rules.rewrite.first { $0.id == headerCopy })
    expectNoDifference(
      [mocked.name, paused.name, headed.name],
      ["Copy of Mock orders", "Copy of Pause orders", "Copy of Debug header"],
    )
    expectNoDifference([mocked.isEnabled, paused.isEnabled, headed.isEnabled], [false, false, false])

    mocked.name = mock.name
    mocked.isEnabled = true
    paused.name = pause.name
    paused.isEnabled = true
    headed.name = header.name
    headed.isEnabled = true
    let copies = [
      AnyRule.mapLocal(mocked).withID(mock.id),
      AnyRule.breakpoint(paused).withID(pause.id),
      AnyRule.rewrite(headed).withID(header.id),
    ]
    expectNoDifference(copies, [.mapLocal(mock), .breakpoint(pause), .rewrite(header)])
    #expect(rules.mapLocal.contains(mock))
    #expect(rules.breakpoints.contains(pause))
    #expect(rules.rewrite.contains(header))
  }

  @Test
  func `a copy answers with the same file and keeps what a spec says of the body`() async throws {
    let persistence = try makePersistence()
    let appState = makeAppState(persistence)
    let file = MapLocalRule(name: "Orders file", matchPattern: "*/orders", responseSource: .localFile)
    let schema = Data(#"{"kind":"object"}"#.utf8)
    #expect(await appState.replaceMapLocalRules([file], forSpace: space))
    #expect(appState.setMapLocalFileBinding("/tmp/orders.json", forRule: file.id, inSpace: space))
    try persistence.setMapLocalSchemas([file.id: schema], forSpace: space)

    let copy = try #require(await appState.duplicateRule(file.id, inSpace: space))

    #expect(appState.activeRules.mapLocal.first { $0.id == copy }?.localPath == "/tmp/orders.json")
    try expectNoDifference(persistence.mapLocalSchemas(forSpace: space), [file.id: schema, copy: schema])
  }

  @Test
  func `a copy applies to the same devices`() async throws {
    let persistence = try makePersistence()
    let appState = makeAppState(persistence)
    let pro = RuleDevice(simulator: TrafficSimulator(udid: "AAAA", name: "iPhone 17 Pro"))
    #expect(await appState.replaceMapLocalRules([mock], forSpace: space))
    #expect(await appState.replaceRewriteRules([header], forSpace: space))
    #expect(await appState.setRuleDevices([pro], for: .rule(mock.id)))
    #expect(await appState.setRuleDevices([], for: .rule(header.id)))

    let mockCopy = try #require(await appState.duplicateRule(mock.id, inSpace: space))
    let headerCopy = try #require(await appState.duplicateRule(header.id, inSpace: space))

    expectNoDifference(
      appState.ruleTree.ruleDevices,
      [mock.id: [pro], mockCopy: [pro], header.id: [], headerCopy: []],
    )
  }

  @Test
  func `⌘Z takes a copy out again, and ⇧⌘Z brings it back as it was by then`() async throws {
    let appState = try makeAppState(makePersistence())
    let undoManager = showPage(of: appState)
    #expect(await appState.replaceBreakpointRules([pause], forSpace: space))
    let before = appState.rulesSnapshot

    let copy = try #require(await appState.duplicateRule(pause.id, inSpace: space))
    #expect(undoManager.undoMenuItemTitle == "Undo Duplicate Rule")
    undoManager.undo()
    expectNoDifference(appState.rulesSnapshot, before)

    #expect(undoManager.redoMenuItemTitle == "Redo Duplicate Rule")
    undoManager.redo()
    expectNoDifference(appState.ruleTree.items(in: nil), [.rule(pause.id), .rule(copy)])

    var edited = appState.activeRules.breakpoints
    edited[1].name = "Pause orders, slow"
    #expect(await appState.replaceBreakpointRules(edited, forSpace: space))
    undoManager.undo()
    expectNoDifference(appState.activeRules.breakpoints, [pause])
    undoManager.redo()
    expectNoDifference(appState.activeRules.breakpoints, edited)
  }

  @Test
  func `⌘Z leaves a copy that has edits, which it couldn't bring back`() async throws {
    let appState = try makeAppState(makePersistence())
    let undoManager = showPage(of: appState)
    #expect(await appState.replaceBreakpointRules([pause], forSpace: space))
    let copy = try #require(await appState.duplicateRule(pause.id, inSpace: space))
    appState.appStore.send(.rules(.snapshotLoaded(appState.rulesSnapshot)))
    appState.appStore.send(.rules(.ruleTapped(copy)))
    appState.appStore.send(.rules(.editor(.breakpoint(.binding(.set(\.name, "Edited"))))))

    undoManager.undo()
    #expect(appState.ruleTree.rule(copy) != nil)
    #expect(appState.appStore.rules.isOpen(copy))
  }

  private func makePersistence() throws -> PersistenceManager {
    let persistence = try PersistenceManager(database: LensDatabase.makeTemporary())
    persistence.ensureDefaultSpace()
    return persistence
  }

  private func makeAppState(_ persistence: PersistenceManager) -> AppState {
    withDependencies {
      $0.uuid = .incrementing
    } operation: {
      AppState(persistence: persistence)
    }
  }

  private func showPage(of appState: AppState) -> UndoManager {
    let undoManager = UndoManager()
    appState.rulesUndo.scopeChanged(to: space)
    appState.rulesUndo.pageShown(UUID(), undoManager: undoManager)
    return undoManager
  }
}
