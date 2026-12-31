import AppFeature
import ComposableArchitecture
import CustomDump
import Foundation
import LensDatabase
import LensFoundation
import LensPersistence
import ProxyEngine
import RulesClient
import RulesFeature
import SpaceAccessClient
import SwiftUI
import Testing
import TransactionDetailUI
@testable import Lens
@testable import ToastUI

@MainActor
struct RuleLinksTests {
  private let pause: BreakpointRule = .init(name: "Pause orders")
  private let mock: MapLocalRule = .init(name: "Mock orders", responseSource: .inlineBody, responseBody: "[]")
  private let header: RewriteRule = .init(name: "Debug header")

  private func makeAppState() throws -> AppState {
    let persistence = try PersistenceManager(database: LensDatabase.makeTemporary())
    persistence.ensureDefaultSpace()
    return AppState(persistence: persistence)
  }

  @Test
  func `a rule of any kind is here, in another Space, or deleted`() async throws {
    let appState = try makeAppState()
    let other = appState.createSpace(name: "Work").id
    let ids: Set<UUID> = [pause.id, mock.id, header.id]
    expectNoDifference(appState.rulePlaces(ids), [pause.id: .deleted, mock.id: .deleted, header.id: .deleted])

    #expect(await appState.replaceBreakpointRules([pause], forSpace: Space.defaultID))
    #expect(await appState.replaceMapLocalRules([mock], forSpace: Space.defaultID))
    #expect(await appState.replaceRewriteRules([header], forSpace: Space.defaultID))
    expectNoDifference(
      appState.rulePlaces(ids),
      [pause.id: .activeSpace, mock.id: .activeSpace, header.id: .activeSpace],
    )

    appState.switchSpace(to: other)
    expectNoDifference(
      appState.rulePlaces(ids),
      [pause.id: .otherSpace, mock.id: .otherSpace, header.id: .otherSpace],
    )

    appState.switchSpace(to: Space.defaultID)
    #expect(await appState.deleteRules(.rule(mock.id), inSpace: Space.defaultID))
    expectNoDifference(
      appState.rulePlaces(ids),
      [pause.id: .activeSpace, mock.id: .deleted, header.id: .activeSpace],
    )
  }

  @Test
  func `a rule that is here has its card's switch, which acts at once and on the rule it answers for`() async throws {
    let appState = try makeAppState()
    let other = appState.createSpace(name: "Work").id
    var later = MapLocalRule(name: "No orders", responseSource: .inlineBody, responseBody: "")
    later.isEnabled = false
    #expect(await appState.replaceMapLocalRules([mock, later], forSpace: Space.defaultID))
    #expect(appState.ruleLinks.ruleSwitch(pause.id) == nil)

    let toggle = try #require(appState.ruleLinks.ruleSwitch(later.id))
    #expect(toggle.blockedReason == nil)
    #expect(!toggle.isOn.wrappedValue)
    toggle.isOn.wrappedValue = true
    for _ in 0 ..< 400 where appState.rulesSnapshot.isRuleOn(later.id) != true {
      try await Task.sleep(for: .milliseconds(10))
    }
    #expect(appState.rulesSnapshot.isRuleOn(later.id) == true)
    #expect(appState.rulesSnapshot.isRuleOn(mock.id) == false)
    #expect(appState.ruleLinks.ruleSwitch(later.id)?.isOn.wrappedValue == true)

    appState.switchSpace(to: other)
    #expect(appState.ruleLinks.ruleSwitch(later.id) == nil)
  }

  @Test
  func `a switch that can't be pressed says why`() async throws {
    let appState = try makeAppState()
    let waiting = MapLocalRule(name: "From a file", responseSource: .localFile)
    #expect(await appState.replaceMapLocalRules([waiting], forSpace: Space.defaultID))
    let toggle = try #require(appState.ruleLinks.ruleSwitch(waiting.id))
    #expect(!toggle.isOn.wrappedValue)
    #expect(toggle.blockedReason == "Choose a local file")

    let persistence = try PersistenceManager(database: LensDatabase.makeTemporary())
    persistence.ensureDefaultSpace()
    _ = try persistence.replaceBreakpointRules([pause], forSpace: Space.defaultID)
    let viewer = AppState(
      breakpointRules: [pause],
      persistence: persistence,
      spaceAccess: SpaceAccessClient(access: { _ in .viewer }, requestRefresh: { _ in }),
    )
    let blocked = try #require(viewer.ruleLinks.ruleSwitch(pause.id))
    #expect(blocked.isOn.wrappedValue)
    #expect(blocked.blockedReason == "This shared Space is read-only. Refresh access before making shared changes.")
  }

  @Test
  func `a deleted folder comes back with ⌘Z, with its rules and the engines applying them`() async throws {
    let appState = try makeAppState()
    let space = Space.defaultID
    let folder = UUID()
    #expect(await appState.replaceMapLocalRules([mock], forSpace: space))
    #expect(await appState.replaceBreakpointRules([pause], forSpace: space))
    #expect(await appState.createRuleFolder(id: folder, name: "Orders", parentFolderID: nil))
    #expect(await appState.moveRuleTreeItem(.rule(mock.id), toFolder: folder, at: 0))
    let undoManager = UndoManager()
    appState.rulesUndo.scopeChanged(to: space)
    appState.rulesUndo.pageShown(UUID(), undoManager: undoManager)
    let before = appState.rulesSnapshot

    #expect(await appState.deleteRules(.folder(folder), inSpace: space))
    #expect(appState.activeRules.mapLocal.isEmpty)
    #expect(undoManager.undoMenuItemTitle == "Undo Delete Folder")
    #expect(ToastCenter.shared.queue.toasts.last { $0.topic == .deletedRules }?.message == "Deleted “Orders” and 1 rule")

    undoManager.undo()
    #expect(appState.activeRules.mapLocal.map(\.id) == [mock.id])
    expectNoDifference(appState.rulesSnapshot, before)

    var edited = try #require(appState.activeRules.mapLocal.first)
    edited.name = "Edited"
    #expect(await appState.replaceMapLocalRules([edited], forSpace: space))
    undoManager.redo()
    #expect(appState.activeRules.mapLocal.isEmpty)
    undoManager.undo()
    #expect(appState.activeRules.mapLocal.map(\.name) == ["Edited"])

    #expect(await appState.deleteRules(.rule(pause.id), inSpace: space))
    #expect(undoManager.undoMenuItemTitle == "Undo Delete Rule")
    #expect(ToastCenter.shared.queue.toasts.last { $0.topic == .deletedRules }?.message == "Deleted “Pause orders”")

    #expect(await appState.deleteRuleFolder(id: folder))
    #expect(undoManager.undoMenuItemTitle == "Undo Delete Rule")
  }

  @Test
  func `a rule isn't called deleted while a team's rules can't be read`() throws {
    let appState = try makeAppState()
    appState.teamSpaces = [
      TeamState(id: UUID(), name: "Team", role: .editor, revision: 1, latest: 0, document: nil, members: nil)
    ]
    #expect(appState.rulePlaces([mock.id]) == [mock.id: .otherSpace])

    appState.teamSpaces = []
    #expect(appState.rulePlaces([mock.id]) == [mock.id: .otherSpace])
  }

  @Test
  func `the rules of a team's version applied here aren't deleted ones`() throws {
    let appState = try makeAppState()
    var document = TeamDocument()
    document.mapLocal = [mock]
    document.mapLocal[0].isEnabled = false
    let version = try TeamPin(team: UUID(), name: "Team", version: 1, document: document)
    try #require(appState.persistence).setTeamPin(version, space: Space.defaultID, user: UUID())

    expectNoDifference(
      appState.rulePlaces([mock.id, header.id]),
      [mock.id: .otherSpace, header.id: .deleted],
    )
  }

  @Test
  func `opening a rule goes to Rules with its editor open`() async throws {
    let appState = try makeAppState()
    #expect(await appState.replaceMapLocalRules([mock], forSpace: Space.defaultID))
    appState.selectedSidebarSection = .allTraffic

    appState.ruleLinks.open(mock.id)

    #expect(appState.selectedSidebarSection == .rules)
    #expect(appState.appStore.rules.pendingFocus == mock.id)
  }

  @Test
  func `a toast that outlasts its rule says so and leaves the page alone`() async throws {
    let appState = try makeAppState()
    let other = appState.createSpace(name: "Work").id
    #expect(await appState.replaceMapLocalRules([mock], forSpace: Space.defaultID))
    appState.selectedSidebarSection = .allTraffic
    let links = appState.ruleLinks

    appState.switchSpace(to: other)
    links.open(mock.id)

    #expect(appState.selectedSidebarSection == .allTraffic)
    #expect(appState.appStore.rules.pendingFocus == nil)
    let toast = try #require(ToastCenter.shared.queue.toasts.last { $0.message == "The rule isn't in this Space" })
    #expect(toast.kind == .info)
    ToastCenter.shared.dismiss(toast.id)
  }
}
