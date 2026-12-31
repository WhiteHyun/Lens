import ComposableArchitecture
import Testing
@testable import AlertUI

@MainActor
struct AlertContentTests {
  enum Answer: Equatable {
    case discard
    case save
  }

  private let question: AlertState<Answer> = .init {
    TextState(verbatim: "Save changes?")
  } actions: {
    ButtonState(role: .cancel) {
      TextState(verbatim: "Cancel")
    }
    ButtonState(role: .destructive, action: .discard) {
      TextState(verbatim: "Discard")
    }
    ButtonState(action: .save) {
      TextState(verbatim: "Save")
    }
  } message: {
    TextState(verbatim: "Your edits haven't been saved.")
  }

  @Test
  func `it has the words, the buttons and the keys of the alert in a window`() {
    let content = AlertContent(question) { _ in
    }
    #expect(content.title == "Save changes?")
    #expect(content.message == "Your edits haven't been saved.")
    expectNoDifference(content.actions.map(\.title), ["Cancel", "Discard", "Save"])
    expectNoDifference(content.actions.map(\.role), [.secondary, .destructive, .primary])
    expectNoDifference(content.actions.map(\.shortcut), [.cancel, .none, .return])
  }

  @Test
  func `each button answers with its action, and Cancel says that there is none`() {
    var answers = [Answer?]()
    let content = AlertContent(question) { answers.append($0) }
    for button in content.actions {
      button.action()
    }
    expectNoDifference(answers, [nil, .discard, .save])
  }

  @Test
  func `an alert without buttons of its own answers from OK`() {
    var answers = [Answer?]()
    let alert = AlertState<Answer> { TextState(verbatim: "Saved") }
    let content = AlertContent(alert) { answers.append($0) }
    expectNoDifference(content.actions.map(\.title), ["OK"])

    content.actions.first?.action()
    expectNoDifference(answers, [nil])
  }
}
