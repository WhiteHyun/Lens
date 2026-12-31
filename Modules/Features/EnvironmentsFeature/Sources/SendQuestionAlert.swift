import ComposableArchitecture
import SwiftUI
import WorkspaceStoreClient

extension AlertState {
  public static func sendQuestion(_ question: SendEnvironment.Question, action: Action) -> Self {
    AlertState {
      TextState("Send to \(question.environmentName)?")
    } actions: {
      ButtonState(role: .cancel) {
        TextState("Cancel")
      }
      ButtonState(action: action) {
        TextState("Send")
      }
    } message: {
      TextState(
        """
        \(question.request)

        \(question.environmentName) asks before a request that can change data. You can turn this off in the environment menu.
        """
      )
    }
  }
}
