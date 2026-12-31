import BreakpointEditorFeature
import ComposableArchitecture
import Foundation
import LensFoundation
import MapLocalEditorFeature
import ProxyEngine
import RewriteEditorFeature
import RulesClient
import Testing
@testable import RuleEditorFeature

@MainActor
struct RuleEditorSheetTests {
  private let rule: BreakpointRule = .init(id: UUID(1), name: "GET /orders", matchPattern: "*/orders", matchMethod: "GET")

  private var editor: RuleEditor.State {
    .breakpoint(BreakpointEditorFeature.State(rule: rule, spaceId: UUID(9), id: UUID(0)))
  }

  @Test
  func `saving a new rule reports it, whichever kind it is`() async {
    let mock = MapLocalRule(id: UUID(2), name: "Orders", matchPattern: "*/orders", responseSource: .inlineBody)
    let rewrite = RewriteRule(
      id: UUID(3),
      name: "Header",
      matchPattern: "*/orders",
      actions: [RewriteAction(type: .addHeader, headerName: "X-Debug", headerValue: "1")],
    )

    #expect(await added(by: newBreakpoint(isArmed: true), .breakpoint(.saveTapped)) == .breakpoint(UUID(1), isArmed: true))
    #expect(await added(by: newBreakpoint(isArmed: false), .breakpoint(.saveTapped)) == .breakpoint(UUID(1), isArmed: false))
    #expect(
      await added(
        by: .mapLocal(MapLocalEditorFeature.State(mode: .create(prefill: mock), spaceId: UUID(9), id: mock.id)),
        .mapLocal(.saveTapped),
      ) == .mapLocal(UUID(2))
    )
    #expect(
      await added(
        by: .rewrite(RewriteEditorFeature.State(rule: rewrite, spaceId: UUID(9), id: rewrite.id, isNew: true)),
        .rewrite(.saveTapped),
      ) == .rewrite(UUID(3))
    )
  }

  @Test
  func `breakpoints armed in the sheet count when its rule is saved`() async {
    #expect(
      await added(by: newBreakpoint(isArmed: false), .breakpoint(.armToggled(true)), .breakpoint(.saveTapped))
        == .breakpoint(UUID(1), isArmed: true)
    )
  }

  @Test
  func `a save that failed and a close report nothing`() async {
    let failed = await sheet(of: newBreakpoint(isArmed: true), saves: false, .breakpoint(.saveTapped))
    #expect(!failed.isFinished)
    #expect(failed.addedRule == nil)

    let closed = await sheet(of: newBreakpoint(isArmed: true), .breakpoint(.closeTapped))
    #expect(closed.isFinished)
    #expect(closed.addedRule == nil)
  }

  @Test
  func `a new Map Local rule is reported with the rules that went off for it, also at an earlier ⌘S`() async {
    let mock = MapLocalRule(id: UUID(2), name: "Orders", matchPattern: "*/orders", responseSource: .inlineBody)
    let editor = RuleEditor.State.mapLocal(
      MapLocalEditorFeature.State(mode: .create(prefill: mock), spaceId: UUID(9), id: mock.id)
    )
    let rivals = [UUID(5): "Orders mock"]

    let saved = await sheet(of: editor, switchedOff: rivals, .mapLocal(.saveTapped))
    #expect(saved.addedRule == .mapLocal(UUID(2), switchedOff: rivals))

    let savedInPlace = await sheet(
      of: editor,
      switchedOff: rivals,
      .mapLocal(.saveShortcutPressed),
      .mapLocal(.closeTapped),
    )
    #expect(savedInPlace.isFinished)
    #expect(savedInPlace.addedRule == .mapLocal(UUID(2), switchedOff: rivals))
  }

  @Test
  func `a Map Local rule that was there is reported as saved, not added`() async {
    let mock = MapLocalRule(id: UUID(2), name: "Orders", matchPattern: "*/orders", responseSource: .inlineBody)
    let editor = RuleEditor.State.mapLocal(
      MapLocalEditorFeature.State(mode: .edit(mock), spaceId: UUID(9), id: mock.id)
    )

    #expect(await added(by: editor, .mapLocal(.saveTapped)) == .savedMapLocal(UUID(2)))
    #expect(
      await added(by: editor, .mapLocal(.statusChosen(404)), .mapLocal(.saveShortcutPressed), .mapLocal(.closeTapped))
        == .savedMapLocal(UUID(2))
    )

    let rivals = [UUID(5): "Orders, later"]
    let switchedOn = await sheet(of: editor, switchedOff: rivals, .mapLocal(.saveTapped))
    #expect(switchedOn.addedRule == .savedMapLocal(UUID(2), switchedOff: rivals))

    let closed = await sheet(of: editor, .mapLocal(.closeTapped))
    #expect(closed.isFinished)
    #expect(closed.addedRule == nil)

    let gone = await sheet(of: editor, saves: false, .mapLocal(.statusChosen(404)), .mapLocal(.saveTapped))
    #expect(!gone.isFinished)
    #expect(gone.addedRule == nil)
    #expect(gone.editor.saveError != nil)
  }

  @Test
  func `saving over a rule that was there finishes the sheet and reports nothing`() async {
    let store = TestStore(initialState: RuleEditorSheet.State(editor: editor)) {
      RuleEditorSheet()
    } withDependencies: {
      $0.rules.saveRule = { _, _, _ in SavedRule() }
    }
    await store.send(.editor(.breakpoint(.saveTapped))) {
      $0.editor.modify(\.breakpoint) { $0.isSaving = true }
    }
    await store.receive(\.editor.breakpoint.saveFinished) {
      $0.editor.modify(\.breakpoint) { $0.isSaving = false }
    }
    await store.receive(\.editor.breakpoint.delegate.saved) {
      $0.hasSaved = true
      $0.isFinished = true
    }
  }

  @Test
  func `⌘S saves the rule and leaves the sheet open`() async {
    let store = TestStore(initialState: RuleEditorSheet.State(editor: editor)) {
      RuleEditorSheet()
    } withDependencies: {
      $0.rules.saveRule = { _, _, _ in SavedRule() }
    }
    store.exhaustivity = .off

    await store.send(.editor(.breakpoint(.binding(.set(\.name, "Orders")))))
    await store.send(.editor(.breakpoint(.saveShortcutPressed)))
    await store.receive(\.editor.breakpoint.delegate.savedInPlace)
    #expect(!store.state.isFinished)

    await store.send(.editor(.breakpoint(.closeTapped)))
    await store.receive(\.editor.breakpoint.delegate.closeRequested) { $0.isFinished = true }
    #expect(store.state.alert == nil)
  }

  @Test
  func `a rule added with ⌘S is reported when the sheet closes`() async {
    let closed = await sheet(of: newBreakpoint(isArmed: true), .breakpoint(.saveShortcutPressed), .breakpoint(.closeTapped))
    #expect(closed.isFinished)
    #expect(closed.addedRule == .breakpoint(UUID(1), isArmed: true))
  }

  @Test
  func `discarding what was typed after ⌘S still reports the rule that it added`() async {
    let store = TestStore(initialState: RuleEditorSheet.State(editor: newBreakpoint(isArmed: true))) {
      RuleEditorSheet()
    } withDependencies: {
      $0.rules.saveRule = { _, _, _ in SavedRule() }
    }
    store.exhaustivity = .off

    await store.send(.editor(.breakpoint(.saveShortcutPressed)))
    await store.receive(\.editor.breakpoint.delegate.savedInPlace)
    await store.send(.editor(.breakpoint(.binding(.set(\.name, "Orders")))))
    await store.send(.editor(.breakpoint(.closeTapped)))
    await store.receive(\.editor.breakpoint.delegate.closeRequested) { $0.alert = .saveChanges(to: $0.editor) }
    await store.send(.alert(.presented(.discard))) {
      $0.addedRule = .breakpoint(UUID(1), isArmed: true)
      $0.isFinished = true
    }
  }

  @Test
  func `closing a rule put back as it was while ⌘S saves it asks first`() async {
    let store = TestStore(initialState: RuleEditorSheet.State(editor: editor)) {
      RuleEditorSheet()
    } withDependencies: {
      $0.rules.saveRule = { _, _, _ in
        try? await Task.sleep(for: .seconds(60))
        return SavedRule()
      }
    }
    store.exhaustivity = .off

    await store.send(.editor(.breakpoint(.binding(.set(\.name, "Orders")))))
    await store.send(.editor(.breakpoint(.saveShortcutPressed)))
    await store.send(.editor(.breakpoint(.binding(.set(\.name, rule.name)))))
    #expect(!store.state.editor.hasChanges)

    await store.send(.editor(.breakpoint(.closeTapped)))
    await store.receive(\.editor.breakpoint.delegate.closeRequested) { $0.alert = .saveChanges(to: $0.editor) }
    #expect(!store.state.isFinished)
    await store.skipInFlightEffects()
  }

  @Test
  func `closing a changed rule asks first; a clean one just closes`() async {
    let store = TestStore(initialState: RuleEditorSheet.State(editor: editor)) {
      RuleEditorSheet()
    }
    await store.send(.editor(.breakpoint(.binding(.set(\.name, "Orders"))))) {
      $0.editor.modify(\.breakpoint) { $0.name = "Orders" }
    }
    await store.send(.editor(.breakpoint(.closeTapped)))
    await store.receive(\.editor.breakpoint.delegate.closeRequested) {
      $0.alert = .saveChanges(to: $0.editor)
    }
    await store.send(.alert(.presented(.discard))) {
      $0.alert = nil
      $0.isFinished = true
    }

    let clean = TestStore(initialState: RuleEditorSheet.State(editor: editor)) { RuleEditorSheet() }
    await clean.send(.editor(.breakpoint(.closeTapped)))
    await clean.receive(\.editor.breakpoint.delegate.closeRequested) {
      $0.isFinished = true
    }
  }

  @Test
  func `Save in the question adds the rule and closes the sheet`() async {
    let store = TestStore(initialState: RuleEditorSheet.State(editor: newBreakpoint(isArmed: true))) {
      RuleEditorSheet()
    } withDependencies: {
      $0.rules.saveRule = { _, _, _ in SavedRule() }
    }
    store.exhaustivity = .off

    await store.send(.editor(.breakpoint(.binding(.set(\.name, "Orders")))))
    await store.send(.editor(.breakpoint(.closeTapped)))
    await store.receive(\.editor.breakpoint.delegate.closeRequested) { $0.alert = .saveChanges(to: $0.editor) }
    await store.send(.alert(.presented(.save))) { $0.alert = nil }
    await store.receive(\.editor.breakpoint.delegate.saved) {
      $0.addedRule = .breakpoint(UUID(1), isArmed: true)
      $0.isFinished = true
    }
  }

  @Test
  func `a save from the question that fails leaves the sheet open and says why`() async {
    let store = TestStore(initialState: RuleEditorSheet.State(editor: newBreakpoint(isArmed: true))) {
      RuleEditorSheet()
    } withDependencies: {
      $0.rules.saveRule = { _, _, _ in nil }
    }
    store.exhaustivity = .off

    await store.send(.editor(.breakpoint(.binding(.set(\.name, "Orders")))))
    await store.send(.editor(.breakpoint(.closeTapped)))
    await store.receive(\.editor.breakpoint.delegate.closeRequested)
    await store.send(.alert(.presented(.save)))
    await store.finish()
    await store.skipReceivedActions()
    #expect(!store.state.isFinished)
    #expect(store.state.editor.saveError != nil)
    #expect(store.state.editor.title == "Orders")
    #expect(store.state.failedCount == 1)

    await store.send(.editor(.breakpoint(.saveTapped))).finish()
    await store.skipReceivedActions()
    #expect(store.state.failedCount == 2)
  }

  @Test
  func `the switch of a rule that was there acts at once, and closing asks nothing`() async {
    let switched = LockIsolated<[Bool]>([])
    var off = rule
    off.isEnabled = false
    let current = RulesSnapshot(breakpoints: [off])
    let (snapshots, continuation) = AsyncStream.makeStream(of: RulesSnapshot.self)
    let store = TestStore(initialState: RuleEditorSheet.State(editor: editor)) {
      RuleEditorSheet()
    } withDependencies: {
      $0.rules.snapshots = { snapshots }
      $0.rules.setRuleEnabled = { id, isEnabled, space in
        #expect(id == UUID(1))
        #expect(space == UUID(9))
        switched.withValue { $0.append(isEnabled) }
        continuation.yield(current)
      }
    }
    let task = await store.send(.task)

    await store.send(.editor(.breakpoint(.enabledToggled(false)))).finish()
    await store.receive(\.snapshotLoaded) {
      $0.rules = current
      $0.editor.modify(\.breakpoint) {
        $0.isEnabled = false
        $0.baseline.isEnabled = false
      }
    }
    #expect(switched.value == [false])

    await store.send(.editor(.breakpoint(.closeTapped)))
    await store.receive(\.editor.breakpoint.delegate.closeRequested) { $0.isFinished = true }
    #expect(store.state.alert == nil)
    #expect(store.state.addedRule == nil)
    await task.cancel()
  }

  @Test
  func `a switch turned elsewhere while ⌘S saves shows once the save is over`() async {
    let (saves, continuation) = AsyncStream.makeStream(of: Void.self)
    let store = TestStore(initialState: RuleEditorSheet.State(editor: editor)) {
      RuleEditorSheet()
    } withDependencies: {
      $0.rules.saveRule = { _, _, _ in
        for await _ in saves {
          break
        }
        return SavedRule()
      }
    }
    store.exhaustivity = .off
    var off = rule
    off.isEnabled = false

    await store.send(.editor(.breakpoint(.binding(.set(\.name, "Orders")))))
    await store.send(.editor(.breakpoint(.saveShortcutPressed)))
    await store.send(.snapshotLoaded(RulesSnapshot(breakpoints: [off])))
    #expect(store.state.editor[case: \.breakpoint]?.isEnabled == true)

    continuation.yield()
    await store.receive(\.editor.breakpoint.delegate.savedInPlace)
    #expect(store.state.editor[case: \.breakpoint]?.isEnabled == false)
    #expect(!store.state.editor.hasChanges)
  }

  @Test
  func `a new rule's switch waits for Save, whatever the Space's rules do`() async {
    let store = TestStore(initialState: RuleEditorSheet.State(editor: newBreakpoint(isArmed: true))) {
      RuleEditorSheet()
    }
    await store.send(.editor(.breakpoint(.enabledToggled(false)))) {
      $0.editor.modify(\.breakpoint) { $0.isEnabled = false }
    }
    let other = RulesSnapshot(breakpoints: [BreakpointRule(id: UUID(7), name: "Login")])
    await store.send(.snapshotLoaded(other)) { $0.rules = other }
    #expect(store.state.editor.hasChanges)
  }

  private func newBreakpoint(isArmed: Bool) -> RuleEditor.State {
    .breakpoint(
      BreakpointEditorFeature.State(rule: rule, spaceId: UUID(9), id: rule.id, isArmed: isArmed, isNew: true)
    )
  }

  private func added(by editor: RuleEditor.State, _ actions: RuleEditor.Action...) async -> AddedRule? {
    let state = await sheet(of: editor, actions)
    #expect(state.isFinished)
    return state.addedRule
  }

  private func sheet(
    of editor: RuleEditor.State,
    saves: Bool = true,
    switchedOff: [UUID: String] = [:],
    _ actions: RuleEditor.Action...,
  ) async -> RuleEditorSheet.State {
    await sheet(of: editor, saves: saves, switchedOff: switchedOff, actions)
  }

  private func sheet(
    of editor: RuleEditor.State,
    saves: Bool = true,
    switchedOff: [UUID: String] = [:],
    _ actions: [RuleEditor.Action],
  ) async -> RuleEditorSheet.State {
    let store = TestStore(initialState: RuleEditorSheet.State(editor: editor)) {
      RuleEditorSheet()
    } withDependencies: {
      $0.rules.saveRule = { _, _, _ in saves ? SavedRule(switchedOff: switchedOff) : nil }
      $0.rules.setBreakpointsArmed = { _ in }
    }
    store.exhaustivity = .off
    for action in actions {
      await store.send(.editor(action)).finish()
    }
    await store.skipReceivedActions()
    return store.state
  }
}
