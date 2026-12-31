import ComposableArchitecture
import Foundation
import LensFoundation
import ProxyEngine
import RuleEditorUI
import RulesClient
import Testing
@testable import RewriteEditorFeature

@MainActor
struct RewriteEditorFeatureTests {
  private let spaceId: UUID = .init(9)

  @Test
  func `an existing rule fills the fields, and a generated name shows as an empty field`() {
    let actions = [RewriteAction(id: UUID(2), type: .setStatusCode, phase: .response, statusCode: 503)]
    let rule = RewriteRule(
      id: UUID(1),
      name: "GET */orders → Return 503",
      matchPattern: "*/orders",
      matchMethod: "GET",
      actions: actions,
    )

    let state = RewriteEditorFeature.State(rule: rule, spaceId: spaceId, id: UUID(0))

    #expect(state.name == "")
    #expect(state.matchPattern == "*/orders")
    #expect(state.actions == actions)
    #expect(!state.hasChanges)
  }

  @Test
  func `actions are added and removed in place, and save in that order`() async {
    let saved = LockIsolated<[RuleDraft]>([])
    let store = TestStore(initialState: RewriteEditorFeature.State(rule: nil, spaceId: spaceId, id: UUID(0))) {
      RewriteEditorFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.rules.saveRule = { draft, isNew, _ in
        #expect(isNew)
        saved.withValue { $0.append(draft) }
        return SavedRule()
      }
    }
    #expect(store.state.saveBlockedReason == "Add at least one action before saving.")

    await store.send(.addActionTapped) {
      $0.actions = [RewriteAction(id: UUID(0))]
    }
    await store.send(.addActionTapped) {
      $0.actions.append(RewriteAction(id: UUID(1)))
    }
    #expect(store.state.saveBlockedReason == "Enter a header name.")

    await store.send(.binding(.set(\.actions, [
      RewriteAction(id: UUID(0), type: .addHeader, headerName: "X-Env", headerValue: "staging"),
      RewriteAction(id: UUID(1)),
    ]))) {
      $0.actions[0] = RewriteAction(id: UUID(0), type: .addHeader, headerName: "X-Env", headerValue: "staging")
    }
    await store.send(.removeActionTapped(UUID(1))) {
      $0.actions.removeLast()
    }
    #expect(store.state.saveBlockedReason == nil)

    let expected = RewriteRule(
      id: UUID(0),
      name: "ANY Any URL → Add X-Env",
      actions: [RewriteAction(id: UUID(0), type: .addHeader, headerName: "X-Env", headerValue: "staging")],
    )
    await store.send(.saveTapped) {
      $0.isSaving = true
    }
    await store.receive(\.saveFinished) {
      $0.isSaving = false
      $0.baseline = expected
    }
    await store.receive(\.delegate.saved)
    #expect(saved.value == [.rewrite(expected)])
  }

  @Test
  func `a failed save keeps the changes and says so, and closing asks the host`() async {
    let rule = RewriteRule(
      id: UUID(1),
      name: "Retry",
      actions: [RewriteAction(id: UUID(2), type: .setStatusCode, phase: .response, statusCode: 503)],
    )
    let store = TestStore(initialState: RewriteEditorFeature.State(rule: rule, spaceId: spaceId, id: UUID(0))) {
      RewriteEditorFeature()
    } withDependencies: {
      $0.rules.saveRule = { _, _, _ in nil }
    }

    await store.send(.binding(.set(\.name, "Retry later"))) {
      $0.name = "Retry later"
    }
    await store.send(.saveTapped) {
      $0.isSaving = true
    }
    await store.receive(\.saveFinished) {
      $0.isSaving = false
      $0.saveError = "Could not save this rule. Your changes are still here; try again."
    }
    #expect(store.state.hasChanges)

    await store.send(.closeTapped)
    await store.receive(\.delegate.closeRequested)
  }

  @Test
  func `⌘S saves a new rule and leaves the editor open; the next one isn't new`() async {
    let saved = LockIsolated<[String: Bool]>([:])
    let store = TestStore(initialState: RewriteEditorFeature.State(rule: nil, spaceId: spaceId, id: UUID(0))) {
      RewriteEditorFeature()
    } withDependencies: {
      $0.rules.saveRule = { draft, isNew, _ in
        guard case let .rewrite(rule) = draft else { return nil }
        saved.withValue { $0[rule.name] = isNew }
        return SavedRule()
      }
    }
    let retry = RewriteAction(id: UUID(2), type: .setStatusCode, phase: .response, statusCode: 503)
    var rule = RewriteRule(id: UUID(0), name: "ANY Any URL → Return 503", actions: [retry])
    await store.send(.binding(.set(\.actions, [retry]))) { $0.actions = [retry] }

    await store.send(.saveShortcutPressed) { $0.inPlaceSave.sent = rule }
    await store.receive(\.inPlaceSaveFinished) {
      $0.inPlaceSave.sent = nil
      $0.inPlaceSave.savedCount = 1
      $0.baseline = rule
      $0.isNew = false
    }
    await store.receive(\.delegate.savedInPlace)
    #expect(!store.state.hasChanges)

    rule.name = "Retry"
    await store.send(.binding(.set(\.name, "Retry"))) { $0.name = "Retry" }
    await store.send(.saveShortcutPressed) { $0.inPlaceSave.sent = rule }
    await store.receive(\.inPlaceSaveFinished) {
      $0.inPlaceSave.sent = nil
      $0.inPlaceSave.savedCount = 2
      $0.baseline = rule
    }
    await store.receive(\.delegate.savedInPlace)
    expectNoDifference(saved.value, ["ANY Any URL → Return 503": true, "Retry": false])
  }

  @Test
  func `⌘S and ⌘↩ on a rule that can't be saved ask for the action whose field is in its way`() async {
    var state = RewriteEditorFeature.State(rule: nil, spaceId: spaceId, id: UUID(0))
    #expect(state.saveBlockedReason != nil)
    #expect(state.blockedField == nil)
    #expect(!state.showsSaveBlockedReason)
    state.inPlaceSave.blockedCount = 1
    #expect(state.showsSaveBlockedReason)
    state.inPlaceSave.blockedCount = 0

    state.actions = [
      RewriteAction(id: UUID(1), type: .addHeader, headerName: "X-Env", headerValue: "staging"),
      RewriteAction(id: UUID(2), type: .modifyBody, findPattern: ""),
      RewriteAction(id: UUID(3), type: .addHeader),
    ]
    #expect(state.blockedField == .action(UUID(2)))
    #expect(state.showsSaveBlockedReason)
    state.actions[1] = RewriteAction(id: UUID(2), type: .setStatusCode, phase: .request, statusCode: 500)
    #expect(state.blockedField == nil)
    state.matchMode = .regex
    state.matchPattern = "("
    #expect(state.blockedField == .pattern)

    let store = TestStore(initialState: state) { RewriteEditorFeature() }
    await store.send(.saveShortcutPressed) { $0.inPlaceSave.blockedCount = 1 }
    await store.send(.saveTapped) { $0.inPlaceSave.blockedCount = 2 }
  }

  @Test
  func `rewrite refuses incomplete or impossible actions and accepts an empty replacement body`() {
    var rule = RewriteRule(name: "Simulate response")
    #expect(RewriteEditorFeature.State.validationError(for: rule) != nil)
    rule.actions = [RewriteAction(type: .addHeader)]
    #expect(RewriteEditorFeature.State.validationError(for: rule) != nil)
    rule.actions = [RewriteAction(type: .setStatusCode, phase: .request, statusCode: 500)]
    #expect(RewriteEditorFeature.State.validationError(for: rule) != nil)
    rule.actions[0].phase = .response
    #expect(RewriteEditorFeature.State.validationError(for: rule) == nil)
    rule.actions[0].statusCode = 600
    #expect(RewriteEditorFeature.State.validationError(for: rule) != nil)
    rule.actions = [RewriteAction(type: .replaceBody, bodyContent: "")]
    #expect(RewriteEditorFeature.State.validationError(for: rule) == nil)
    rule.name = ""
    #expect(RewriteEditorFeature.State.validationError(for: rule) == nil)
  }

  @Test
  func `rewrite find regex uses the same parser as the engine`() {
    var action = RewriteAction(type: .modifyBody, findPattern: "[", useRegex: true)
    #expect(RewriteEditorFeature.State.actionValidationError(action) != nil)
    action.useRegex = false
    #expect(RewriteEditorFeature.State.actionValidationError(action) == nil)
    action.useRegex = true
    action.findPattern = "(?<=token=)[a-z]+"
    #expect(RewriteEditorFeature.State.actionValidationError(action) == nil)
  }

  @Test
  func `a saved rule's switch acts at once, and is no unsaved change; a new rule's is saved with it`() async {
    let rule = RewriteRule(id: UUID(1), name: "Staging", matchPattern: "*/orders")
    let switched = LockIsolated<[Bool]>([])
    let store = TestStore(initialState: RewriteEditorFeature.State(rule: rule, spaceId: spaceId, id: UUID(0))) {
      RewriteEditorFeature()
    } withDependencies: {
      $0.rules.setRuleEnabled = { id, isEnabled, space in
        #expect(id == UUID(1))
        #expect(space == UUID(9))
        switched.withValue { $0.append(isEnabled) }
      }
    }
    await store.send(.enabledToggled(false)).finish()
    #expect(switched.value == [false])

    var off = rule
    off.isEnabled = false
    var followed = store.state
    followed.followSwitch(in: RulesSnapshot(rewrite: [off]))
    var expected = store.state
    expected.isEnabled = false
    expected.baseline.isEnabled = false
    expectNoDifference(followed, expected)
    #expect(!followed.hasChanges)

    let new = TestStore(
      initialState: RewriteEditorFeature.State(rule: rule, spaceId: spaceId, id: rule.id, isNew: true)
    ) {
      RewriteEditorFeature()
    }
    await new.send(.enabledToggled(false)) { $0.isEnabled = false }
    #expect(new.state.hasChanges)
  }
}
