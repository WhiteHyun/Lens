import ComposableArchitecture
import LensFoundation
import SwiftUI

extension View {
  public func lensAlert<Action>(
    _ item: Binding<Store<AlertState<Action>, Action>?>
  ) -> some View {
    lensAlert(
      isPresented: item.isPresented,
      content: {
        guard let store = item.wrappedValue else { return AlertContent(title: "", message: "", actions: []) }
        return AlertContent(alertStoreReader.alert(in: store)) { action in
          if let action {
            store.send(action)
          }
        }
      },
    )
  }
}

extension AlertContent {
  @MainActor
  public init<Action>(_ alert: AlertState<Action>, answer: @escaping (Action?) -> Void) {
    self.init(
      title: String(state: alert.title),
      message: alert.message.map { String(state: $0) } ?? "",
      actions: alertActions(alert.buttons, answer: answer),
    )
  }
}

@MainActor
private func alertActions<Action>(
  _ buttons: [ButtonState<Action>],
  answer: @escaping (Action?) -> Void,
) -> [AlertAction] {
  guard !buttons.isEmpty else {
    return [AlertAction(title: "OK", role: .primary, shortcut: .return) { answer(nil) }]
  }
  var returnTaken = false
  return buttons.map { button in
    let role: AlertAction.Role
    let shortcut: AlertAction.Shortcut
    switch button.role {
    case .cancel:
      role = .secondary
      shortcut = .cancel

    case .destructive:
      role = .destructive
      shortcut = .none

    default:
      role = .primary
      shortcut = returnTaken ? .none : .return
      returnTaken = true
    }
    return AlertAction(verbatimTitle: String(state: button.label), role: role, shortcut: shortcut) {
      button.withAction(answer)
    }
  }
}

// TCA: `AlertState` isn't `@ObservableState`, and 1.25 deprecated `withState` without another way to read it.
@MainActor
private protocol AlertStoreReader {
  func alert<Action>(in store: Store<AlertState<Action>, Action>) -> AlertState<Action>
}

@MainActor private let alertStoreReader: any AlertStoreReader = DeprecatedAlertStoreReader()

private struct DeprecatedAlertStoreReader: AlertStoreReader {
  @available(*, deprecated, message: "Reads through Store.withState, which TCA 1.25 deprecated.")
  func alert<Action>(in store: Store<AlertState<Action>, Action>) -> AlertState<Action> {
    store.withState { $0 }
  }
}
