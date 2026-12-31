import BreakpointEditorFeature
import ComposableArchitecture
import Foundation
import LensFoundation
import MapLocalEditorFeature
import ProxyEngine
import RewriteEditorFeature
import RuleEditorFeature
import RuleEditorUI
import RulesClient
import Testing
@testable import RulesFeature

@MainActor
struct RulesFeatureTests {
  private let first: BreakpointRule = .init(id: UUID(1), name: "Checkout", matchPattern: "*/checkout")
  private let next: BreakpointRule = .init(id: UUID(2), name: "Login", matchPattern: "*/login")
  private let mock: MapLocalRule = .init(id: UUID(3), name: "Orders", matchPattern: "*/orders", responseSource: .inlineBody)

  @Test
  func `the editor's arm switch and the toolbar's are one, whichever is used`() async {
    let armed = LockIsolated<[Bool]>([])
    let store = makeStore {
      $0.rules.setBreakpointsArmed = { isArmed in armed.withValue { $0.append(isArmed) } }
    }
    await store.send(.ruleTapped(first.id)) {
      $0.breakpointEditor.context = .init(id: UUID(0), spaceId: Space.defaultID, rule: first)
      $0.editor = breakpointEditor(first, id: UUID(0))
      $0.reveal = .init(row: .rule(first.id), count: 1)
    }

    await store.send(.editor(.breakpoint(.armToggled(true)))) {
      $0.snapshot.isBreakpointArmed = true
      $0.editor?.modify(\.breakpoint) { $0.isArmed = true }
    }
    await store.send(.editor(.breakpoint(.armToggled(false))))
    await store.send(.armToggled(false)) {
      $0.snapshot.isBreakpointArmed = false
      $0.editor?.modify(\.breakpoint) { $0.isArmed = false }
    }
    var snapshot = store.state.snapshot
    snapshot.isBreakpointArmed = true
    await store.send(.snapshotLoaded(snapshot)) {
      $0.snapshot.isBreakpointArmed = true
      $0.editor?.modify(\.breakpoint) { $0.isArmed = true }
    }
    await store.finish()
    #expect(armed.value == [true, false])
  }

  @Test
  func `a save closes its editor only when it went through`() async {
    let results = LockIsolated([false, true])
    let saved = LockIsolated<[RuleDraft]>([])
    let store = makeStore {
      $0.rules.saveRule = { draft, isNew, _ in
        #expect(!isNew)
        saved.withValue { $0.append(draft) }
        return results.withValue { $0.removeFirst() } ? SavedRule() : nil
      }
    }
    await store.send(.ruleTapped(first.id)) {
      $0.breakpointEditor.context = .init(id: UUID(0), spaceId: Space.defaultID, rule: first)
      $0.editor = breakpointEditor(first, id: UUID(0))
      $0.reveal = .init(row: .rule(first.id), count: 1)
    }
    var renamed = first
    renamed.name = "Checkout v2"
    await store.send(.editor(.breakpoint(.binding(.set(\.name, "Checkout v2"))))) {
      $0.editor?.modify(\.breakpoint) { $0.name = "Checkout v2" }
      $0.breakpointEditor.hasChanges = true
    }

    await store.send(.editor(.breakpoint(.saveTapped))) {
      $0.editor?.modify(\.breakpoint) { $0.isSaving = true }
      $0.breakpointEditor.isSaving = true
    }
    await store.receive(\.editor.breakpoint.saveFinished) {
      $0.editor?.modify(\.breakpoint) {
        $0.isSaving = false
        $0.saveError = "Could not save this rule. Your changes are still here; try again."
      }
      $0.breakpointEditor.isSaving = false
      $0.reveal = .init(row: .rule(first.id), part: .saveError, count: 2)
    }
    await store.send(.editor(.breakpoint(.saveTapped))) {
      $0.editor?.modify(\.breakpoint) {
        $0.isSaving = true
        $0.saveError = nil
      }
      $0.breakpointEditor.isSaving = true
    }
    await store.receive(\.editor.breakpoint.saveFinished) {
      $0.editor?.modify(\.breakpoint) {
        $0.isSaving = false
        $0.baseline = renamed
      }
      $0.breakpointEditor.isSaving = false
      $0.breakpointEditor.hasChanges = false
    }
    await store.receive(\.editor.breakpoint.delegate.saved) {
      $0.breakpointEditor = RuleEditorNavigation()
      $0.editor = nil
      $0.reveal = .init(row: .rule(first.id), count: 3)
    }
    expectNoDifference(saved.value, [.breakpoint(renamed), .breakpoint(renamed)])
  }

  @Test
  func `a new rule opens an empty editor that saves as new`() async {
    let saved = LockIsolated<[RuleDraft]>([])
    let store = makeStore {
      $0.uuid = .incrementing
      $0.rules.saveRule = { draft, isNew, _ in
        #expect(isNew)
        saved.withValue { $0.append(draft) }
        return SavedRule()
      }
    }

    await store.send(.newRuleTapped(.rewrite)) {
      $0.rewriteEditor.context = .init(id: UUID(0), spaceId: Space.defaultID, rule: nil)
      $0.editor = .rewrite(RewriteEditorFeature.State(rule: nil, spaceId: Space.defaultID, id: UUID(0)))
      $0.reveal = .init(row: .rule(UUID(0)), count: 1)
    }
    #expect(store.state.openRuleID == UUID(0))
    #expect(store.state.model.rows.last?.item == .rule(UUID(0)))
    let retry = RewriteAction(id: UUID(1), type: .setStatusCode, phase: .response, statusCode: 503)
    await store.send(.editor(.rewrite(.binding(.set(\.actions, [retry]))))) {
      $0.editor?.modify(\.rewrite) { $0.actions = [retry] }
      $0.rewriteEditor.hasChanges = true
    }
    let rule = RewriteRule(id: UUID(0), name: "ANY Any URL → Return 503", actions: [retry])
    await store.send(.editor(.rewrite(.saveTapped))) {
      $0.editor?.modify(\.rewrite) { $0.isSaving = true }
      $0.rewriteEditor.isSaving = true
    }
    await store.receive(\.editor.rewrite.saveFinished) {
      $0.editor?.modify(\.rewrite) {
        $0.isSaving = false
        $0.baseline = rule
      }
      $0.rewriteEditor.isSaving = false
      $0.rewriteEditor.hasChanges = false
    }
    await store.receive(\.editor.rewrite.delegate.saved) {
      $0.rewriteEditor = RuleEditorNavigation()
      $0.editor = nil
    }
    #expect(saved.value == [.rewrite(rule)])
  }

  @Test
  func `a Request window rule chip opens the rule once the page has its rules`() async {
    let state = RulesFeature.State()
    let store = TestStore(initialState: state) { RulesFeature() } withDependencies: { $0.uuid = .incrementing }

    await store.send(.focusRule(mock.id)) { $0.pendingFocus = mock.id }
    await store.send(.snapshotLoaded(snapshot)) {
      $0.snapshot = snapshot
      $0.pendingFocus = nil
      $0.mapLocalEditor.context = .init(id: UUID(0), spaceId: Space.defaultID, rule: mock)
      $0.editor = .mapLocal(MapLocalEditorFeature.State(mode: .edit(mock), spaceId: Space.defaultID, id: UUID(0)))
      $0.reveal = .init(row: .rule(mock.id), count: 1)
    }
  }

  @Test
  func `a rule shown from elsewhere opens every closed folder above it and comes into view`() async {
    let outer = RuleTree.Folder(id: UUID(100), name: "Checkout flow", sortOrder: 0)
    let inner = RuleTree.Folder(id: UUID(101), parentFolderID: outer.id, name: "Errors", sortOrder: 0)
    let other = RuleTree.Folder(id: UUID(102), name: "Login flow", sortOrder: 1)
    var state = RulesFeature.State()
    state.snapshot = snapshot
    state.snapshot.tree = RuleTree(
      folders: [outer, inner, other],
      rules: [.init(id: first.id, kind: .breakpoint, folderID: inner.id, sortOrder: 0)],
    )
    state.collapsedFolders = [outer.id, inner.id, other.id]
    let store = TestStore(initialState: state) { RulesFeature() } withDependencies: {
      $0.uuid = .incrementing
      $0.defaultAppStorage = UserDefaults(suiteName: "RulesFeatureTests.\(UUID().uuidString)")!
    }

    await store.send(.focusRule(first.id)) {
      $0.collapsedFolders = [other.id]
      $0.breakpointEditor.context = .init(id: UUID(0), spaceId: Space.defaultID, rule: first)
      $0.editor = breakpointEditor(first, id: UUID(0))
      $0.reveal = .init(row: .rule(first.id), count: 1)
    }
    await store.send(.focusRule(first.id)) { $0.reveal = .init(row: .rule(first.id), count: 2) }
  }

  @Test
  func `the list comes back where each Space left it, with nothing to bring into view`() async {
    let other = UUID(500)
    let store = makeStore()
    await store.send(.focusRule(first.id)) {
      $0.breakpointEditor.context = .init(id: UUID(0), spaceId: Space.defaultID, rule: first)
      $0.editor = breakpointEditor(first, id: UUID(0))
      $0.reveal = .init(row: .rule(first.id), count: 1)
    }
    await store.send(.listDisappeared(spaceID: Space.defaultID, offset: 420)) {
      $0.listOffsets = [Space.defaultID: 420]
      $0.reveal = nil
    }

    var switched = snapshot
    switched.spaceId = other
    await store.send(.snapshotLoaded(switched)) { $0.snapshot = switched }
    await store.send(.focusRule(first.id)) { $0.reveal = .init(row: .rule(first.id), count: 1) }
    await store.send(.listDisappeared(spaceID: Space.defaultID, offset: 96)) {
      $0.listOffsets = [Space.defaultID: 96]
    }
  }

  @Test
  func `a rule's switch switches that rule alone, in its Space`() async {
    let switched = LockIsolated<[UUID: Bool]>([:])
    let store = makeStore {
      $0.rules.setRuleEnabled = { id, isEnabled, space in
        #expect(space == Space.defaultID)
        switched.withValue { $0[id] = isEnabled }
      }
    }

    await store.send(.ruleSwitchTapped(first.id)).finish()
    #expect(switched.value == [first.id: false])
  }

  @Test
  func `a row's switch binding switches the rule`() async {
    let switched = LockIsolated<[UUID: Bool]>([:])
    let store = makeStore {
      $0.rules.setRuleEnabled = { id, isEnabled, _ in switched.withValue { $0[id] = isEnabled } }
    }
    #expect(store.state[isRuleOn: first.id])

    await store.send(.binding(.set(\.[isRuleOn: first.id], false))).finish()
    #expect(switched.value == [first.id: false])
    await store.send(.binding(.set(\.[isRuleOn: next.id], true))).finish()
    #expect(switched.value == [first.id: false])
  }

  @Test(arguments: [false, true])
  func `a viewer switches an open rule where the switches are this Mac's own`(localSwitches: Bool) async {
    let switched = LockIsolated<[Bool]>([])
    let store = makeStore {
      $0.rules.setRuleEnabled = { _, isEnabled, _ in switched.withValue { $0.append(isEnabled) } }
    }
    store.exhaustivity = .off
    var shared = snapshot
    shared.localSwitches = localSwitches
    await store.send(.workspaceAccessChanged(.viewer))
    await store.send(.snapshotLoaded(shared))

    await store.send(.ruleTapped(first.id))
    #expect(store.state.editor?[case: \.breakpoint]?.isReadOnly == true)
    #expect(store.state.editor?[case: \.breakpoint]?.canSwitch == localSwitches)
    await store.send(.editor(.breakpoint(.enabledToggled(false)))).finish()
    #expect(switched.value == (localSwitches ? [false] : []))
  }

  @Test
  func `a folder's switch binding turns the folder off`() async {
    let folder = RuleTree.Folder(id: UUID(30), name: "Staging", sortOrder: 0)
    let switched = LockIsolated<[Bool]>([])
    let store = makeStore {
      $0.rules.setFolderEnabled = { _, isEnabled in
        switched.withValue { $0.append(isEnabled) }
        return true
      }
    }
    await store.send(.snapshotLoaded(withFolder(folder))) { $0.snapshot = withFolder(folder) }

    await store.send(.binding(.set(\.[isFolderOn: folder.id], false)))
    #expect(switched.value == [false])
  }

  @Test
  func `deleting a rule goes through at once and closes its editor`() async {
    let store = makeStore {
      $0.rules.delete = { item, space in
        #expect(item == .rule(mock.id))
        #expect(space == Space.defaultID)
        return true
      }
    }
    await store.send(.ruleTapped(mock.id)) {
      $0.mapLocalEditor.context = .init(id: UUID(0), spaceId: Space.defaultID, rule: mock)
      $0.editor = .mapLocal(MapLocalEditorFeature.State(mode: .edit(mock), spaceId: Space.defaultID, id: UUID(0)))
      $0.reveal = .init(row: .rule(mock.id), count: 1)
    }

    await store.send(.deleteRuleTapped(mock.id))
    await store.receive(\.ruleDeleted) {
      $0.mapLocalEditor = RuleEditorNavigation()
      $0.editor = nil
    }
  }

  @Test
  func `deleting a folder closes an editor inside, and asks only when that has edits`() async {
    let folder = RuleTree.Folder(id: UUID(100), name: "Checkout flow", sortOrder: 0)
    var withFolder = snapshot
    withFolder.tree = RuleTree(
      folders: [folder],
      rules: [.init(id: first.id, kind: .breakpoint, folderID: folder.id, sortOrder: 0)],
    )
    let deleted = LockIsolated<[RuleTree.Item]>([])
    var state = RulesFeature.State()
    state.snapshot = withFolder
    let store = TestStore(initialState: state) { RulesFeature() } withDependencies: {
      $0.uuid = .incrementing
      $0.rules.delete = { item, _ in
        deleted.withValue { $0.append(item) }
        return true
      }
    }
    store.exhaustivity = .off
    await store.send(.ruleTapped(first.id))
    await store.send(.deleteFolderTapped(folder.id)) {
      $0.breakpointEditor = RuleEditorNavigation()
      $0.editor = nil
    }
    await store.finish()
    #expect(store.state.alert == nil)
    #expect(deleted.value == [.folder(folder.id)])

    await store.send(.ruleTapped(first.id))
    await store.send(.editor(.breakpoint(.binding(.set(\.name, "Edited")))))
    await store.send(.deleteFolderTapped(folder.id))
    #expect(store.state.alert.map { String(state: $0.message ?? TextState("")) }
      == "“Edited” in this folder has changes that aren't saved. Undo doesn't bring them back.")
    #expect(deleted.value.count == 1)
    await store.send(.alert(.presented(.deleteFolder(folder.id)))) {
      $0.alert = nil
      $0.editor = nil
    }
    await store.finish()
    #expect(deleted.value.count == 2)
  }

  @Test
  func `deleting a folder while its name is typed keeps the name for Undo`() async {
    let folder = RuleTree.Folder(id: UUID(100), name: "New Folder", sortOrder: 0)
    var withFolder = snapshot
    withFolder.tree = RuleTree(folders: [folder], rules: [])
    let written = LockIsolated<[String]>([])
    var state = RulesFeature.State()
    state.snapshot = withFolder
    state.renamingFolderID = folder.id
    state.renameText = "aa "
    let store = TestStore(initialState: state) { RulesFeature() } withDependencies: {
      $0.rules.renameFolder = { _, name in
        written.withValue { $0.append(name) }
        return true
      }
      $0.rules.delete = { _, _ in
        written.withValue { $0.append("deleted") }
        return true
      }
    }
    await store.send(.deleteFolderTapped(folder.id)) {
      $0.renamingFolderID = nil
    }
    await store.finish()
    #expect(written.value == ["aa", "deleted"])

    await store.send(.renameCommitted(folder.id))
    #expect(written.value == ["aa", "deleted"])
  }

  @Test
  func `what Undo brought back is shown, in a folder that was closed too`() async {
    let folder = RuleTree.Folder(id: UUID(100), name: "Checkout flow", sortOrder: 0)
    var state = RulesFeature.State()
    state.snapshot = snapshot
    state.snapshot.tree = RuleTree(
      folders: [folder],
      rules: [.init(id: first.id, kind: .breakpoint, folderID: folder.id, sortOrder: 0)],
    )
    state.collapsedFolders = [folder.id]
    let store = TestStore(initialState: state) { RulesFeature() } withDependencies: {
      $0.defaultAppStorage = .inMemory
    }
    await store.send(.restored(.rule(first.id))) {
      $0.collapsedFolders = []
      $0.reveal = .init(row: .rule(first.id), count: 1)
    }

    await store.send(.kindFilterTapped(.breakpoint)) { $0.kindFilter = .breakpoint }
    await store.send(.restored(.rule(first.id))) {
      $0.reveal = .init(row: .rule(first.id), count: 2)
    }
    await store.send(.kindFilterTapped(.rewrite)) { $0.kindFilter = .rewrite }
    await store.send(.restored(.rule(first.id))) {
      $0.kindFilter = nil
      $0.reveal = .init(row: .rule(first.id), count: 3)
    }
  }

  @Test
  func `a commit for a folder that isn't being renamed doesn't take another's name`() async {
    var state = RulesFeature.State()
    state.snapshot.tree = RuleTree(
      folders: [
        RuleTree.Folder(id: UUID(100), name: "A", sortOrder: 0),
        RuleTree.Folder(id: UUID(101), name: "B", sortOrder: 1),
      ],
      rules: [],
    )
    state.renamingFolderID = UUID(101)
    state.renameText = "B typed"
    let store = TestStore(initialState: state) { RulesFeature() } withDependencies: {
      $0.rules.renameFolder = { _, _ in
        Issue.record("A must keep its name")
        return false
      }
    }
    await store.send(.renameCommitted(UUID(100)))
  }

  @Test
  func `New Folder clears what would hide the folder, opens those above it and takes its name`() async {
    let outer = RuleTree.Folder(id: UUID(100), name: "Checkout flow", sortOrder: 0)
    let inner = RuleTree.Folder(id: UUID(101), parentFolderID: outer.id, name: "Errors", sortOrder: 0)
    let created = LockIsolated<[String]>([])
    var state = RulesFeature.State()
    state.snapshot.tree = RuleTree(folders: [outer, inner], rules: [])
    state.collapsedFolders = [outer.id, inner.id]
    state.kindFilter = .rewrite
    state.searchText = "orders"
    let store = TestStore(initialState: state) { RulesFeature() } withDependencies: {
      $0.uuid = .incrementing
      $0.defaultAppStorage = UserDefaults(suiteName: "RulesFeatureTests.\(UUID().uuidString)")!
      $0.rules.createFolder = { id, name, parent in
        created.withValue { $0.append("\(id) \(name) \(parent.map { "\($0)" } ?? "root")") }
        return true
      }
    }

    await store.send(.newFolderTapped(parentID: inner.id)) {
      $0.kindFilter = nil
      $0.searchText = ""
      $0.collapsedFolders = []
      $0.reveal = .init(row: .folder(UUID(0)), count: 1)
      $0.renamingFolderID = UUID(0)
      $0.renameText = "New Folder"
    }
    await store.finish()
    expectNoDifference(created.value, ["\(UUID(0)) New Folder \(inner.id)"])
  }

  @Test
  func `a folder that couldn't be made leaves no name to type`() async {
    let store = makeStore { $0.rules.createFolder = { _, _, _ in false } }

    await store.send(.newFolderTapped(parentID: nil)) {
      $0.reveal = .init(row: .folder(UUID(0)), count: 1)
      $0.renamingFolderID = UUID(0)
      $0.renameText = "New Folder"
    }
    await store.receive(\.folderCreationFailed) { $0.renamingFolderID = nil }
  }

  @Test
  func `New Folder keeps the name being typed for another folder`() async {
    let folder = RuleTree.Folder(id: UUID(100), name: "Checkout flow", sortOrder: 0)
    let renamed = LockIsolated<[String]>([])
    var state = RulesFeature.State()
    state.snapshot.tree = RuleTree(folders: [folder], rules: [])
    state.renamingFolderID = folder.id
    state.renameText = "Payments "
    let store = TestStore(initialState: state) { RulesFeature() } withDependencies: {
      $0.uuid = .incrementing
      $0.rules.createFolder = { _, _, _ in true }
      $0.rules.renameFolder = { id, name in
        renamed.withValue { $0.append("\(id) \(name)") }
        return true
      }
    }

    await store.send(.newFolderTapped(parentID: nil)) {
      $0.reveal = .init(row: .folder(UUID(0)), count: 1)
      $0.renamingFolderID = UUID(0)
      $0.renameText = "New Folder"
    }
    await store.send(.renameCommitted(folder.id))
    await store.finish()
    expectNoDifference(renamed.value, ["\(folder.id) Payments"])
  }

  @Test
  func `losing edit access closes editors and stops renaming`() async {
    let store = makeStore()
    await store.send(.ruleTapped(first.id)) {
      $0.breakpointEditor.context = .init(id: UUID(0), spaceId: Space.defaultID, rule: first)
      $0.editor = breakpointEditor(first, id: UUID(0))
      $0.reveal = .init(row: .rule(first.id), count: 1)
    }
    await store.send(.binding(.set(\.renamingFolderID, UUID(100)))) { $0.renamingFolderID = UUID(100) }

    await store.send(.workspaceAccessChanged(.viewer)) {
      $0.access = .viewer
      $0.breakpointEditor = RuleEditorNavigation()
      $0.editor = nil
      $0.renamingFolderID = nil
    }
    await store.send(.ruleSwitchTapped(first.id))
    await store.send(.deleteRuleTapped(first.id))
    await store.send(.newRuleTapped(.breakpoint))
  }

  @Test
  func `Add asks which kind of rule, then opens a new one of the chosen kind`() async {
    let store = makeStore()

    await store.send(.addTapped) { $0.newRuleKind = .breakpoint }
    await store.send(.newRuleKindTapped(.rewrite)) { $0.newRuleKind = .rewrite }
    await store.send(.newRuleConfirmed) {
      $0.newRuleKind = nil
      $0.rewriteEditor.context = .init(id: UUID(0), spaceId: Space.defaultID, rule: nil)
      $0.editor = .rewrite(RewriteEditorFeature.State(rule: nil, spaceId: Space.defaultID, id: UUID(0)))
      $0.reveal = .init(row: .rule(UUID(0)), count: 1)
    }
  }

  @Test
  func `the Add dialog starts on the filtered kind and cancels without a rule`() async {
    let store = makeStore()
    await store.send(.kindFilterTapped(.mapLocal)) { $0.kindFilter = .mapLocal }

    await store.send(.addTapped) { $0.newRuleKind = .mapLocal }
    await store.send(.newRuleCancelled) { $0.newRuleKind = nil }
  }

  @Test
  func `the kind filter toggles and Show All clears it with the search`() async {
    let store = makeStore()
    await store.send(.kindFilterTapped(.rewrite)) { $0.kindFilter = .rewrite }
    await store.send(.kindFilterTapped(.rewrite)) { $0.kindFilter = nil }
    await store.send(.kindFilterTapped(.mapLocal)) { $0.kindFilter = .mapLocal }
    await store.send(.binding(.set(\.searchText, "orders"))) { $0.searchText = "orders" }
    await store.send(.showAllRulesTapped) {
      $0.kindFilter = nil
      $0.searchText = ""
    }
  }

  @Test
  func `a folder closed in one Space stays closed there`() async throws {
    let defaults = try #require(UserDefaults(suiteName: "RulesFeatureTests.\(UUID().uuidString)"))
    let other = UUID(500)
    let store = TestStore(initialState: RulesFeature.State()) { RulesFeature() } withDependencies: {
      $0.defaultAppStorage = defaults
    }

    await store.send(.folderDisclosureTapped(UUID(100))) { $0.collapsedFolders = [UUID(100)] }
    await store.send(.activeSpaceChanged(other)) {
      $0.spaceId = other
      $0.collapsedFolders = []
    }
    await store.send(.activeSpaceChanged(Space.defaultID)) {
      $0.spaceId = Space.defaultID
      $0.collapsedFolders = [UUID(100)]
    }
  }

  @Test(arguments: [RuleTree.Kind.breakpoint, nil])
  func `a chip or a search holds folders open, and a click then changes and saves nothing`(
    kind: RuleTree.Kind?
  ) async throws {
    let defaults = try #require(UserDefaults(suiteName: "RulesFeatureTests.\(UUID().uuidString)"))
    let saved = { defaults.stringArray(forKey: "rules.collapsedFolders.\(Space.defaultID.uuidString)") }
    let folder = RuleTree.Folder(id: UUID(100), name: "Checkout flow", sortOrder: 0)
    var state = RulesFeature.State()
    state.snapshot = withFolder(folder)
    state.kindFilter = kind
    state.searchText = kind == nil ? "checkout" : ""
    state.collapsedFolders = [folder.id]
    let store = TestStore(initialState: state) { RulesFeature() } withDependencies: { $0.defaultAppStorage = defaults }

    await store.send(.folderDisclosureTapped(folder.id))
    #expect(saved() == nil)

    await store.send(.showAllRulesTapped) {
      $0.kindFilter = nil
      $0.searchText = ""
    }
    await store.send(.folderDisclosureTapped(folder.id)) { $0.collapsedFolders = [] }
    #expect(saved() == [])
  }

  @Test
  func `search finds a rule by the title its card shows`() {
    let mock = MapLocalRule(
      id: UUID(7),
      name: "GET api.example.com/users → 200 OK · Inline JSON",
      matchPattern: "api.example.com/users",
      matchMethod: "GET",
      responseSource: .inlineBody,
    )
    var pause = BreakpointRule(id: UUID(8), name: "", matchPattern: "a.com/*", interceptRequest: true)
    pause.name = BreakpointRuleSummary.generatedName(for: pause)
    var state = RulesFeature.State()
    state.snapshot = RulesSnapshot(
      breakpoints: [pause],
      mapLocal: [mock],
      tree: RuleTree(folders: [], rules: [
        .init(id: pause.id, kind: .breakpoint, sortOrder: 0),
        .init(id: mock.id, kind: .mapLocal, sortOrder: 1),
      ]),
    )

    state.searchText = "return 200"
    #expect(state.model.visibleRuleCount == 1)
    state.searchText = "inline json"
    #expect(state.model.visibleRuleCount == 1)
    state.searchText = "pause request"
    #expect(state.model.visibleRuleCount == 1)
    state.searchText = "absent"
    #expect(state.model.visibleRuleCount == 0)
  }

  @Test
  func `an import that fails says why`() async {
    let store = makeStore {
      $0.rules.importFile = { _, _ in .failed("The file holds no rules.") }
    }
    await store.send(.importTapped) { $0.isImporting = true }
    await store.send(.importLoaded(Data("{}".utf8), name: "Empty")) { $0.isImporting = false }
    await store.receive(\.importFinished) { $0.alert = .importFailed("The file holds no rules.") }
  }

  @Test
  func `each failure is titled with what couldn't be done`() async {
    let store = makeStore()
    await store.send(.importFinished(.failed("No access."))) { $0.alert = .importFailed("No access.") }
    #expect(store.state.alert.map { String(state: $0.title) } == "Couldn't Import Rules")
    await store.send(.alert(.dismiss)) { $0.alert = nil }

    await store.send(.specFailed("No access.")) { $0.alert = .specFailed("No access.") }
    #expect(store.state.alert.map { String(state: $0.title) } == "Couldn't Read API Spec")
    await store.send(.alert(.dismiss)) { $0.alert = nil }

    await store.send(.exportFinished(failure: "The disk is full.")) {
      $0.alert = .exportFailed("Lens couldn't save the rules: The disk is full.")
    }
    #expect(store.state.alert.map { String(state: $0.title) } == "Couldn't Export Rules")
  }

  @Test
  func `an imported file's folder comes into view closed, past what would hide it`() async throws {
    let defaults = try #require(UserDefaults(suiteName: "RulesFeatureTests.\(UUID().uuidString)"))
    let folder = RuleTree.Folder(id: UUID(100), name: "Imported – Shop", sortOrder: 1, isEnabled: false)
    var state = RulesFeature.State()
    state.snapshot = withFolder(folder)
    state.kindFilter = .breakpoint
    state.searchText = "checkout"
    let store = TestStore(initialState: state) { RulesFeature() } withDependencies: {
      $0.defaultAppStorage = defaults
      $0.rules.importFile = { _, _ in .imported(folderID: folder.id) }
    }

    await store.send(.importLoaded(Data("{}".utf8), name: "Shop"))
    await store.receive(\.importFinished) {
      $0.collapsedFolders = [folder.id]
      $0.kindFilter = nil
      $0.searchText = ""
      $0.reveal = .init(row: .folder(folder.id), count: 1)
    }
    #expect(
      defaults.stringArray(forKey: "rules.collapsedFolders.\(Space.defaultID.uuidString)") == [folder.id.uuidString]
    )
  }

  @Test
  func `an imported folder that comes later is shown then, unless another Space is by that time`() async {
    let folder = RuleTree.Folder(id: UUID(100), name: "Imported – Shop", sortOrder: 1, isEnabled: false)
    let store = makeStore { $0.defaultAppStorage = .inMemory }

    await store.send(.importFinished(.imported(folderID: folder.id))) {
      $0.collapsedFolders = [folder.id]
      $0.pendingRow = .init(row: .folder(folder.id))
    }
    var armed = snapshot
    armed.isBreakpointArmed = true
    await store.send(.snapshotLoaded(armed)) { $0.snapshot = armed }
    await store.send(.snapshotLoaded(withFolder(folder))) {
      $0.snapshot = withFolder(folder)
      $0.pendingRow = nil
      $0.reveal = .init(row: .folder(folder.id), count: 1)
    }

    let late = UUID(101)
    let other = UUID(500)
    await store.send(.importFinished(.imported(folderID: late))) {
      $0.collapsedFolders = [folder.id, late]
      $0.pendingRow = .init(row: .folder(late))
    }
    await store.send(.activeSpaceChanged(other)) {
      $0.spaceId = other
      $0.collapsedFolders = []
      $0.pendingRow = nil
      $0.reveal = nil
    }
  }

  @Test
  func `an import leaves a rule with edits open`() async {
    let folder = RuleTree.Folder(id: UUID(100), name: "Imported – Shop", sortOrder: 1, isEnabled: false)
    let store = makeStore { $0.defaultAppStorage = .inMemory }
    store.exhaustivity = .off
    await store.send(.snapshotLoaded(withFolder(folder)))
    await store.send(.ruleTapped(first.id))
    await store.send(.editor(.breakpoint(.binding(.set(\.name, "Edited")))))

    await store.send(.importFinished(.imported(folderID: folder.id)))
    #expect(store.state.isOpen(first.id))
    #expect(store.state.hasChanges)
    #expect(store.state.exitQuestion == nil)
    #expect(store.state.reveal?.row == .folder(folder.id))
  }

  @Test
  func `a duplicate is brought into view and selected, once the page has it`() async {
    let copy = BreakpointRule(id: UUID(20), isEnabled: false, name: "Copy of Checkout", matchPattern: "*/checkout")
    var withCopy = snapshot
    withCopy.breakpoints.insert(copy, at: 1)
    withCopy.tree = RuleTree(folders: [], rules: [
      .init(id: first.id, kind: .breakpoint, sortOrder: 0),
      .init(id: copy.id, kind: .breakpoint, sortOrder: 1, isEnabled: false),
      .init(id: next.id, kind: .breakpoint, sortOrder: 2),
      .init(id: mock.id, kind: .mapLocal, sortOrder: 3),
    ])
    let asked = LockIsolated<[UUID]>([])
    let store = makeStore {
      $0.rules.duplicateRule = { id, space in
        #expect(space == Space.defaultID)
        asked.withValue { $0.append(id) }
        return copy.id
      }
    }

    await store.send(.duplicateRuleTapped(first.id))
    await store.receive(\.ruleDuplicated) {
      $0.pendingRow = .init(row: .rule(copy.id), isSelected: true)
    }
    await store.send(.snapshotLoaded(withCopy)) {
      $0.snapshot = withCopy
      $0.pendingRow = nil
      $0.reveal = .init(row: .rule(copy.id), isSelected: true, count: 1)
    }

    await store.send(.duplicateRuleTapped(first.id))
    await store.receive(\.ruleDuplicated) {
      $0.reveal = .init(row: .rule(copy.id), isSelected: true, count: 2)
    }
    expectNoDifference(asked.value, [first.id, first.id])
  }

  @Test
  func `a rule with edits is neither duplicated nor deleted, and in a read-only Space none is`() async {
    let store = makeStore {
      $0.rules.duplicateRule = { _, _ in
        Issue.record("Nothing is to be duplicated")
        return nil
      }
      $0.rules.delete = { _, _ in
        Issue.record("Nothing is to be deleted")
        return false
      }
    }
    store.exhaustivity = .off
    await store.send(.ruleTapped(first.id))
    #expect(store.state.canDuplicateRule(first.id))
    #expect(store.state.canDeleteRule(first.id))

    await store.send(.editor(.breakpoint(.binding(.set(\.name, "Edited")))))
    #expect(!store.state.canDuplicateRule(first.id))
    await store.send(.duplicateRuleTapped(first.id)).finish()
    await store.send(.deleteRuleTapped(first.id)).finish()
    #expect(store.state.canDuplicateRule(next.id))

    await store.send(.workspaceAccessChanged(.viewer))
    await store.send(.duplicateRuleTapped(next.id)).finish()
    await store.send(.deleteRuleTapped(next.id)).finish()
  }

  private var snapshot: RulesSnapshot {
    RulesSnapshot(
      breakpoints: [first, next],
      mapLocal: [mock],
      tree: RuleTree(folders: [], rules: [
        .init(id: first.id, kind: .breakpoint, sortOrder: 0),
        .init(id: next.id, kind: .breakpoint, sortOrder: 1),
        .init(id: mock.id, kind: .mapLocal, sortOrder: 2),
      ]),
    )
  }

  @Test
  func `dragged rows land together, opening a closed folder, and stop at a failed move`() async {
    let folder = RuleTree.Folder(id: UUID(100), name: "Checkout flow", sortOrder: 3)
    var withFolder = snapshot
    withFolder.tree = RuleTree(folders: [folder], rules: [
      .init(id: first.id, kind: .breakpoint, sortOrder: 0),
      .init(id: next.id, kind: .breakpoint, sortOrder: 1),
      .init(id: mock.id, kind: .mapLocal, sortOrder: 2),
    ])
    let moved = LockIsolated<[RuleTree.Item]>([])
    var state = RulesFeature.State()
    state.snapshot = withFolder
    state.collapsedFolders = [folder.id]
    let store = TestStore(initialState: state) { RulesFeature() } withDependencies: {
      $0.defaultAppStorage = UserDefaults(suiteName: "RulesFeatureTests.\(UUID().uuidString)")!
      $0.rules.move = { item, _, _ in
        moved.withValue { $0.append(item) }
        return moved.value.count < 2
      }
    }

    await store.send(.moveItemsRequested([.rule(mock.id), .rule(first.id), .rule(next.id)], folderID: folder.id, index: 0)) {
      $0.collapsedFolders = []
    }
    await store.finish()
    #expect(moved.value == [.rule(first.id), .rule(next.id)])

    await store.send(.moveItemsRequested([.folder(folder.id)], folderID: folder.id, index: 0))
  }

  @Test
  func `ungroup puts a folder's contents in its place, then deletes it`() async {
    let folder = RuleTree.Folder(id: UUID(100), name: "Checkout flow", sortOrder: 1)
    var grouped = snapshot
    grouped.tree = RuleTree(folders: [folder], rules: [
      .init(id: mock.id, kind: .mapLocal, sortOrder: 0),
      .init(id: first.id, kind: .breakpoint, folderID: folder.id, sortOrder: 0),
      .init(id: next.id, kind: .breakpoint, folderID: folder.id, sortOrder: 1),
    ])
    let calls = LockIsolated<[String]>([])
    var state = RulesFeature.State()
    state.snapshot = grouped
    let store = TestStore(initialState: state) { RulesFeature() } withDependencies: {
      $0.rules.move = { item, folderID, index in
        calls.withValue { $0.append("move \(item) \(folderID.map { "\($0)" } ?? "root") \(index)") }
        return true
      }
      $0.rules.deleteFolder = { id in
        calls.withValue { $0.append("delete \(id)") }
        return true
      }
    }

    await store.send(.ungroupTapped(folder.id))
    await store.finish()
    #expect(calls.value == [
      "move \(RuleTree.Item.rule(first.id)) root 1",
      "move \(RuleTree.Item.rule(next.id)) root 2",
      "delete \(folder.id)",
    ])
  }

  @Test
  func `ungroup keeps the folder when a move fails`() async {
    let folder = RuleTree.Folder(id: UUID(100), name: "Checkout flow", sortOrder: 0)
    var grouped = snapshot
    grouped.tree = RuleTree(folders: [folder], rules: [.init(id: first.id, kind: .breakpoint, folderID: folder.id, sortOrder: 0)])
    let deleted = LockIsolated(false)
    var state = RulesFeature.State()
    state.snapshot = grouped
    let store = TestStore(initialState: state) { RulesFeature() } withDependencies: {
      $0.rules.move = { _, _, _ in false }
      $0.rules.deleteFolder = { _ in
        deleted.setValue(true)
        return true
      }
    }

    await store.send(.ungroupTapped(folder.id))
    await store.finish()
    #expect(!deleted.value)
  }

  @Test
  func `new folder from selection takes the first rule's place and names it`() async {
    let calls = LockIsolated<[String]>([])
    let store = makeStore {
      $0.rules.createFolder = { id, name, parent in
        calls.withValue { $0.append("create \(id) \(name) \(parent.map { "\($0)" } ?? "root")") }
        return true
      }
      $0.rules.move = { item, folderID, index in
        calls.withValue { $0.append("move \(item) \(folderID.map { "\($0)" } ?? "root") \(index)") }
        return true
      }
    }

    await store.send(.newFolderFromSelectionTapped([mock.id, next.id])) {
      $0.reveal = .init(row: .folder(UUID(0)), count: 1)
      $0.renameText = "New Folder"
      $0.renamingFolderID = UUID(0)
    }
    await store.finish()
    #expect(calls.value == [
      "create \(UUID(0)) New Folder root",
      "move \(RuleTree.Item.folder(UUID(0))) root 1",
      "move \(RuleTree.Item.rule(next.id)) \(UUID(0)) 0",
      "move \(RuleTree.Item.rule(mock.id)) \(UUID(0)) 1",
    ])
  }

  private func withFolder(_ folder: RuleTree.Folder) -> RulesSnapshot {
    var withFolder = snapshot
    withFolder.tree = RuleTree(folders: [folder], rules: [.init(id: first.id, kind: .breakpoint, sortOrder: 0)])
    return withFolder
  }

  private func makeStore(
    dependencies: @escaping (inout DependencyValues) -> Void = { _ in }
  ) -> TestStoreOf<RulesFeature> {
    var state = RulesFeature.State()
    state.snapshot = snapshot
    return TestStore(initialState: state) {
      RulesFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      dependencies(&$0)
    }
  }

  private func breakpointEditor(_ rule: BreakpointRule?, id: UUID) -> RuleEditor.State {
    .breakpoint(BreakpointEditorFeature.State(rule: rule, spaceId: Space.defaultID, id: id, isArmed: false))
  }
}
