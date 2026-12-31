import BreakpointEditorFeature
import ComposableArchitecture
import Foundation
import MapLocalEditorFeature
import RewriteEditorFeature

@Reducer
public enum RuleEditor {
  case breakpoint(BreakpointEditorFeature)
  case mapLocal(MapLocalEditorFeature)
  case rewrite(RewriteEditorFeature)
}

extension RuleEditor.State: Equatable {
}

extension RuleEditor.Action: Equatable {
}

extension RuleEditor.State {
  public var id: UUID {
    switch self {
    case let .breakpoint(state): state.id
    case let .mapLocal(state): state.id
    case let .rewrite(state): state.id
    }
  }
}
