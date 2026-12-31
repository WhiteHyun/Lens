import ComposableArchitecture
import Foundation
import LensFoundation
import ProxyEngine
import RuleDevicesFeature
import RuleEditorUI
import RulesClient

@Reducer
public struct BreakpointEditorFeature {
  @ObservableState
  public struct State: Equatable, Identifiable {
    public let id: UUID
    public let spaceId: UUID
    public var isEnabled = true
    public var name = ""
    public var matchPattern = ""
    public var matchMethod = "Any"
    public var matchMode: MatchMode = .glob
    public var interceptRequest = true
    public var interceptResponse = false
    public var isSaving = false
    public var inPlaceSave: InPlaceSave<BreakpointRule> = .init()
    public var saveError: String?
    public var isArmed: Bool
    public let isReadOnly: Bool
    public let canSwitch: Bool
    public var baseline: BreakpointRule
    public internal(set) var isNew: Bool
    public let ruleID: UUID
    public internal(set) var sentFrom: RuleSentFrom.State

    public init(
      rule: BreakpointRule?,
      spaceId: UUID,
      id: UUID,
      isReadOnly: Bool = false,
      canSwitch: Bool? = nil,
      isArmed: Bool = true,
      isNew: Bool? = nil,
    ) {
      self.id = id
      self.spaceId = spaceId
      self.isReadOnly = isReadOnly
      self.canSwitch = canSwitch ?? !isReadOnly
      self.isArmed = isArmed
      self.isNew = isNew ?? (rule == nil)
      ruleID = rule?.id ?? id
      sentFrom = RuleSentFrom.State(ruleID: rule?.id ?? id, keepsLimit: !self.canSwitch)
      if let rule {
        isEnabled = rule.isEnabled
        name = rule.name == BreakpointRuleSummary.generatedName(for: rule) ? "" : rule.name
        matchPattern = rule.matchPattern ?? ""
        matchMethod = rule.matchMethod ?? "Any"
        matchMode = rule.matchMode
        interceptRequest = rule.interceptRequest
        interceptResponse = rule.interceptResponse
      }
      baseline = BreakpointRule(name: "")
      baseline = draftRule
    }

    public mutating func followSwitch(in rules: RulesSnapshot) {
      sentFrom.follow(rules.tree)
      guard
        !isNew, !isSaving, !inPlaceSave.isUnderWay,
        let rule = rules.breakpoints.first(where: { $0.id == ruleID }),
        isEnabled != rule.isEnabled || baseline.isEnabled != rule.isEnabled
      else { return }
      isEnabled = rule.isEnabled
      baseline.isEnabled = rule.isEnabled
    }

    public var hasChanges: Bool {
      draftRule != baseline
    }

    public var isSavingInPlace: Bool {
      inPlaceSave.covers(draftRule)
    }

    public var draftRule: BreakpointRule {
      var rule = unnamedDraft
      let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
      rule.name = name.isEmpty ? BreakpointRuleSummary.generatedName(for: rule) : name
      return rule
    }

    public var saveBlockedReason: String? {
      Self.validationError(for: draftRule)
    }

    public var blockedField: RuleEditorField? {
      Self.hasInvalidPattern(draftRule) ? .pattern : nil
    }

    private nonisolated static func hasInvalidPattern(_ rule: BreakpointRule) -> Bool {
      guard rule.matchMode == .regex, let pattern = rule.matchPattern else { return false }
      return (try? Regex(pattern)) == nil
    }

    public nonisolated static func validationError(for rule: BreakpointRule) -> String? {
      if hasInvalidPattern(rule) {
        return String(localized: "Enter a valid regular expression for the URL pattern.")
      }
      guard rule.interceptRequest || rule.interceptResponse else {
        return String(localized: "Choose at least one phase to pause.")
      }
      return nil
    }

    public var placeholderName: String {
      BreakpointRuleSummary.generatedName(for: unnamedDraft)
    }

    private var unnamedDraft: BreakpointRule {
      BreakpointRule(
        id: ruleID,
        isEnabled: isEnabled,
        name: "",
        matchPattern: matchPattern.isEmpty ? nil : matchPattern,
        matchMethod: matchMethod == "Any" ? nil : matchMethod,
        matchMode: matchMode,
        interceptRequest: interceptRequest,
        interceptResponse: interceptResponse,
      )
    }
  }

  public enum Action: BindableAction, Equatable {
    case armedChanged(Bool)
    case armToggled(Bool)
    case binding(BindingAction<State>)
    case closeTapped
    case delegate(Delegate)
    case enabledToggled(Bool)
    case inPlaceSaveFinished(succeeded: Bool)
    case saveFinished(succeeded: Bool)
    case saveShortcutPressed
    case saveTapped
    case sentFrom(RuleSentFrom.Action)

    @CasePathable
    public enum Delegate: Equatable {
      case closeRequested
      case saved
      case savedInPlace
    }
  }

  @Dependency(\.rules) var rules

  public init() {
  }

  public var body: some Reducer<State, Action> {
    BindingReducer()
    Scope(state: \.sentFrom, action: \.sentFrom) {
      RuleSentFrom()
    }
    Reduce { state, action in
      switch action {
      case let .armedChanged(isArmed):
        state.isArmed = isArmed
        return .none

      case .armToggled(true):
        state.isArmed = true
        return .run { [rules] _ in await rules.setBreakpointsArmed(true) }

      case .armToggled(false):
        return .none

      case .binding, .delegate, .sentFrom:
        return .none

      case .closeTapped:
        guard !state.isSaving else { return .none }
        guard !state.isSavingInPlace else {
          state.isSaving = true
          return .none
        }
        return .send(.delegate(.closeRequested))

      case let .enabledToggled(isEnabled):
        guard state.canSwitch, !state.isSaving, !state.inPlaceSave.isUnderWay else { return .none }
        guard !state.isNew else {
          state.isEnabled = isEnabled
          return .none
        }
        let ruleID = state.ruleID
        let spaceId = state.spaceId
        return .run { [rules] _ in await rules.setRuleEnabled(ruleID, isEnabled, spaceId) }

      case let .inPlaceSaveFinished(succeeded):
        guard let saved = state.inPlaceSave.end(succeeded: succeeded) else { return saveFailed(&state) }
        state.baseline = saved
        state.isNew = false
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

      case .saveShortcutPressed:
        guard !state.isSaving, !state.isReadOnly else { return .none }
        guard state.saveBlockedReason == nil else {
          state.inPlaceSave.blockedCount += 1
          return .none
        }
        state.saveError = nil
        let draft = state.draftRule
        guard state.inPlaceSave.begin(draft, isUnsaved: state.isNew || state.hasChanges) else { return .none }
        return saveInPlace(draft, state)

      case .saveTapped:
        guard !state.isSaving, !state.isReadOnly else { return .none }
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
        state.baseline = state.draftRule
        return .send(.delegate(.saved))
      }
    }
  }

  private func saveToClose(_ state: State) -> Effect<Action> {
    let draft = RuleDraft.breakpoint(state.draftRule)
    let isNew = state.isNew
    let spaceId = state.spaceId
    return .run { [rules] send in
      await send(.saveFinished(succeeded: rules.saveRule(draft, isNew, spaceId) != nil))
    }
  }

  private func saveInPlace(_ rule: BreakpointRule, _ state: State) -> Effect<Action> {
    let isNew = state.isNew
    let spaceId = state.spaceId
    return .run { [rules] send in
      await send(.inPlaceSaveFinished(succeeded: rules.saveRule(.breakpoint(rule), isNew, spaceId) != nil))
    }
  }

  private func saveFailed(_ state: inout State) -> Effect<Action> {
    state.isSaving = false
    state.saveError = String(localized: "Could not save this rule. Your changes are still here; try again.")
    return .none
  }
}
