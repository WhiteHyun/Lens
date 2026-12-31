import BreakpointEditorFeature
import Foundation
import MapLocalEditorFeature
import RewriteEditorFeature

public enum AddedRule: Equatable, Sendable {
  case breakpoint(UUID, isArmed: Bool)
  case mapLocal(UUID, switchedOff: [UUID: String] = [:])
  case rewrite(UUID)
  case savedMapLocal(UUID, switchedOff: [UUID: String] = [:])

  public var id: UUID {
    switch self {
    case let .breakpoint(id, _), let .mapLocal(id, _), let .rewrite(id), let .savedMapLocal(id, _): id
    }
  }
}

extension AddedRule {
  init(_ editor: RuleEditor.State) {
    switch editor {
    case let .breakpoint(state): self = .breakpoint(state.ruleID, isArmed: state.isArmed)
    case let .mapLocal(state): self = .mapLocal(state.draft.ruleID, switchedOff: state.switchedOff)
    case let .rewrite(state): self = .rewrite(state.ruleID)
    }
  }
}
