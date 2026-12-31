import BreakpointEditorFeature
import ComposableArchitecture
import Foundation
import MapLocalEditorFeature
import RewriteEditorFeature
import RulesClient

@Reducer
public struct RuleEditorSheet {
  @ObservableState
  public struct State: Equatable {
    public var editor: RuleEditor.State
    public var isFinished = false
    public var addedRule: AddedRule?
    @Presents public var alert: AlertState<RuleExitAnswer>?
    public var failedCount = 0
    var hasSaved = false
    @ObservationStateIgnored var rules: RulesSnapshot = .init()
    let isForNewRule: Bool

    public init(editor: RuleEditor.State) {
      self.editor = editor
      isForNewRule = editor.isNew
    }
  }

  public enum Action: Equatable {
    case alert(PresentationAction<RuleExitAnswer>)
    case editor(RuleEditor.Action)
    case snapshotLoaded(RulesSnapshot)
    case task
  }

  @Dependency(\.rules) var rules

  public init() {
  }

  public var body: some Reducer<State, Action> {
    Scope(state: \.editor, action: \.editor) {
      RuleEditor.body
    }
    Reduce { state, action in
      defer { state.editor.followSwitch(in: state.rules) }
      switch action {
      case .alert(.presented(.discard)):
        finish(&state)
        return .none

      case .alert(.presented(.save)):
        return .send(.editor(state.editor.saveTapped))

      case .alert:
        return .none

      case let .editor(action):
        switch action.outcome {
        case .closeRequested:
          if state.editor.hasChanges || state.editor.isBeingSaved {
            state.alert = .saveChanges(to: state.editor)
          } else {
            finish(&state)
          }

        case .saved:
          state.hasSaved = true
          finish(&state)

        case .savedInPlace:
          state.hasSaved = true

        case .failed:
          state.failedCount += 1

        case nil:
          break
        }
        return .none

      case let .snapshotLoaded(snapshot):
        state.rules = snapshot
        return .none

      case .task:
        return .run { [rules] send in
          for await snapshot in await rules.snapshots() {
            await send(.snapshotLoaded(snapshot))
          }
        }
      }
    }
    .ifLet(\.$alert, action: \.alert)
  }

  private func finish(_ state: inout State) {
    if state.hasSaved {
      if state.isForNewRule {
        state.addedRule = AddedRule(state.editor)
      } else if case let .mapLocal(editor) = state.editor {
        state.addedRule = .savedMapLocal(editor.draft.ruleID, switchedOff: editor.switchedOff)
      }
    }
    state.isFinished = true
  }
}

extension RuleEditor.State {
  public var hasChanges: Bool {
    switch self {
    case let .breakpoint(state): state.hasChanges
    case let .mapLocal(state): state.hasChanges
    case let .rewrite(state): state.hasChanges
    }
  }

  public var isNew: Bool {
    switch self {
    case let .breakpoint(state): state.isNew
    case let .mapLocal(state): !state.isEditing
    case let .rewrite(state): state.isNew
    }
  }

  public var isBusy: Bool {
    switch self {
    case let .breakpoint(state): state.isSaving
    case let .mapLocal(state): state.isSaving
    case let .rewrite(state): state.isSaving
    }
  }
}
