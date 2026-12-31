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
struct RuleEditorExitTests {
  private nonisolated static let everyExit: [RuleEditorExit] = [
    .close,
    .openRule(UUID(3)),
    .newRule(.rewrite),
    .leaveSpace(.switchSpace(UUID(50))),
    .leaveSpace(.quit),
  ]

  private let first: BreakpointRule = .init(id: UUID(1), name: "Checkout", matchPattern: "*/checkout")
  private let mock: MapLocalRule = .init(id: UUID(3), name: "Orders", matchPattern: "*/orders", responseSource: .inlineBody)
  private var renamed: BreakpointRule {
    var rule = first
    rule.name = "Checkout v2"
    return rule
  }

  @Test(arguments: everyExit)
  func `every way out of an edited rule asks first, and Cancel leaves it as it was`(exit: RuleEditorExit) async {
    let stayed = LockIsolated<[SpaceExit]>([])
    let store = makeStore(editedState) {
      $0.rules.stay = { exit in stayed.withValue { $0.append(exit) } }
    }

    await store.send(action(for: exit)) {
      $0.pendingExit = exit
      $0.exitQuestion = .saveChanges(to: .breakpoint(edited))
    }
    await store.send(.exitQuestion(.dismiss)) {
      $0.pendingExit = nil
      $0.exitQuestion = nil
    }
    await store.finish()
    if case let .leaveSpace(exit) = exit {
      expectNoDifference(stayed.value, [exit])
    } else {
      expectNoDifference(stayed.value, [])
    }
  }

  @Test(arguments: everyExit)
  func `a rule without edits gives way at once`(exit: RuleEditorExit) async {
    let left = LockIsolated<[SpaceExit]>([])
    let store = makeStore(openState) {
      $0.rules.leave = { exit in left.withValue { $0.append(exit) } }
    }
    store.exhaustivity = .off

    await store.send(action(for: exit)) { $0.exitQuestion = nil }
    await store.finish()

    #expect(store.state.pendingExit == nil)
    switch exit {
    case .close: #expect(store.state.editor == nil)
    case let .openRule(id): #expect(store.state.openRuleID == id)
    case .newRule: #expect(store.state.rewriteEditor.context?.rule == nil && store.state.openRuleID == UUID(0))
    case let .leaveSpace(exit): expectNoDifference(left.value, [exit])
    }
  }

  @Test
  func `closing from the editor asks like a click on its header`() async {
    let store = makeStore(editedState)

    await store.send(.editor(.breakpoint(.closeTapped)))
    await store.receive(\.editor.breakpoint.delegate.closeRequested) {
      $0.pendingExit = .close
      $0.exitQuestion = .saveChanges(to: .breakpoint(edited))
    }
    await store.send(.exitQuestion(.presented(.discard))) {
      $0.exitQuestion = nil
      $0.pendingExit = nil
      $0.breakpointEditor = RuleEditorNavigation()
      $0.editor = nil
      $0.reveal = .init(row: .rule(first.id), count: 1)
    }
  }

  @Test
  func `a rule shown from elsewhere asks first too`() async {
    let store = makeStore(editedState)

    await store.send(.focusRule(mock.id)) {
      $0.pendingExit = .openRule(mock.id)
      $0.exitQuestion = .saveChanges(to: .breakpoint(edited))
    }
  }

  @Test
  func `what was asked for last is what happens`() async {
    let left = LockIsolated<[SpaceExit]>([])
    let store = makeStore(editedState) {
      $0.rules.leave = { exit in left.withValue { $0.append(exit) } }
    }

    await store.send(.ruleTapped(mock.id)) {
      $0.pendingExit = .openRule(mock.id)
      $0.exitQuestion = .saveChanges(to: .breakpoint(edited))
    }
    await store.send(.leaveRequested(.quit)) { $0.pendingExit = .leaveSpace(.quit) }
    await store.send(.exitQuestion(.presented(.discard))) {
      $0.exitQuestion = nil
      $0.pendingExit = nil
      $0.exitGoneOn = .quit
      $0.breakpointEditor = RuleEditorNavigation()
      $0.editor = nil
    }
    await store.finish()
    expectNoDifference(left.value, [.quit])
  }

  @Test
  func `Save on the way to a rule of another kind saves this one and opens that one`() async {
    let saved = LockIsolated<[RuleDraft]>([])
    let store = makeStore(editedState) {
      $0.rules.saveRule = { draft, isNew, _ in
        #expect(!isNew)
        saved.withValue { $0.append(draft) }
        return SavedRule()
      }
    }

    await store.send(.ruleTapped(mock.id)) {
      $0.pendingExit = .openRule(mock.id)
      $0.exitQuestion = .saveChanges(to: .breakpoint(edited))
    }
    await store.send(.exitQuestion(.presented(.save))) { $0.exitQuestion = nil }
    await store.receive(\.editor.breakpoint.saveTapped) {
      $0.editor?.modify(\.breakpoint) { $0.isSaving = true }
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
      $0.pendingExit = nil
      $0.breakpointEditor = RuleEditorNavigation()
      $0.mapLocalEditor.context = .init(id: UUID(0), spaceId: Space.defaultID, rule: mock)
      $0.editor = .mapLocal(MapLocalEditorFeature.State(mode: .edit(mock), spaceId: Space.defaultID, id: UUID(0)))
      $0.reveal = .init(row: .rule(mock.id), count: 1)
    }
    expectNoDifference(saved.value, [.breakpoint(renamed)])
  }

  @Test
  func `Discard on the way to a new rule opens it empty`() async {
    let store = makeStore(editedState)

    await store.send(.newRuleTapped(.rewrite)) {
      $0.pendingExit = .newRule(.rewrite)
      $0.exitQuestion = .saveChanges(to: .breakpoint(edited))
    }
    await store.send(.exitQuestion(.presented(.discard))) {
      $0.exitQuestion = nil
      $0.pendingExit = nil
      $0.breakpointEditor = RuleEditorNavigation()
      $0.rewriteEditor.context = .init(id: UUID(0), spaceId: Space.defaultID, rule: nil)
      $0.editor = .rewrite(RewriteEditorFeature.State(rule: nil, spaceId: Space.defaultID, id: UUID(0)))
      $0.reveal = .init(row: .rule(UUID(0)), count: 1)
    }
  }

  @Test
  func `a save that fails on the way keeps the rule open, and nothing else happens`() async {
    let store = makeStore(editedState) {
      $0.rules.saveRule = { _, _, _ in nil }
    }

    await store.send(.ruleTapped(mock.id)) {
      $0.pendingExit = .openRule(mock.id)
      $0.exitQuestion = .saveChanges(to: .breakpoint(edited))
    }
    await store.send(.exitQuestion(.presented(.save))) { $0.exitQuestion = nil }
    await store.receive(\.editor.breakpoint.saveTapped) {
      $0.editor?.modify(\.breakpoint) { $0.isSaving = true }
      $0.breakpointEditor.isSaving = true
    }
    await store.receive(\.editor.breakpoint.saveFinished) {
      $0.editor?.modify(\.breakpoint) {
        $0.isSaving = false
        $0.saveError = "Could not save this rule. Your changes are still here; try again."
      }
      $0.breakpointEditor.isSaving = false
      $0.pendingExit = nil
      $0.reveal = .init(row: .rule(first.id), part: .saveError, count: 1)
    }
  }

  @Test(arguments: [SpaceExit.switchSpace(UUID(50)), .quit])
  func `Save before another Space or quitting goes on once the rule is saved, which stays open`(
    exit: SpaceExit
  ) async {
    let left = LockIsolated<[SpaceExit]>([])
    let store = makeStore(editedState) {
      $0.rules.saveRule = { _, _, _ in
        #expect(left.value.isEmpty)
        return SavedRule()
      }
      $0.rules.leave = { exit in left.withValue { $0.append(exit) } }
    }

    await store.send(.leaveRequested(exit)) {
      $0.pendingExit = .leaveSpace(exit)
      $0.exitQuestion = .saveChanges(to: .breakpoint(edited))
    }
    await store.send(.exitQuestion(.presented(.save))) { $0.exitQuestion = nil }
    await store.receive(\.editor.breakpoint.saveShortcutPressed) {
      $0.editor?.modify(\.breakpoint) { $0.inPlaceSave.sent = renamed }
    }
    await store.receive(\.editor.breakpoint.inPlaceSaveFinished) {
      $0.editor?.modify(\.breakpoint) {
        $0.inPlaceSave.sent = nil
        $0.inPlaceSave.savedCount = 1
        $0.baseline = renamed
      }
      $0.breakpointEditor.hasChanges = false
    }
    await store.receive(\.editor.breakpoint.delegate.savedInPlace) {
      $0.breakpointEditor.context?.rule = renamed
      $0.pendingExit = nil
      $0.exitGoneOn = exit
    }
    await store.finish()
    expectNoDifference(left.value, [exit])
  }

  @Test
  func `a save that fails before quitting stays in Lens and shows the rule`() async {
    let shown = LockIsolated<[SpaceExit]>([])
    let stayed = LockIsolated<[SpaceExit]>([])
    let store = makeStore(editedState) {
      $0.rules.saveRule = { _, _, _ in nil }
      $0.rules.showPage = { exit in shown.withValue { $0.append(exit) } }
      $0.rules.stay = { exit in stayed.withValue { $0.append(exit) } }
    }
    store.exhaustivity = .off

    await store.send(.leaveRequested(.quit))
    await store.send(.exitQuestion(.presented(.save)))
    await store.receive(\.editor.breakpoint.inPlaceSaveFinished) {
      $0.pendingExit = nil
      $0.reveal = .init(row: .rule(first.id), part: .saveError, count: 1)
    }
    await store.finish()

    expectNoDifference(shown.value, [.quit])
    expectNoDifference(stayed.value, [.quit])
    #expect(store.state.hasChanges)
    #expect(store.state.openRuleID == first.id)
  }

  enum Ending: CaseIterable {
    case anotherSpace
    case anotherRule
    case newRule
    case spaceChanged
    case spaceUnavailable
    case ruleDeleted
  }

  @Test(arguments: Ending.allCases)
  func `quitting is given up once when something else ends its question`(ending: Ending) async {
    let stayed = LockIsolated<[SpaceExit]>([])
    let store = makeStore(editedState) {
      $0.rules.stay = { exit in stayed.withValue { $0.append(exit) } }
    }
    store.exhaustivity = .off

    await store.send(.leaveRequested(.quit)) { $0.pendingExit = .leaveSpace(.quit) }
    await store.send(.leaveRequested(.quit))
    switch ending {
    case .anotherSpace: await store.send(.leaveRequested(.switchSpace(UUID(50))))
    case .anotherRule: await store.send(.ruleTapped(mock.id))
    case .newRule: await store.send(.newRuleTapped(.rewrite))
    case .spaceChanged: await store.send(.activeSpaceChanged(UUID(50)))
    case .spaceUnavailable: await store.send(.workspaceAccessChanged(.unavailable))
    case .ruleDeleted: await store.send(.ruleDeleted(first.id))
    }
    if store.state.exitQuestion != nil {
      await store.send(.exitQuestion(.dismiss))
    }
    await store.finish()

    #expect(store.state.heldExit == nil)
    expectNoDifference(stayed.value.filter { $0 == .quit }, [.quit])
  }

  @Test
  func `quitting given up after it went on once is said again`() async {
    let left = LockIsolated<[SpaceExit]>([])
    let stayed = LockIsolated<[SpaceExit]>([])
    let store = makeStore(openState) {
      $0.rules.leave = { exit in left.withValue { $0.append(exit) } }
      $0.rules.stay = { exit in stayed.withValue { $0.append(exit) } }
    }
    store.exhaustivity = .off

    await store.send(.leaveRequested(.quit))
    await store.send(.editor(.breakpoint(.binding(.set(\.name, "Checkout v2")))))
    await store.send(.leaveRequested(.quit))
    await store.send(.exitQuestion(.dismiss))
    await store.finish()

    expectNoDifference(left.value, [.quit])
    expectNoDifference(stayed.value, [.quit])
  }

  @Test(arguments: [
    (SpaceExit.switchSpace(UUID(50)), "Lens switches Spaces as soon as they're saved."),
    (.quit, "Lens quits as soon as they're saved."),
  ])
  func `a save that takes its time says what waits for it, which then goes on by itself`(
    exit: SpaceExit,
    message: String,
  ) async {
    let clock = TestClock()
    let left = LockIsolated<[SpaceExit]>([])
    let (answers, answer) = AsyncStream.makeStream(of: Bool.self)
    let store = makeStore(editedState) {
      $0.continuousClock = clock
      $0.rules.saveRule = Self.saveRule(answers)
      $0.rules.leave = { exit in left.withValue { $0.append(exit) } }
    }
    store.exhaustivity = .off

    await store.send(.leaveRequested(exit))
    await store.send(.exitQuestion(.presented(.save))) { $0.exitQuestion = nil }
    await clock.advance(by: .milliseconds(999))
    #expect(store.state.exitQuestion == nil)
    await clock.advance(by: .milliseconds(1))
    await store.receive(\.saveTookLong)
    let question = store.state.exitQuestion
    expectNoDifference(question.map { String(state: $0.title) }, "Saving changes to “Checkout v2”…")
    expectNoDifference(question?.message.map { String(state: $0) }, message)

    answer.yield(true)
    await store.receive(\.editor.breakpoint.delegate.savedInPlace) {
      $0.exitQuestion = nil
      $0.pendingExit = nil
    }
    await store.finish()
    expectNoDifference(left.value, [exit])
  }

  @Test
  func `Cancel while Lens waits for a save stays, with the rule saved`() async {
    let clock = TestClock()
    let stayed = LockIsolated<[SpaceExit]>([])
    let (answers, answer) = AsyncStream.makeStream(of: Bool.self)
    let store = makeStore(editedState) {
      $0.continuousClock = clock
      $0.rules.saveRule = Self.saveRule(answers)
      $0.rules.stay = { exit in stayed.withValue { $0.append(exit) } }
    }
    store.exhaustivity = .off

    await store.send(.editor(.breakpoint(.saveShortcutPressed)))
    await store.send(.leaveRequested(.quit))
    await clock.advance(by: .seconds(1))
    await store.receive(\.saveTookLong)
    await store.send(.exitQuestion(.dismiss)) {
      $0.exitQuestion = nil
      $0.pendingExit = nil
    }
    answer.yield(true)
    await store.receive(\.editor.breakpoint.delegate.savedInPlace)
    await store.finish()

    expectNoDifference(stayed.value, [.quit])
    #expect(store.state.openRuleID == first.id)
    #expect(!store.state.hasChanges)
  }

  @Test
  func `edits that a slow save didn't have are asked about in the wait's place`() async {
    let clock = TestClock()
    let (answers, answer) = AsyncStream.makeStream(of: Bool.self)
    let store = makeStore(editedState) {
      $0.continuousClock = clock
      $0.rules.saveRule = Self.saveRule(answers)
    }
    store.exhaustivity = .off

    await store.send(.editor(.breakpoint(.saveShortcutPressed)))
    await store.send(.leaveRequested(.switchSpace(UUID(50))))
    await store.send(.editor(.breakpoint(.binding(.set(\.name, "Checkout v3")))))
    await clock.advance(by: .seconds(1))
    await store.receive(\.saveTookLong)
    answer.yield(true)
    await store.receive(\.editor.breakpoint.delegate.savedInPlace)

    #expect(store.state.pendingExit == .leaveSpace(.switchSpace(UUID(50))))
    expectNoDifference(store.state.exitQuestion.map { String(state: $0.title) }, "Save changes to “Checkout v3”?")
  }

  @Test
  func `Discard before another Space closes the rule and goes on`() async {
    let left = LockIsolated<[SpaceExit]>([])
    let store = makeStore(editedState) {
      $0.rules.leave = { exit in left.withValue { $0.append(exit) } }
    }
    store.exhaustivity = .off

    await store.send(.leaveRequested(.switchSpace(UUID(50))))
    await store.send(.exitQuestion(.presented(.discard))) { $0.editor = nil }
    await store.finish()
    expectNoDifference(left.value, [.switchSpace(UUID(50))])
  }

  @Test
  func `a Space that changes by itself takes the rule and its question with it`() async {
    let store = makeStore(editedState)
    store.exhaustivity = .off

    await store.send(.ruleTapped(mock.id))
    await store.send(.activeSpaceChanged(UUID(50))) {
      $0.editor = nil
      $0.exitQuestion = nil
      $0.pendingExit = nil
    }
  }

  @Test
  func `⌘S keeps the same editor open, and the rules coming back after it are no edit`() async {
    let store = makeStore(editedState) {
      $0.rules.saveRule = { _, _, _ in SavedRule() }
    }

    await store.send(.editor(.breakpoint(.saveShortcutPressed))) {
      $0.editor?.modify(\.breakpoint) { $0.inPlaceSave.sent = renamed }
    }
    await store.receive(\.editor.breakpoint.inPlaceSaveFinished) {
      $0.editor?.modify(\.breakpoint) {
        $0.inPlaceSave.sent = nil
        $0.inPlaceSave.savedCount = 1
        $0.baseline = renamed
      }
      $0.breakpointEditor.hasChanges = false
    }
    await store.receive(\.editor.breakpoint.delegate.savedInPlace) {
      $0.breakpointEditor.context?.rule = renamed
    }

    var reloaded = snapshot
    reloaded.breakpoints = [renamed]
    await store.send(.snapshotLoaded(reloaded)) { $0.snapshot = reloaded }
    #expect(store.state.editor?.id == UUID(100))
    #expect(!store.state.holdsExit)

    await store.send(.ruleTapped(first.id)) {
      $0.breakpointEditor = RuleEditorNavigation()
      $0.editor = nil
      $0.reveal = .init(row: .rule(first.id), count: 1)
    }
  }

  @Test
  func `a rule that can't be saved is shown at what is in the way, each time`() async {
    var state = editedState
    state.editor?.modify(\.breakpoint) {
      $0.matchMode = .regex
      $0.matchPattern = "("
    }
    let store = makeStore(state)

    await store.send(.editor(.breakpoint(.saveShortcutPressed))) {
      $0.editor?.modify(\.breakpoint) { $0.inPlaceSave.blockedCount = 1 }
      $0.reveal = .init(row: .rule(first.id), part: .field(.pattern), count: 1)
    }
    await store.send(.editor(.breakpoint(.saveTapped))) {
      $0.editor?.modify(\.breakpoint) { $0.inPlaceSave.blockedCount = 2 }
      $0.reveal = .init(row: .rule(first.id), part: .field(.pattern), count: 2)
    }
  }

  @Test
  func `a save that fails is shown at what it has to say`() async {
    let store = makeStore(editedState) {
      $0.rules.saveRule = { _, _, _ in nil }
    }

    await store.send(.editor(.breakpoint(.saveShortcutPressed))) {
      $0.editor?.modify(\.breakpoint) { $0.inPlaceSave.sent = renamed }
    }
    await store.receive(\.editor.breakpoint.inPlaceSaveFinished) {
      $0.editor?.modify(\.breakpoint) {
        $0.inPlaceSave.sent = nil
        $0.saveError = "Could not save this rule. Your changes are still here; try again."
      }
      $0.reveal = .init(row: .rule(first.id), part: .saveError, count: 1)
    }
  }

  @Test
  func `a new rule keeps its card, at the end of the list, from its first ⌘S on`() async {
    var state = RulesFeature.State()
    state.snapshot = snapshot
    let store = makeStore(state) {
      $0.rules.saveRule = { _, _, _ in SavedRule() }
    }
    store.exhaustivity = .off

    await store.send(.newRuleTapped(.breakpoint))
    #expect(store.state.model.rows.last?.item == .rule(UUID(0)))
    await store.send(.editor(.breakpoint(.saveShortcutPressed)))
    await store.receive(\.editor.breakpoint.delegate.savedInPlace)

    let saved = store.state.breakpointEditor.context?.rule
    #expect(saved?.id == UUID(0))
    var reloaded = snapshot
    reloaded.breakpoints.append(contentsOf: [saved].compactMap(\.self))
    reloaded.tree = RuleTree(folders: [], rules: [
      .init(id: first.id, kind: .breakpoint, sortOrder: 0),
      .init(id: mock.id, kind: .mapLocal, sortOrder: 1),
      .init(id: UUID(0), kind: .breakpoint, sortOrder: 2),
    ])
    let rows = store.state.model.rows.map(\.item)
    await store.send(.snapshotLoaded(reloaded))
    #expect(store.state.openRuleID == UUID(0))
    expectNoDifference(store.state.model.rows.map(\.item), rows)
  }

  @Test
  func `a click elsewhere while ⌘S saves all of it waits for that, and asks nothing`() async {
    let (answers, answer) = AsyncStream.makeStream(of: Bool.self)
    let store = makeStore(editedState) {
      $0.rules.saveRule = Self.saveRule(answers)
    }
    store.exhaustivity = .off

    await store.send(.editor(.breakpoint(.saveShortcutPressed)))
    await store.send(.ruleTapped(mock.id)) {
      $0.pendingExit = .openRule(mock.id)
      $0.exitQuestion = nil
    }
    answer.yield(true)
    await store.receive(\.editor.breakpoint.delegate.savedInPlace) {
      $0.pendingExit = nil
      $0.mapLocalEditor.context = .init(id: UUID(0), spaceId: Space.defaultID, rule: mock)
    }
    #expect(store.state.openRuleID == mock.id)
    #expect(store.state.exitQuestion == nil)
  }

  @Test
  func `anything typed during that save is asked about once it is over`() async {
    let (answers, answer) = AsyncStream.makeStream(of: Bool.self)
    let store = makeStore(editedState) {
      $0.rules.saveRule = Self.saveRule(answers)
    }
    store.exhaustivity = .off

    await store.send(.editor(.breakpoint(.saveShortcutPressed)))
    await store.send(.leaveRequested(.quit)) {
      $0.pendingExit = .leaveSpace(.quit)
      $0.exitQuestion = nil
    }
    await store.send(.editor(.breakpoint(.binding(.set(\.name, "Checkout v3")))))
    answer.yield(true)
    await store.receive(\.editor.breakpoint.delegate.savedInPlace)

    #expect(store.state.pendingExit == .leaveSpace(.quit))
    expectNoDifference(store.state.exitQuestion.map { String(state: $0.title) }, "Save changes to “Checkout v3”?")
  }

  @Test
  func `a rule put back as it was while ⌘S saves it is asked about, and Save saves it so`() async {
    let (answers, answer) = AsyncStream.makeStream(of: Bool.self)
    let saved = LockIsolated<[RuleDraft]>([])
    let store = makeStore(editedState) {
      let save = Self.saveRule(answers)
      $0.rules.saveRule = { draft, isNew, spaceID in
        saved.withValue { $0.append(draft) }
        return await save(draft, isNew, spaceID)
      }
    }
    store.exhaustivity = .off

    await store.send(.editor(.breakpoint(.saveShortcutPressed)))
    await store.send(.editor(.breakpoint(.binding(.set(\.name, first.name)))))
    #expect(!store.state.hasChanges)
    await store.send(.ruleTapped(mock.id)) { $0.pendingExit = .openRule(mock.id) }
    expectNoDifference(store.state.exitQuestion.map { String(state: $0.title) }, "Save changes to “Checkout”?")

    await store.send(.exitQuestion(.presented(.save)))
    answer.yield(true)
    answer.yield(true)
    await store.receive(\.editor.breakpoint.delegate.saved) { $0.pendingExit = nil }
    #expect(store.state.openRuleID == mock.id)
    expectNoDifference(saved.value, [.breakpoint(renamed), .breakpoint(first)])
  }

  @Test
  func `a tap on the header while Save Rule saves doesn't close a rule that wasn't saved`() async {
    let (answers, answer) = AsyncStream.makeStream(of: Bool.self)
    let store = makeStore(editedState) {
      $0.rules.saveRule = Self.saveRule(answers)
    }
    store.exhaustivity = .off

    await store.send(.editor(.breakpoint(.saveTapped)))
    await store.send(.ruleTapped(first.id)) {
      $0.pendingExit = .close
      $0.exitQuestion = nil
    }
    answer.yield(false)
    await store.receive(\.editor.breakpoint.saveFinished) { $0.pendingExit = nil }
    #expect(store.state.openRuleID == first.id)
    #expect(store.state.hasChanges)
  }

  @Test
  func `a rule deleted on another Mac closes, unless it holds edits`() async {
    var without = snapshot
    without.breakpoints = []
    without.tree = RuleTree(folders: [], rules: [.init(id: mock.id, kind: .mapLocal, sortOrder: 1)])

    let clean = makeStore(openState)
    await clean.send(.snapshotLoaded(without)) {
      $0.snapshot = without
      $0.breakpointEditor = RuleEditorNavigation()
      $0.editor = nil
    }

    let edited = makeStore(editedState)
    await edited.send(.snapshotLoaded(without)) {
      $0.snapshot = without
      $0.reveal = .init(row: .rule(first.id), count: 1)
    }
    expectNoDifference(edited.state.model.rows.map(\.item), [.rule(mock.id), .rule(first.id)])
    await edited.send(.snapshotLoaded(without))
  }

  @Test
  func `a Map Local rule changed elsewhere opens again as it is now, unless it holds edits`() async {
    var changed = snapshot
    changed.mapLocal[0].statusCode = 503
    changed.mapLocal[0].isEnabled = false
    let now = changed.mapLocal[0]

    let clean = makeStore(openMockState)
    await clean.send(.snapshotLoaded(changed)) {
      $0.snapshot = changed
      $0.mapLocalEditor.context = .init(id: UUID(0), spaceId: Space.defaultID, rule: now)
      $0.editor = .mapLocal(MapLocalEditorFeature.State(mode: .edit(now), spaceId: Space.defaultID, id: UUID(0)))
    }
    await clean.send(.snapshotLoaded(changed))

    var state = openMockState
    state.mapLocalEditor.hasChanges = true
    state.editor?.modify(\.mapLocal) { $0.draft.statusCode = "404" }
    let edited = makeStore(state)
    await edited.send(.snapshotLoaded(changed)) {
      $0.snapshot = changed
      $0.editor?.modify(\.mapLocal) { $0.followSwitch(in: changed) }
    }
    #expect(edited.state.editor?[case: \.mapLocal]?.draft.statusCode == "404")
    #expect(edited.state.editor?[case: \.mapLocal]?.draft.makeRule().isEnabled == false)
  }

  @Test
  func `an open rule's switch acts at once and is no edit`() async {
    let switched = LockIsolated<[Bool]>([])
    let store = makeStore(openMockState) {
      $0.rules.setRuleEnabled = { id, isEnabled, space in
        #expect(id == UUID(3))
        #expect(space == Space.defaultID)
        switched.withValue { $0.append(isEnabled) }
      }
    }
    await store.send(.editor(.mapLocal(.enabledToggled(false)))).finish()
    #expect(switched.value == [false])

    var off = snapshot
    off.mapLocal[0].isEnabled = false
    await store.send(.snapshotLoaded(off)) {
      $0.snapshot = off
      $0.editor?.modify(\.mapLocal) { $0.followSwitch(in: off) }
    }
    #expect(store.state.editor?[case: \.mapLocal]?.isOn == false)
    #expect(!store.state.hasChanges)

    await store.send(.ruleTapped(mock.id)) {
      $0.mapLocalEditor = RuleEditorNavigation()
      $0.editor = nil
      $0.reveal = .init(row: .rule(mock.id), count: 1)
    }
  }

  @Test
  func `a switch turned while ⌘S saves the rule shows once the save is over`() async {
    let (answers, answer) = AsyncStream.makeStream(of: Bool.self)
    let store = makeStore(editedState) {
      $0.rules.saveRule = Self.saveRule(answers)
    }
    store.exhaustivity = .off
    var off = snapshot
    off.breakpoints[0].isEnabled = false

    await store.send(.editor(.breakpoint(.saveShortcutPressed)))
    await store.send(.snapshotLoaded(off))
    #expect(store.state.editor?[case: \.breakpoint]?.isEnabled == true)

    answer.yield(true)
    await store.receive(\.editor.breakpoint.delegate.savedInPlace)
    #expect(store.state.editor?[case: \.breakpoint]?.isEnabled == false)
    #expect(!store.state.hasChanges)
  }

  @Test
  func `what ⌘S saved coming back doesn't open the rule again`() async {
    var state = openMockState
    state.mapLocalEditor.hasChanges = true
    state.editor?.modify(\.mapLocal) {
      $0.draft.statusCode = "503"
      $0.draft.localPath = "/tmp/orders.json"
    }
    let store = makeStore(state) {
      $0.rules.saveRule = { _, _, _ in SavedRule() }
    }
    store.exhaustivity = .off

    await store.send(.editor(.mapLocal(.saveShortcutPressed)))
    await store.receive(\.editor.mapLocal.delegate.savedInPlace)
    var saved = snapshot
    saved.mapLocal[0].statusCode = 503
    await store.send(.snapshotLoaded(saved))

    #expect(store.state.editor?.id == UUID(100))
    #expect(!store.state.hasChanges)
  }

  private var snapshot: RulesSnapshot {
    RulesSnapshot(
      breakpoints: [first],
      mapLocal: [mock],
      tree: RuleTree(folders: [], rules: [
        .init(id: first.id, kind: .breakpoint, sortOrder: 0),
        .init(id: mock.id, kind: .mapLocal, sortOrder: 1),
      ]),
    )
  }

  private var openState: RulesFeature.State {
    var state = RulesFeature.State()
    state.snapshot = snapshot
    state.breakpointEditor.context = .init(id: UUID(100), spaceId: Space.defaultID, rule: first)
    state.editor = .breakpoint(
      BreakpointEditorFeature.State(rule: first, spaceId: Space.defaultID, id: UUID(100), isArmed: false)
    )
    return state
  }

  private var openMockState: RulesFeature.State {
    var state = RulesFeature.State()
    state.snapshot = snapshot
    state.mapLocalEditor.context = .init(id: UUID(100), spaceId: Space.defaultID, rule: mock)
    state.editor = .mapLocal(
      MapLocalEditorFeature.State(mode: .edit(mock), spaceId: Space.defaultID, id: UUID(100))
    )
    return state
  }

  private var edited: BreakpointEditorFeature.State {
    var editor = BreakpointEditorFeature.State(rule: first, spaceId: Space.defaultID, id: UUID(100), isArmed: false)
    editor.name = "Checkout v2"
    return editor
  }

  private var editedState: RulesFeature.State {
    var state = openState
    state.breakpointEditor.hasChanges = true
    state.editor = .breakpoint(edited)
    return state
  }

  private static func saveRule(
    _ answers: AsyncStream<Bool>
  ) -> @MainActor @Sendable (RuleDraft, Bool, UUID) async -> SavedRule? {
    { _, _, _ in
      for await answer in answers {
        return answer ? SavedRule() : nil
      }
      return nil
    }
  }

  private func action(for exit: RuleEditorExit) -> RulesFeature.Action {
    switch exit {
    case .close: .ruleTapped(first.id)
    case let .openRule(id): .ruleTapped(id)
    case let .newRule(kind): .newRuleTapped(kind)
    case let .leaveSpace(exit): .leaveRequested(exit)
    }
  }

  private func makeStore(
    _ state: RulesFeature.State,
    dependencies: @escaping (inout DependencyValues) -> Void = { _ in },
  ) -> TestStoreOf<RulesFeature> {
    TestStore(initialState: state) {
      RulesFeature()
    } withDependencies: {
      $0.continuousClock = TestClock()
      $0.uuid = .incrementing
      dependencies(&$0)
    }
  }
}
