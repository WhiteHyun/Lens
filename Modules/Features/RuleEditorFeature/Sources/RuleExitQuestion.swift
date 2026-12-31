import ComposableArchitecture
import Foundation

public enum RuleExitAnswer: Equatable, Sendable {
  case discard
  case save
}

extension AlertState where Action == RuleExitAnswer {
  public static func saveChanges(to editor: RuleEditor.State) -> Self {
    let title = shortened(editor.title)
    if let reason = editor.saveBlockedReason {
      return AlertState {
        TextState("Discard changes to “\(title)”?")
      } actions: {
        ButtonState(role: .cancel) {
          TextState("Cancel")
        }
        ButtonState(role: .destructive, action: .discard) {
          TextState("Discard")
        }
      } message: {
        TextState("This rule can't be saved yet. \(sentence(reason))")
      }
    }
    return AlertState {
      TextState("Save changes to “\(title)”?")
    } actions: {
      ButtonState(role: .cancel) {
        TextState("Cancel")
      }
      ButtonState(role: .destructive, action: .discard) {
        TextState("Discard")
      }
      ButtonState(action: .save) {
        TextState("Save")
      }
    } message: {
      TextState("Your edits to this rule haven't been saved.")
    }
  }

  public static func shortened(_ name: String) -> String {
    let limit = 48
    guard name.count > limit else { return name }
    return "\(name.prefix(limit / 2))…\(name.suffix(limit / 2 - 1))"
  }

  static func sentence(_ reason: String) -> String {
    reason.hasSuffix(".") ? reason : reason + "."
  }
}
