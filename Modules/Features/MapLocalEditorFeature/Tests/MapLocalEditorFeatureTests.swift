import CodeEditorUI
import ComposableArchitecture
import Foundation
import LensFoundation
import ModelCodeKit
import ProxyEngine
import RuleEditorUI
import RulesClient
import Testing
@testable import MapLocalEditorFeature

@MainActor
struct MapLocalEditorFeatureTests {
  private let spaceId: UUID = .init(9)
  private let rule: MapLocalRule = .init(
    id: UUID(1),
    name: "Orders",
    matchPattern: "*/orders",
    responseSource: .inlineBody,
    responseBody: "{}",
  )

  @Test
  func `a prefilled new rule saves as new and tells the host`() async {
    let saved = LockIsolated<[RuleDraft]>([])
    let store = TestStore(
      initialState: MapLocalEditorFeature.State(mode: .create(prefill: rule), spaceId: spaceId, id: UUID(0))
    ) {
      MapLocalEditorFeature()
    } withDependencies: {
      $0.rules.saveRule = { draft, isNew, space in
        #expect(isNew)
        #expect(space == UUID(9))
        saved.withValue { $0.append(draft) }
        return SavedRule()
      }
    }

    await store.send(.saveTapped) {
      $0.draft.hasAttemptedSave = true
      $0.isSaving = true
    }
    await store.receive(\.saveFinished) {
      $0.isSaving = false
    }
    await store.receive(\.delegate.saved)
    #expect(saved.value == [.mapLocal(rule)])
  }

  @Test
  func `the Model button asks for the inline JSON's model, and is no unsaved change`() async {
    var inline = rule
    inline.responseSource = .inlineBody
    inline.responseBody = #"{"id": 1}"#
    inline.responseContentType = "application/json"
    let schema = ModelSchema(kind: .object, properties: [.init(name: "id", schema: ModelSchema(kind: .integer))])
    let store = TestStore(
      initialState: MapLocalEditorFeature.State(mode: .edit(inline), spaceId: spaceId, id: UUID(0))
    ) {
      MapLocalEditorFeature()
    } withDependencies: {
      $0.rules.mapLocalSchema = { id in id == inline.id ? schema : nil }
    }
    #expect(store.state.modelSource == nil)

    await store.send(.modelButtonTapped) {
      $0.isOpeningModel = true
    }
    await store.receive(\.modelSchemaLoaded) {
      $0.modelSchema = schema
      $0.isOpeningModel = false
      $0.showsModel = true
    }
    #expect(store.state.modelSource == #"{"id": 1}"#)
    #expect(store.state.hasChanges == false)

    await store.send(.binding(.set(\.draft.responseBody, #"{"id": 2}"#))) {
      $0.draft.responseBody = #"{"id": 2}"#
    }
    #expect(store.state.modelSource == #"{"id": 2}"#)
    await store.send(.binding(.set(\.draft.inlineFormat, .text))) {
      $0.draft.inlineFormat = .text
    }
    #expect(store.state.modelSource == nil)

    await store.send(.binding(.set(\.draft.inlineFormat, .json))) {
      $0.draft.inlineFormat = .json
    }
    await store.send(.modelButtonTapped) {
      $0.showsModel = false
    }
    #expect(store.state.modelSource == nil)
  }

  @Test
  func `a blocked save shows what is missing without saving`() async {
    var state = MapLocalEditorFeature.State(mode: .create(), spaceId: spaceId, id: UUID(0))
    state.draft.responseSource = .localFile
    let store = TestStore(initialState: state) {
      MapLocalEditorFeature()
    }
    #expect(store.state.saveBlockedReason == "Enter a URL pattern to match.")

    await store.send(.saveTapped) {
      $0.draft.hasAttemptedSave = true
      $0.inPlaceSave.blockedCount = 1
    }
    await store.send(.binding(.set(\.draft.matchPattern, "*/orders"))) {
      $0.draft.matchPattern = "*/orders"
      $0.draft.hasLeftURLField = true
    }
    #expect(store.state.saveBlockedReason == "Choose a local file")
  }

  @Test
  func `Browse puts the chosen file in the draft`() async {
    let store = TestStore(initialState: MapLocalEditorFeature.State(mode: .create(), spaceId: spaceId, id: UUID(0))) {
      MapLocalEditorFeature()
    } withDependencies: {
      $0.rules.chooseLocalFile = { "/tmp/orders.json" }
    }

    await store.send(.browseFileTapped)
    await store.receive(\.localFileChosen) {
      $0.draft.localPath = "/tmp/orders.json"
    }
  }

  @Test
  func `a read-only rule can still point at a file on this Mac`() async {
    var shared = rule
    shared.responseSource = .localFile
    shared.localPath = ""
    let bound = LockIsolated<[String?]>([])
    let store = TestStore(
      initialState: MapLocalEditorFeature.State(mode: .edit(shared), spaceId: spaceId, id: UUID(0), isReadOnly: true)
    ) {
      MapLocalEditorFeature()
    } withDependencies: {
      $0.rules.chooseLocalFile = { "/tmp/orders.json" }
      $0.rules.setMapLocalFile = { path, ruleID, space in
        #expect(ruleID == UUID(1))
        #expect(space == UUID(9))
        bound.withValue { $0.append(path) }
        return true
      }
    }

    await store.send(.chooseLocalFileTapped)
    await store.receive(\.localFileBound) {
      $0.draft.localPath = "/tmp/orders.json"
      $0.baseline.localPath = "/tmp/orders.json"
    }
    #expect(bound.value == ["/tmp/orders.json"])
    #expect(!store.state.hasChanges)
  }

  @Test
  func `⌘S saves the body and leaves the editor open, and what is typed next is a new change`() async {
    let saved = LockIsolated<[RuleDraft]>([])
    let store = TestStore(initialState: MapLocalEditorFeature.State(mode: .edit(rule), spaceId: spaceId, id: UUID(0))) {
      MapLocalEditorFeature()
    } withDependencies: {
      $0.rules.saveRule = { draft, isNew, _ in
        #expect(!isNew)
        saved.withValue { $0.append(draft) }
        return SavedRule()
      }
    }
    var edited = rule
    edited.responseBody = #"{"orders": []}"#
    await store.send(.binding(.set(\.draft.responseBody, #"{"orders": []}"#))) {
      $0.draft.responseBody = #"{"orders": []}"#
    }

    let content = store.state.content
    await store.send(.saveShortcutPressed) {
      $0.draft.hasAttemptedSave = true
      $0.inPlaceSave.sent = content
    }
    await store.receive(\.inPlaceSaveFinished) {
      $0.inPlaceSave.sent = nil
      $0.inPlaceSave.savedCount = 1
      $0.baseline = edited
    }
    await store.receive(\.delegate.savedInPlace)
    #expect(!store.state.hasChanges)
    expectNoDifference(saved.value, [.mapLocal(edited)])

    await store.send(.binding(.set(\.draft.responseBody, "{}"))) { $0.draft.responseBody = "{}" }
    #expect(store.state.hasChanges)
  }

  @Test
  func `a new rule is a saved one from its first ⌘S on, and the next isn't new`() async {
    let isNewSaves = LockIsolated<[Bool]>([])
    let store = TestStore(
      initialState: MapLocalEditorFeature.State(mode: .create(prefill: rule), spaceId: spaceId, id: UUID(0))
    ) {
      MapLocalEditorFeature()
    } withDependencies: {
      $0.rules.saveRule = { _, isNew, _ in
        isNewSaves.withValue { $0.append(isNew) }
        return SavedRule()
      }
    }
    var content = store.state.content
    await store.send(.saveShortcutPressed) {
      $0.draft.hasAttemptedSave = true
      $0.inPlaceSave.sent = content
    }
    await store.receive(\.inPlaceSaveFinished) {
      $0.inPlaceSave.sent = nil
      $0.inPlaceSave.savedCount = 1
      $0.isEditing = true
    }
    await store.receive(\.delegate.savedInPlace)

    await store.send(.statusChosen(404)) { $0.draft.statusCode = "404" }
    content = store.state.content
    await store.send(.saveShortcutPressed) { $0.inPlaceSave.sent = content }
    await store.receive(\.inPlaceSaveFinished) {
      $0.inPlaceSave.sent = nil
      $0.inPlaceSave.savedCount = 2
      $0.baseline.statusCode = 404
      $0.baselineStatusCode = "404"
    }
    await store.receive(\.delegate.savedInPlace)
    expectNoDifference(isNewSaves.value, [true, false])
  }

  @Test
  func `the rules that its saves switched off are kept for the host, also those of an earlier ⌘S`() async {
    let store = TestStore(
      initialState: MapLocalEditorFeature.State(mode: .create(prefill: rule), spaceId: spaceId, id: UUID(0))
    ) {
      MapLocalEditorFeature()
    } withDependencies: {
      $0.rules.saveRule = { _, isNew, _ in
        SavedRule(switchedOff: isNew ? [UUID(2): "Orders, empty"] : [UUID(3): "Orders, late"])
      }
    }
    store.exhaustivity = .off

    await store.send(.saveShortcutPressed)
    await store.receive(\.rivalsSwitchedOff)
    await store.receive(\.delegate.savedInPlace)
    expectNoDifference(store.state.switchedOff, [UUID(2): "Orders, empty"])

    await store.send(.saveTapped)
    await store.receive(\.delegate.saved)
    expectNoDifference(store.state.switchedOff, [UUID(2): "Orders, empty", UUID(3): "Orders, late"])
  }

  @Test
  func `⌘S and ⌘↩ on a rule that can't be saved ask for the field in its way`() async {
    let store = TestStore(initialState: MapLocalEditorFeature.State(mode: .create(), spaceId: spaceId, id: UUID(0))) {
      MapLocalEditorFeature()
    }
    await store.send(.saveShortcutPressed) {
      $0.draft.hasAttemptedSave = true
      $0.inPlaceSave.blockedCount = 1
    }
    await store.send(.saveTapped) { $0.inPlaceSave.blockedCount = 2 }

    var draft = store.state.draft
    draft.responseSource = .localFile
    #expect(draft.blockedField == .pattern)
    draft.matchPattern = "*/orders"
    draft.matchLimitChoice = .several
    draft.severalTimes = "0"
    draft.statusCode = "9"
    #expect(draft.blockedField == .matchLimit)
    draft.severalTimes = "3"
    #expect(draft.blockedField == .status)
    draft.statusCode = "200"
    #expect(draft.blockedField == .localPath)
    draft.responseSource = .inlineBody
    #expect(draft.blockedField == nil)
    #expect(draft.saveBlockedReason == nil)
  }

  @Test
  func `headers are added and removed`() async {
    let store = TestStore(initialState: MapLocalEditorFeature.State(mode: .edit(rule), spaceId: spaceId, id: UUID(0))) {
      MapLocalEditorFeature()
    } withDependencies: {
      $0.uuid = .incrementing
    }

    await store.send(.addHeaderTapped) {
      $0.draft.headers = [MapLocalHeaderDraft(id: UUID(0), name: "", value: "")]
    }
    #expect(store.state.hasChanges)
    await store.send(.removeHeaderTapped(UUID(0))) {
      $0.draft.headers = []
    }
    #expect(!store.state.hasChanges)
  }

  @Test
  func `a saved rule's switch acts at once, and leaves the other edits unsaved`() async {
    let switched = LockIsolated<[Bool]>([])
    let store = TestStore(initialState: MapLocalEditorFeature.State(mode: .edit(rule), spaceId: spaceId, id: UUID(0))) {
      MapLocalEditorFeature()
    } withDependencies: {
      $0.rules.setRuleEnabled = { id, isEnabled, space in
        #expect(id == UUID(1))
        #expect(space == UUID(9))
        switched.withValue { $0.append(isEnabled) }
      }
    }

    await store.send(.enabledToggled(false)).finish()
    #expect(switched.value == [false])

    await store.send(.binding(.set(\.draft.responseBody, "[]"))) { $0.draft.responseBody = "[]" }
    var off = rule
    off.isEnabled = false
    var followed = store.state
    followed.followSwitch(in: RulesSnapshot(mapLocal: [off]))
    var expected = store.state
    expected.draft.isEnabled = false
    expected.baseline.isEnabled = false
    expectNoDifference(followed, expected)
    #expect(!followed.isOn)
    #expect(followed.hasChanges)
    followed.draft.responseBody = "{}"
    #expect(!followed.hasChanges)
  }

  @Test
  func `a new rule's switch is saved with it`() async {
    let store = TestStore(
      initialState: MapLocalEditorFeature.State(mode: .create(prefill: rule), spaceId: spaceId, id: UUID(0))
    ) {
      MapLocalEditorFeature()
    }
    await store.send(.enabledToggled(false)) { $0.draft.isEnabled = false }
    #expect(!store.state.isOn)
    #expect(store.state.hasChanges)
  }

  @Test
  func `a rule that waits for its file shows as off, and can't be switched until it has one`() async {
    var waiting = rule
    waiting.responseSource = .localFile
    waiting.localPath = ""
    var state = MapLocalEditorFeature.State(mode: .edit(waiting), spaceId: spaceId, id: UUID(0))
    state.followSwitch(in: RulesSnapshot(mapLocal: [waiting]))
    #expect(!state.isOn)
    #expect(!state.hasChanges)

    let store = TestStore(initialState: state) { MapLocalEditorFeature() }
    await store.send(.enabledToggled(true))

    waiting.localPath = "/tmp/orders.json"
    state.followSwitch(in: RulesSnapshot(mapLocal: [waiting]))
    #expect(state.isOn)
  }
}
