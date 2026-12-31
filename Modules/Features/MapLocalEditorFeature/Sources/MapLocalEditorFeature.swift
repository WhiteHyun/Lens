import CodeEditorUI
import ComposableArchitecture
import Foundation
import LensFoundation
import ModelCodeKit
import ProxyEngine
import RuleDevicesFeature
import RulesClient

@Reducer
public struct MapLocalEditorFeature {
  @ObservableState
  public struct State: Equatable, Identifiable {
    public let id: UUID
    public let spaceId: UUID
    public var draft: MapLocalEditorDraft
    public var isSaving = false
    public var inPlaceSave: InPlaceSave<Content> = .init()
    public var saveError: String?
    public internal(set) var switchedOff: [UUID: String] = [:]
    public var showsModel = false
    var isOpeningModel = false
    public var modelSchema: ModelSchema?
    public var modelSource: String? {
      showsModel && draft.responseSource == .inlineBody && draft.inlineFormat == .json ? draft.responseBody : nil
    }

    public let isReadOnly: Bool
    public let canSwitch: Bool
    public internal(set) var sentFrom: RuleSentFrom.State
    var needsLocalFile = false
    public internal(set) var isEditing: Bool
    public internal(set) var baseline: MapLocalRule
    var baselineStatusCode: String
    var baselineHeaders: [MapLocalHeaderDraft]

    public init(
      mode: MapLocalEditorMode,
      spaceId: UUID,
      id: UUID,
      isReadOnly: Bool = false,
      canSwitch: Bool? = nil,
    ) {
      self.id = id
      self.spaceId = spaceId
      self.isReadOnly = isReadOnly
      self.canSwitch = canSwitch ?? !isReadOnly
      isEditing = mode.isEditing
      let draft = MapLocalEditorDraft(mode: mode, newRuleID: id)
      self.draft = draft
      sentFrom = RuleSentFrom.State(ruleID: draft.ruleID, keepsLimit: !self.canSwitch)
      baseline = draft.makeRule()
      baselineStatusCode = draft.statusCode
      baselineHeaders = draft.headers
    }

    public mutating func followSwitch(in rules: RulesSnapshot) {
      sentFrom.follow(rules.tree)
      guard
        isEditing, !isSaving, !inPlaceSave.isUnderWay,
        let rule = rules.mapLocal.first(where: { $0.id == draft.ruleID })
      else { return }
      if draft.isEnabled != rule.isEnabled || baseline.isEnabled != rule.isEnabled {
        draft.isEnabled = rule.isEnabled
        baseline.isEnabled = rule.isEnabled
      }
      if needsLocalFile != rule.needsLocalFile {
        needsLocalFile = rule.needsLocalFile
      }
    }

    public var isOn: Bool {
      draft.isEnabled && !needsLocalFile
    }

    public struct Content: Equatable, Sendable {
      public var rule: MapLocalRule
      var statusCode: String
      var headers: [MapLocalHeaderDraft]
    }

    var content: Content {
      Content(rule: draft.makeRule(), statusCode: draft.statusCode, headers: draft.headers)
    }

    public var hasChanges: Bool {
      content != Content(rule: baseline, statusCode: baselineStatusCode, headers: baselineHeaders)
    }

    public var isSavingInPlace: Bool {
      inPlaceSave.covers(content)
    }

    public var saveBlockedReason: String? {
      draft.saveBlockedReason
    }

    mutating func markSaved(_ saved: Content) {
      baseline = saved.rule
      baselineStatusCode = saved.statusCode
      baselineHeaders = saved.headers
    }
  }

  public enum Action: BindableAction, Equatable {
    case addHeaderTapped
    case binding(BindingAction<State>)
    case browseFileTapped
    case chooseLocalFileTapped
    case closeTapped
    case contentTypeChosen(String?)
    case delegate(Delegate)
    case enabledToggled(Bool)
    case inPlaceSaveFinished(succeeded: Bool)
    case localFileBound(String)
    case localFileChosen(String)
    case modelButtonTapped
    case modelSchemaLoaded(ModelSchema?)
    case removeHeaderTapped(MapLocalHeaderDraft.ID)
    case rivalsSwitchedOff([UUID: String])
    case saveFinished(succeeded: Bool)
    case saveShortcutPressed
    case saveTapped
    case sentFrom(RuleSentFrom.Action)
    case statusChosen(Int)

    @CasePathable
    public enum Delegate: Equatable {
      case closeRequested
      case saved
      case savedInPlace
    }
  }

  @Dependency(\.rules) var rules
  @Dependency(\.uuid) var uuid

  public init() {
  }

  public var body: some Reducer<State, Action> {
    BindingReducer()
      .onChange(of: \.draft.matchPattern) { _, _ in
        Reduce { state, _ in
          state.draft.hasLeftURLField = true
          return .none
        }
      }
    Scope(state: \.sentFrom, action: \.sentFrom) {
      RuleSentFrom()
    }
    Reduce { state, action in
      switch action {
      case .addHeaderTapped:
        state.draft.headers.append(MapLocalHeaderDraft(id: uuid(), name: "", value: ""))
        return .none

      case .binding, .delegate, .sentFrom:
        return .none

      case .browseFileTapped:
        return .run { [rules] send in
          guard let path = await rules.chooseLocalFile() else { return }
          await send(.localFileChosen(path))
        }

      case .chooseLocalFileTapped:
        let ruleID = state.draft.ruleID
        let spaceId = state.spaceId
        return .run { [rules] send in
          guard let path = await rules.chooseLocalFile(), await rules.setMapLocalFile(path, ruleID, spaceId) else {
            return
          }
          await send(.localFileBound(path))
        }

      case .closeTapped:
        guard !state.isSaving else { return .none }
        guard !state.isSavingInPlace else {
          state.isSaving = true
          return .none
        }
        return .send(.delegate(.closeRequested))

      case .modelButtonTapped:
        guard !state.isOpeningModel else {
          state.isOpeningModel = false
          return .none
        }
        guard !state.showsModel else {
          state.showsModel = false
          return .none
        }
        guard state.isEditing else {
          state.showsModel = true
          return .none
        }
        state.isOpeningModel = true
        let ruleID = state.draft.ruleID
        return .run { [rules] send in
          await send(.modelSchemaLoaded(rules.mapLocalSchema(ruleID)))
        }

      case let .modelSchemaLoaded(schema):
        state.modelSchema = schema
        if state.isOpeningModel {
          state.isOpeningModel = false
          state.showsModel = true
        }
        return .none

      case let .contentTypeChosen(contentType):
        state.draft.responseContentTypeOverride = contentType
        state.draft.inlineFormat =
          state.draft.resolvedResponseMetadata.contentType.lowercased().contains("json") ? .json : .text
        return .none

      case let .enabledToggled(isEnabled):
        guard
          state.canSwitch, !state.needsLocalFile, !state.isSaving, !state.inPlaceSave.isUnderWay
        else { return .none }
        guard state.isEditing else {
          state.draft.isEnabled = isEnabled
          return .none
        }
        let ruleID = state.draft.ruleID
        let spaceId = state.spaceId
        return .run { [rules] _ in await rules.setRuleEnabled(ruleID, isEnabled, spaceId) }

      case let .inPlaceSaveFinished(succeeded):
        guard let saved = state.inPlaceSave.end(succeeded: succeeded) else { return saveFailed(&state) }
        state.markSaved(saved)
        state.isEditing = true
        if let next = state.inPlaceSave.sent {
          return .concatenate(.send(.delegate(.savedInPlace)), saveInPlace(next, state))
        }
        guard state.isSaving else {
          state.inPlaceSave.savedCount += 1
          return .send(.delegate(.savedInPlace))
        }
        return state.hasChanges
          ? .concatenate(.send(.delegate(.savedInPlace)), saveToClose(state))
          : .send(.delegate(.saved))

      case let .localFileBound(path):
        state.draft.localPath = path
        state.baseline.localPath = path
        return .none

      case let .localFileChosen(path):
        state.draft.localPath = path
        return .none

      case let .removeHeaderTapped(id):
        state.draft.headers.removeAll { $0.id == id }
        return .none

      case let .rivalsSwitchedOff(rivals):
        state.switchedOff.merge(rivals) { _, name in name }
        return .none

      case .saveShortcutPressed:
        guard !state.isReadOnly, !state.isSaving else { return .none }
        state.draft.hasAttemptedSave = true
        guard state.saveBlockedReason == nil else {
          state.inPlaceSave.blockedCount += 1
          return .none
        }
        state.saveError = nil
        let content = state.content
        guard state.inPlaceSave.begin(content, isUnsaved: !state.isEditing || state.hasChanges) else { return .none }
        return saveInPlace(content, state)

      case .saveTapped:
        guard !state.isReadOnly, !state.isSaving else { return .none }
        state.draft.hasAttemptedSave = true
        guard state.saveBlockedReason == nil else {
          state.inPlaceSave.blockedCount += 1
          return .none
        }
        state.isSaving = true
        state.saveError = nil
        return state.inPlaceSave.isUnderWay ? .none : saveToClose(state)

      case let .saveFinished(succeeded):
        guard succeeded else { return saveFailed(&state) }
        state.isSaving = false
        state.markSaved(state.content)
        return .send(.delegate(.saved))

      case let .statusChosen(code):
        state.draft.statusCode = "\(code)"
        return .none
      }
    }
  }

  private func saveToClose(_ state: State) -> Effect<Action> {
    let draft = RuleDraft.mapLocal(state.draft.makeRule())
    let isNew = !state.isEditing
    let spaceId = state.spaceId
    return .run { [rules] send in
      let saved = await rules.saveRule(draft, isNew, spaceId)
      if let rivals = saved?.switchedOff, !rivals.isEmpty {
        await send(.rivalsSwitchedOff(rivals))
      }
      await send(.saveFinished(succeeded: saved != nil))
    }
  }

  private func saveInPlace(_ content: State.Content, _ state: State) -> Effect<Action> {
    let isNew = !state.isEditing
    let spaceId = state.spaceId
    return .run { [rules] send in
      let saved = await rules.saveRule(.mapLocal(content.rule), isNew, spaceId)
      if let rivals = saved?.switchedOff, !rivals.isEmpty {
        await send(.rivalsSwitchedOff(rivals))
      }
      await send(.inPlaceSaveFinished(succeeded: saved != nil))
    }
  }

  private func saveFailed(_ state: inout State) -> Effect<Action> {
    state.isSaving = false
    state.saveError = String(localized: "Could not save this rule. Your changes are still here; try again.")
    return .none
  }
}
