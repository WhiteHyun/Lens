import ComposableArchitecture
import Foundation
import LensFoundation
import ProxyEngine
import RuleDevicesFeature
import RuleEditorUI
import RulesClient

@Reducer
public struct RewriteEditorFeature {
  @ObservableState
  public struct State: Equatable, Identifiable {
    public let id: UUID
    public let spaceId: UUID
    public var isEnabled = true
    public var name = ""
    public var matchPattern = ""
    public var matchMethod = "Any"
    public var matchMode: MatchMode = .glob
    public var actions: [RewriteAction] = []
    public var isSaving = false
    public var inPlaceSave: InPlaceSave<RewriteRule> = .init()
    public var saveError: String?
    public let isReadOnly: Bool
    public let canSwitch: Bool
    public var baseline: RewriteRule
    public internal(set) var isNew: Bool
    public let ruleID: UUID
    public internal(set) var sentFrom: RuleSentFrom.State

    public init(
      rule: RewriteRule?,
      spaceId: UUID,
      id: UUID,
      isReadOnly: Bool = false,
      canSwitch: Bool? = nil,
      isNew: Bool? = nil,
    ) {
      self.id = id
      self.spaceId = spaceId
      self.isReadOnly = isReadOnly
      self.canSwitch = canSwitch ?? !isReadOnly
      self.isNew = isNew ?? (rule == nil)
      ruleID = rule?.id ?? id
      sentFrom = RuleSentFrom.State(ruleID: rule?.id ?? id, keepsLimit: !self.canSwitch)
      if let rule {
        isEnabled = rule.isEnabled
        name = rule.name == RewriteRuleSummary.generatedName(for: rule) ? "" : rule.name
        matchPattern = rule.matchPattern ?? ""
        matchMethod = rule.matchMethod ?? "Any"
        matchMode = rule.matchMode
        actions = rule.actions
      }
      baseline = RewriteRule()
      baseline = draftRule
    }

    public mutating func followSwitch(in rules: RulesSnapshot) {
      sentFrom.follow(rules.tree)
      guard
        !isNew, !isSaving, !inPlaceSave.isUnderWay,
        let rule = rules.rewrite.first(where: { $0.id == ruleID }),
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

    public var draftRule: RewriteRule {
      var rule = unnamedDraft
      let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
      rule.name = name.isEmpty ? RewriteRuleSummary.generatedName(for: rule) : name
      return rule
    }

    public var placeholderName: String {
      RewriteRuleSummary.generatedName(for: unnamedDraft)
    }

    public var saveBlockedReason: String? {
      Self.validationError(for: draftRule)
    }

    private var unnamedDraft: RewriteRule {
      RewriteRule(
        id: ruleID,
        isEnabled: isEnabled,
        name: "",
        matchPattern: matchPattern.isEmpty ? nil : matchPattern,
        matchMethod: matchMethod == "Any" ? nil : matchMethod,
        matchMode: matchMode,
        actions: actions,
      )
    }

    public var showsSaveBlockedReason: Bool {
      !actions.isEmpty || blockedField != nil || inPlaceSave.blockedCount > 0
    }

    public var blockedField: RuleEditorField? {
      if Self.hasInvalidPattern(draftRule) {
        return .pattern
      }
      guard let action = actions.first(where: { Self.actionValidationError($0) != nil }) else { return nil }
      return switch (action.type, action.phase) {
      case (.modifyURL, .response), (.setStatusCode, .request): nil
      default: .action(action.id)
      }
    }

    private nonisolated static func hasInvalidPattern(_ rule: RewriteRule) -> Bool {
      guard rule.matchMode == .regex, let pattern = rule.matchPattern else { return false }
      return (try? Regex(pattern)) == nil
    }

    public nonisolated static func validationError(for rule: RewriteRule) -> String? {
      if hasInvalidPattern(rule) {
        return String(localized: "Enter a valid regular expression for the URL pattern.")
      }
      guard !rule.actions.isEmpty else { return String(localized: "Add at least one action before saving.") }
      return rule.actions.compactMap(actionValidationError).first
    }

    public nonisolated static func actionValidationError(_ action: RewriteAction) -> String? {
      if !action.isActionable {
        switch action.type {
        case .addHeader, .modifyHeader, .removeHeader:
          return String(localized: "Enter a header name.")

        case .modifyBody:
          return String(localized: "Enter the text to find.")

        case .modifyURL:
          return action.phase != .request
            ? String(localized: "URL changes apply to requests.")
            : String(localized: "Enter the text to find.")

        case .setStatusCode:
          return action.phase != .response
            ? String(localized: "Status codes apply to responses.")
            : String(localized: "Use a status code from 100 to 599.")

        case .replaceBody:
          break
        }
      }
      if
        [.modifyBody, .modifyURL].contains(action.type), action.useRegex,
        (try? NSRegularExpression(pattern: action.findPattern, options: .caseInsensitive)) == nil {
        return String(localized: "Enter a valid regular expression for Find.")
      }
      return nil
    }
  }

  public enum Action: BindableAction, Equatable {
    case addActionTapped
    case binding(BindingAction<State>)
    case closeTapped
    case delegate(Delegate)
    case enabledToggled(Bool)
    case inPlaceSaveFinished(succeeded: Bool)
    case removeActionTapped(RewriteAction.ID)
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
  @Dependency(\.uuid) var uuid

  public init() {
  }

  public var body: some Reducer<State, Action> {
    BindingReducer()
    Scope(state: \.sentFrom, action: \.sentFrom) {
      RuleSentFrom()
    }
    Reduce { state, action in
      switch action {
      case .addActionTapped:
        state.actions.append(RewriteAction(id: uuid()))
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

      case let .removeActionTapped(id):
        state.actions.removeAll { $0.id == id }
        return .none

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
    let draft = RuleDraft.rewrite(state.draftRule)
    let isNew = state.isNew
    let spaceId = state.spaceId
    return .run { [rules] send in
      await send(.saveFinished(succeeded: rules.saveRule(draft, isNew, spaceId) != nil))
    }
  }

  private func saveInPlace(_ rule: RewriteRule, _ state: State) -> Effect<Action> {
    let isNew = state.isNew
    let spaceId = state.spaceId
    return .run { [rules] send in
      await send(.inPlaceSaveFinished(succeeded: rules.saveRule(.rewrite(rule), isNew, spaceId) != nil))
    }
  }

  private func saveFailed(_ state: inout State) -> Effect<Action> {
    state.isSaving = false
    state.saveError = String(localized: "Could not save this rule. Your changes are still here; try again.")
    return .none
  }
}
