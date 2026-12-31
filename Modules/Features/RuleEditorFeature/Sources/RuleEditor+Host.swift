import BreakpointEditorFeature
import Foundation
import LensFoundation
import MapLocalEditorFeature
import RewriteEditorFeature
import RuleEditorUI
import RulesClient

extension RuleEditor {
  public enum Outcome: Equatable, Sendable {
    case closeRequested
    case failed
    case saved
    case savedInPlace
  }
}

extension RuleEditor.Action {
  public var outcome: RuleEditor.Outcome? {
    switch self {
    case .breakpoint(.delegate(.closeRequested)),
         .mapLocal(.delegate(.closeRequested)),
         .rewrite(.delegate(.closeRequested)):
      .closeRequested

    case .breakpoint(.delegate(.saved)), .mapLocal(.delegate(.saved)), .rewrite(.delegate(.saved)):
      .saved

    case .breakpoint(.delegate(.savedInPlace)),
         .mapLocal(.delegate(.savedInPlace)),
         .rewrite(.delegate(.savedInPlace)):
      .savedInPlace

    case .breakpoint(.saveFinished(succeeded: false)), .breakpoint(.inPlaceSaveFinished(succeeded: false)),
         .mapLocal(.saveFinished(succeeded: false)), .mapLocal(.inPlaceSaveFinished(succeeded: false)),
         .rewrite(.saveFinished(succeeded: false)), .rewrite(.inPlaceSaveFinished(succeeded: false)):
      .failed

    default:
      nil
    }
  }

  public var isSave: Bool {
    switch self {
    case .breakpoint(.saveTapped), .breakpoint(.saveShortcutPressed),
         .mapLocal(.saveTapped), .mapLocal(.saveShortcutPressed),
         .rewrite(.saveTapped), .rewrite(.saveShortcutPressed):
      true

    default:
      false
    }
  }
}

extension RuleEditor.State {
  public var title: String {
    switch self {
    case let .breakpoint(state): BreakpointRuleSummary.displayName(for: state.draftRule)
    case let .mapLocal(state): MapLocalRuleSummary.displayName(for: state.draft.makeRule())
    case let .rewrite(state): RewriteRuleSummary.displayName(for: state.draftRule)
    }
  }

  public var saveBlockedReason: String? {
    switch self {
    case let .breakpoint(state): state.saveBlockedReason
    case let .mapLocal(state): state.saveBlockedReason
    case let .rewrite(state): state.saveBlockedReason
    }
  }

  public var saveError: String? {
    switch self {
    case let .breakpoint(state): state.saveError
    case let .mapLocal(state): state.saveError
    case let .rewrite(state): state.saveError
    }
  }

  public var blockedPart: RuleEditorPart? {
    guard saveBlockedReason != nil else { return nil }
    let field =
      switch self {
      case let .breakpoint(state): state.blockedField
      case let .mapLocal(state): state.draft.blockedField
      case let .rewrite(state): state.blockedField
      }
    return field.map(RuleEditorPart.field) ?? .header
  }

  public var isBeingSaved: Bool {
    switch self {
    case let .breakpoint(state): state.isSaving || state.inPlaceSave.isUnderWay
    case let .mapLocal(state): state.isSaving || state.inPlaceSave.isUnderWay
    case let .rewrite(state): state.isSaving || state.inPlaceSave.isUnderWay
    }
  }

  public var isSavingInPlace: Bool {
    switch self {
    case let .breakpoint(state): state.isSavingInPlace
    case let .mapLocal(state): state.isSavingInPlace
    case let .rewrite(state): state.isSavingInPlace
    }
  }

  public mutating func followSwitch(in rules: RulesSnapshot) {
    switch self {
    case var .breakpoint(state):
      state.followSwitch(in: rules)
      self = .breakpoint(state)

    case var .mapLocal(state):
      state.followSwitch(in: rules)
      self = .mapLocal(state)

    case var .rewrite(state):
      state.followSwitch(in: rules)
      self = .rewrite(state)
    }
  }

  public var closeTapped: RuleEditor.Action {
    switch self {
    case .breakpoint: .breakpoint(.closeTapped)
    case .mapLocal: .mapLocal(.closeTapped)
    case .rewrite: .rewrite(.closeTapped)
    }
  }

  public var saveTapped: RuleEditor.Action {
    switch self {
    case .breakpoint: .breakpoint(.saveTapped)
    case .mapLocal: .mapLocal(.saveTapped)
    case .rewrite: .rewrite(.saveTapped)
    }
  }

  public var saveShortcutPressed: RuleEditor.Action {
    switch self {
    case .breakpoint: .breakpoint(.saveShortcutPressed)
    case .mapLocal: .mapLocal(.saveShortcutPressed)
    case .rewrite: .rewrite(.saveShortcutPressed)
    }
  }
}
