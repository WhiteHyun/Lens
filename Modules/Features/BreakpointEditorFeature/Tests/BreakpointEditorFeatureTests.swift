import ComposableArchitecture
import Foundation
import LensFoundation
import ProxyEngine
import RuleEditorUI
import RulesClient
import Testing
@testable import BreakpointEditorFeature

@MainActor
struct BreakpointEditorFeatureTests {
  private let spaceId: UUID = .init(9)

  @Test
  func `an existing rule fills the fields, and a generated name shows as an empty field`() {
    let rule = BreakpointRule(
      id: UUID(1),
      name: "POST */checkout → Pause response",
      matchPattern: "*/checkout",
      matchMethod: "POST",
      interceptRequest: false,
      interceptResponse: true,
    )

    let state = BreakpointEditorFeature.State(rule: rule, spaceId: spaceId, id: UUID(0))

    #expect(state.name == "")
    #expect(state.matchPattern == "*/checkout")
    #expect(state.matchMethod == "POST")
    #expect(!state.interceptRequest)
    #expect(state.interceptResponse)
    #expect(!state.hasChanges)
  }

  @Test
  func `a new rule saves under its generated name and tells the host`() async {
    let saved = LockIsolated<[RuleDraft]>([])
    let store = TestStore(initialState: BreakpointEditorFeature.State(rule: nil, spaceId: spaceId, id: UUID(0))) {
      BreakpointEditorFeature()
    } withDependencies: {
      $0.rules.saveRule = { draft, isNew, space in
        #expect(isNew)
        #expect(space == UUID(9))
        saved.withValue { $0.append(draft) }
        return SavedRule()
      }
    }

    await store.send(.binding(.set(\.matchPattern, "*/orders"))) {
      $0.matchPattern = "*/orders"
    }
    #expect(store.state.hasChanges)

    let expected = BreakpointRule(id: UUID(0), name: "ANY */orders → Pause request", matchPattern: "*/orders")
    await store.send(.saveTapped) {
      $0.isSaving = true
    }
    await store.receive(\.saveFinished) {
      $0.isSaving = false
      $0.baseline = expected
    }
    await store.receive(\.delegate.saved)
    #expect(saved.value == [.breakpoint(expected)])
    #expect(!store.state.hasChanges)
  }

  @Test
  func `a failed save keeps the changes and says so`() async {
    let rule = BreakpointRule(id: UUID(1), name: "Checkout", matchPattern: "*/checkout")
    let store = TestStore(initialState: BreakpointEditorFeature.State(rule: rule, spaceId: spaceId, id: UUID(0))) {
      BreakpointEditorFeature()
    } withDependencies: {
      $0.rules.saveRule = { _, isNew, _ in
        #expect(!isNew)
        return nil
      }
    }

    await store.send(.binding(.set(\.interceptResponse, true))) {
      $0.interceptResponse = true
    }
    await store.send(.saveTapped) {
      $0.isSaving = true
    }
    await store.receive(\.saveFinished) {
      $0.isSaving = false
      $0.saveError = "Could not save this rule. Your changes are still here; try again."
    }
    #expect(store.state.hasChanges)
  }

  @Test
  func `Save is blocked without a phase to pause, with a bad regex, and when read only`() async {
    var state = BreakpointEditorFeature.State(rule: nil, spaceId: spaceId, id: UUID(0))
    #expect(state.saveBlockedReason == nil)

    state.interceptRequest = false
    #expect(state.saveBlockedReason == "Choose at least one phase to pause.")

    state.interceptRequest = true
    state.matchMode = .regex
    state.matchPattern = "("
    #expect(state.saveBlockedReason == "Enter a valid regular expression for the URL pattern.")

    let store = TestStore(initialState: state) { BreakpointEditorFeature() }
    await store.send(.saveTapped) { $0.inPlaceSave.blockedCount = 1 }

    var readOnly = BreakpointEditorFeature.State(rule: nil, spaceId: spaceId, id: UUID(0), isReadOnly: true)
    readOnly.matchPattern = "*/orders"
    let readOnlyStore = TestStore(initialState: readOnly) { BreakpointEditorFeature() }
    await readOnlyStore.send(.saveTapped)
  }

  @Test
  func `the switch arms breakpoints at once and is no change to the rule, in a read-only Space too`() async {
    let armed = LockIsolated<[Bool]>([])
    let rule = BreakpointRule(id: UUID(1), name: "Checkout", matchPattern: "*/checkout")
    let store = TestStore(
      initialState: BreakpointEditorFeature.State(
        rule: rule,
        spaceId: spaceId,
        id: UUID(0),
        isReadOnly: true,
        isArmed: false,
      )
    ) {
      BreakpointEditorFeature()
    } withDependencies: {
      $0.rules.setBreakpointsArmed = { isArmed in armed.withValue { $0.append(isArmed) } }
    }

    await store.send(.armToggled(true)) {
      $0.isArmed = true
    }
    await store.send(.armToggled(false))
    #expect(!store.state.hasChanges)
    await store.finish()
    #expect(armed.value == [true])
  }

  @Test
  func `breakpoints switched elsewhere show here, and nothing is sent back`() async {
    let store = TestStore(
      initialState: BreakpointEditorFeature.State(rule: nil, spaceId: spaceId, id: UUID(0), isArmed: false)
    ) {
      BreakpointEditorFeature()
    }

    await store.send(.armedChanged(true)) {
      $0.isArmed = true
    }
    await store.send(.armedChanged(false)) {
      $0.isArmed = false
    }
  }

  @Test
  func `closing asks the host`() async {
    let store = TestStore(initialState: BreakpointEditorFeature.State(rule: nil, spaceId: spaceId, id: UUID(0))) {
      BreakpointEditorFeature()
    }
    await store.send(.closeTapped)
    await store.receive(\.delegate.closeRequested)
  }

  private let checkout: BreakpointRule = .init(id: UUID(1), name: "Checkout", matchPattern: "*/checkout")

  private func makeStore(
    rule: BreakpointRule?,
    saved: LockIsolated<[BreakpointRule]>,
    answers: AsyncStream<Bool>,
  ) -> TestStoreOf<BreakpointEditorFeature> {
    TestStore(initialState: BreakpointEditorFeature.State(rule: rule, spaceId: spaceId, id: UUID(0))) {
      BreakpointEditorFeature()
    } withDependencies: {
      $0.rules.saveRule = { draft, isNew, _ in
        guard case let .breakpoint(rule) = draft else { return nil }
        #expect(isNew == (rule.id == UUID(0) && saved.value.isEmpty))
        saved.withValue { $0.append(rule) }
        for await answer in answers {
          return answer ? SavedRule() : nil
        }
        return nil
      }
    }
  }

  private func named(_ name: String) -> BreakpointRule {
    var rule = checkout
    rule.name = name
    return rule
  }

  @Test
  func `⌘S saves the rule and leaves the editor open, and says so again with nothing to save`() async {
    let saved = LockIsolated<[BreakpointRule]>([])
    let (answers, answer) = AsyncStream.makeStream(of: Bool.self)
    let store = makeStore(rule: checkout, saved: saved, answers: answers)
    answer.yield(true)

    await store.send(.binding(.set(\.name, "Orders"))) { $0.name = "Orders" }
    await store.send(.saveShortcutPressed) { $0.inPlaceSave.sent = named("Orders") }
    await store.receive(\.inPlaceSaveFinished) {
      $0.inPlaceSave.sent = nil
      $0.inPlaceSave.savedCount = 1
      $0.baseline = named("Orders")
    }
    await store.receive(\.delegate.savedInPlace)
    #expect(!store.state.hasChanges)

    await store.send(.saveShortcutPressed) { $0.inPlaceSave.savedCount = 2 }
    expectNoDifference(saved.value, [named("Orders")])
  }

  @Test
  func `what is typed during a slow ⌘S stays unsaved until the next one, which follows it`() async {
    let saved = LockIsolated<[BreakpointRule]>([])
    let (answers, answer) = AsyncStream.makeStream(of: Bool.self)
    let store = makeStore(rule: checkout, saved: saved, answers: answers)

    await store.send(.binding(.set(\.name, "Two"))) { $0.name = "Two" }
    await store.send(.saveShortcutPressed) { $0.inPlaceSave.sent = named("Two") }
    #expect(store.state.isSavingInPlace)
    await store.send(.binding(.set(\.name, "Three"))) { $0.name = "Three" }
    #expect(!store.state.isSavingInPlace)
    await store.send(.saveShortcutPressed) { $0.inPlaceSave.next = named("Three") }
    #expect(store.state.isSavingInPlace)

    answer.yield(true)
    await store.receive(\.inPlaceSaveFinished) {
      $0.inPlaceSave.sent = named("Three")
      $0.inPlaceSave.next = nil
      $0.baseline = named("Two")
    }
    await store.receive(\.delegate.savedInPlace)
    #expect(store.state.hasChanges)

    answer.yield(true)
    await store.receive(\.inPlaceSaveFinished) {
      $0.inPlaceSave.sent = nil
      $0.inPlaceSave.savedCount = 1
      $0.baseline = named("Three")
    }
    await store.receive(\.delegate.savedInPlace)
    expectNoDifference(saved.value, [named("Two"), named("Three")])
  }

  @Test
  func `closing while ⌘S saves all of it waits, and asks about anything typed since`() async {
    let (answers, answer) = AsyncStream.makeStream(of: Bool.self)
    let store = makeStore(rule: checkout, saved: LockIsolated([]), answers: answers)

    await store.send(.binding(.set(\.name, "Two"))) { $0.name = "Two" }
    await store.send(.saveShortcutPressed) { $0.inPlaceSave.sent = named("Two") }
    await store.send(.closeTapped) { $0.isSaving = true }
    answer.yield(true)
    await store.receive(\.inPlaceSaveFinished) {
      $0.inPlaceSave.sent = nil
      $0.baseline = named("Two")
    }
    await store.receive(\.delegate.saved)

    let edited = makeStore(rule: checkout, saved: LockIsolated([]), answers: answers)
    await edited.send(.binding(.set(\.name, "Two"))) { $0.name = "Two" }
    await edited.send(.saveShortcutPressed) { $0.inPlaceSave.sent = named("Two") }
    await edited.send(.binding(.set(\.name, "Three"))) { $0.name = "Three" }
    await edited.send(.closeTapped)
    await edited.receive(\.delegate.closeRequested)
    answer.yield(true)
    await edited.receive(\.inPlaceSaveFinished) {
      $0.inPlaceSave.sent = nil
      $0.inPlaceSave.savedCount = 1
      $0.baseline = named("Two")
    }
    await edited.receive(\.delegate.savedInPlace)
  }

  @Test
  func `Save Rule during a slow ⌘S follows it with what was typed since, then closes`() async {
    let saved = LockIsolated<[BreakpointRule]>([])
    let (answers, answer) = AsyncStream.makeStream(of: Bool.self)
    let store = makeStore(rule: checkout, saved: saved, answers: answers)

    await store.send(.binding(.set(\.name, "Two"))) { $0.name = "Two" }
    await store.send(.saveShortcutPressed) { $0.inPlaceSave.sent = named("Two") }
    await store.send(.binding(.set(\.name, "Three"))) { $0.name = "Three" }
    await store.send(.saveTapped) { $0.isSaving = true }
    answer.yield(true)
    await store.receive(\.inPlaceSaveFinished) {
      $0.inPlaceSave.sent = nil
      $0.baseline = named("Two")
    }
    await store.receive(\.delegate.savedInPlace)
    answer.yield(true)
    await store.receive(\.saveFinished) {
      $0.isSaving = false
      $0.baseline = named("Three")
    }
    await store.receive(\.delegate.saved)
    expectNoDifference(saved.value, [named("Two"), named("Three")])
  }

  @Test
  func `a ⌘S that fails keeps the changes, drops the one behind it and says so`() async {
    let saved = LockIsolated<[BreakpointRule]>([])
    let (answers, answer) = AsyncStream.makeStream(of: Bool.self)
    let store = makeStore(rule: checkout, saved: saved, answers: answers)

    await store.send(.binding(.set(\.name, "Two"))) { $0.name = "Two" }
    await store.send(.saveShortcutPressed) { $0.inPlaceSave.sent = named("Two") }
    await store.send(.binding(.set(\.name, "Three"))) { $0.name = "Three" }
    await store.send(.saveShortcutPressed) { $0.inPlaceSave.next = named("Three") }
    answer.yield(false)
    await store.receive(\.inPlaceSaveFinished) {
      $0.inPlaceSave.sent = nil
      $0.inPlaceSave.next = nil
      $0.saveError = "Could not save this rule. Your changes are still here; try again."
    }
    #expect(store.state.hasChanges)
    expectNoDifference(saved.value, [named("Two")])
  }

  @Test
  func `a new rule is new until its first ⌘S`() async {
    let saved = LockIsolated<[BreakpointRule]>([])
    let (answers, answer) = AsyncStream.makeStream(of: Bool.self)
    let store = makeStore(rule: nil, saved: saved, answers: answers)
    let untouched = store.state.draftRule
    answer.yield(true)
    answer.yield(true)

    await store.send(.saveShortcutPressed) { $0.inPlaceSave.sent = untouched }
    await store.receive(\.inPlaceSaveFinished) {
      $0.inPlaceSave.sent = nil
      $0.inPlaceSave.savedCount = 1
      $0.isNew = false
    }
    await store.receive(\.delegate.savedInPlace)

    var renamed = untouched
    renamed.name = "Everything"
    await store.send(.binding(.set(\.name, "Everything"))) { $0.name = "Everything" }
    await store.send(.saveShortcutPressed) { $0.inPlaceSave.sent = renamed }
    await store.receive(\.inPlaceSaveFinished) {
      $0.inPlaceSave.sent = nil
      $0.inPlaceSave.savedCount = 2
      $0.baseline = renamed
    }
    await store.receive(\.delegate.savedInPlace)
    expectNoDifference(saved.value, [untouched, renamed])
  }

  @Test
  func `⌘S and ⌘↩ on a rule that can't be saved ask for the field in its way each time`() async {
    var state = BreakpointEditorFeature.State(rule: checkout, spaceId: spaceId, id: UUID(0))
    state.matchMode = .regex
    state.matchPattern = "("
    #expect(state.blockedField == .pattern)
    let store = TestStore(initialState: state) { BreakpointEditorFeature() }

    await store.send(.saveShortcutPressed) { $0.inPlaceSave.blockedCount = 1 }
    await store.send(.saveTapped) { $0.inPlaceSave.blockedCount = 2 }

    state.matchPattern = "a"
    state.interceptRequest = false
    #expect(state.saveBlockedReason != nil)
    #expect(state.blockedField == nil)
  }

  @Test
  func `⌘S does nothing in a read-only rule`() async {
    var state = BreakpointEditorFeature.State(rule: checkout, spaceId: spaceId, id: UUID(0), isReadOnly: true)
    state.name = "Orders"
    let store = TestStore(initialState: state) { BreakpointEditorFeature() }
    await store.send(.saveShortcutPressed)
  }

  @Test
  func `breakpoint needs a phase but not a name, and can intentionally match every URL`() {
    var rule = BreakpointRule(name: "Inspect checkout", interceptRequest: false, interceptResponse: false)
    #expect(BreakpointEditorFeature.State.validationError(for: rule) != nil)
    rule.interceptResponse = true
    #expect(BreakpointEditorFeature.State.validationError(for: rule) == nil)
    rule.name = " \n "
    #expect(BreakpointEditorFeature.State.validationError(for: rule) == nil)
    rule.name = "Inspect checkout"
    rule.matchMode = .regex
    rule.matchPattern = "["
    #expect(BreakpointEditorFeature.State.validationError(for: rule) != nil)
  }

  @Test
  func `a saved rule's switch acts at once, and leaves the other edits unsaved`() async {
    let switched = LockIsolated<[Bool]>([])
    let store = TestStore(initialState: BreakpointEditorFeature.State(rule: checkout, spaceId: spaceId, id: UUID(0))) {
      BreakpointEditorFeature()
    } withDependencies: {
      $0.rules.setRuleEnabled = { id, isEnabled, space in
        #expect(id == checkout.id)
        #expect(space == UUID(9))
        switched.withValue { $0.append(isEnabled) }
      }
    }

    await store.send(.enabledToggled(false)).finish()
    #expect(switched.value == [false])

    await store.send(.binding(.set(\.name, "Orders"))) { $0.name = "Orders" }
    var off = checkout
    off.isEnabled = false
    var followed = store.state
    followed.followSwitch(in: RulesSnapshot(breakpoints: [off]))
    var expected = store.state
    expected.isEnabled = false
    expected.baseline.isEnabled = false
    expectNoDifference(followed, expected)
    #expect(followed.hasChanges)
    followed.name = checkout.name
    #expect(!followed.hasChanges)
  }

  @Test
  func `a new rule's switch is saved with it`() async {
    let store = TestStore(
      initialState: BreakpointEditorFeature.State(rule: checkout, spaceId: spaceId, id: checkout.id, isNew: true)
    ) {
      BreakpointEditorFeature()
    }
    await store.send(.enabledToggled(false)) { $0.isEnabled = false }
    #expect(store.state.hasChanges)
    #expect(!store.state.draftRule.isEnabled)
  }

  @Test
  func `the switch waits for a save that is under way`() async {
    var closing = BreakpointEditorFeature.State(rule: checkout, spaceId: spaceId, id: UUID(0))
    closing.isSaving = true
    var inPlace = BreakpointEditorFeature.State(rule: checkout, spaceId: spaceId, id: UUID(0))
    inPlace.inPlaceSave.sent = checkout
    var off = checkout
    off.isEnabled = false

    for state in [closing, inPlace] {
      let store = TestStore(initialState: state) { BreakpointEditorFeature() }
      await store.send(.enabledToggled(false))

      var followed = state
      followed.followSwitch(in: RulesSnapshot(breakpoints: [off]))
      expectNoDifference(followed, state)
    }
  }

  @Test
  func `a rule that can only be read is switched where the Space lets it`() async {
    let switched = LockIsolated<[Bool]>([])
    for canSwitch in [false, true] {
      let store = TestStore(
        initialState: BreakpointEditorFeature.State(
          rule: checkout,
          spaceId: spaceId,
          id: UUID(0),
          isReadOnly: true,
          canSwitch: canSwitch,
        )
      ) {
        BreakpointEditorFeature()
      } withDependencies: {
        $0.rules.setRuleEnabled = { _, isEnabled, _ in switched.withValue { $0.append(isEnabled) } }
      }
      await store.send(.enabledToggled(false)).finish()
      #expect(switched.value == (canSwitch ? [false] : []))
    }
  }
}
