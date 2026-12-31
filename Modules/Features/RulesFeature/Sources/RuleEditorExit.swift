import ComposableArchitecture
import Foundation
import LensFoundation
import RuleEditorFeature
import RulesClient

public enum RuleEditorExit: Equatable, Sendable {
  case close
  case openRule(UUID)
  case newRule(RuleTree.Kind)
  case leaveSpace(SpaceExit)
}

extension AlertState where Action == RulesFeature.ExitAnswer {
  static func saving(_ editor: RuleEditor.State, before exit: SpaceExit) -> Self {
    let title = shortened(editor.title)
    return AlertState {
      TextState("Saving changes to “\(title)”…")
    } actions: {
      ButtonState(role: .cancel) {
        TextState("Cancel")
      }
    } message: {
      switch exit {
      case .switchSpace: TextState("Lens switches Spaces as soon as they're saved.")
      case .quit: TextState("Lens quits as soon as they're saved.")
      }
    }
  }
}
