import AlertUI
import AppFeature
import ButtonsUI
import ComposableArchitecture
import Foundation
import LensFoundation
import Observation
import RequestWindowFeature
import SaveRequestFeature

enum RequestExitQuestion: Equatable {
  case sending
  case sendingInWindow
  case saving(String)
  case edited([String])
  case editedInWindow(String)

  func isSettled(byDiscarding asked: Self?) -> Bool {
    let titles = editedTitles
    return !titles.isEmpty && titles.difference(from: asked?.editedTitles ?? []).insertions.isEmpty
  }

  private var editedTitles: [String] {
    switch self {
    case .sending, .sendingInWindow, .saving: []
    case let .edited(titles): titles
    case let .editedInWindow(title): [title]
    }
  }
}

extension AppState {
  func nextRequestExitQuestion(before exit: PendingRequestExit) -> RequestExitQuestion? {
    let requests = appStore.collectionsRequest
    if requests.tabs.contains(where: \.editor.canCancelSend) {
      return .sending
    }
    if endsSendInWindow(exit) {
      return .sendingInWindow
    }
    if isSavingRequest(before: exit) {
      let tab = requests.tabs.first { requests.isTabSaving($0.id) }
      return .saving(tab?.title ?? appStore.requestWindow.editor?.title ?? "")
    }
    let inWindow = exit == .quit ? editedTitleInWindow : nil
    guard !editedRequestTitles.isEmpty else { return inWindow.map(RequestExitQuestion.editedInWindow) }
    return .edited(editedRequestTitles + [inWindow].compactMap(\.self))
  }

  private var editedTitleInWindow: String? {
    let window = appStore.requestWindow
    guard let editor = window.editor, editor.hasUnsavedChanges || window.isAwaitingSaveRequest else { return nil }
    return editor.title
  }

  private func endsSendInWindow(_ exit: PendingRequestExit) -> Bool {
    guard let editor = appStore.requestWindow.editor, editor.canCancelSend else { return false }
    switch exit {
    case .quit:
      return true

    case let .switchSpace(spaceID):
      guard let savedIn = editor.savedRequestSpaceId else { return false }
      return savedIn != spaceID && !editor.hasUnsavedChanges
    }
  }

  private func isSavingRequest(before exit: PendingRequestExit) -> Bool {
    let requests = appStore.collectionsRequest
    if isSavingNewRequest(of: requests, as: .collections) || requests.tabs.contains(where: \.editor.isSaving) {
      return true
    }
    let window = appStore.requestWindow
    return exit == .quit && (isSavingNewRequest(of: window, as: .requestWindow) || window.editor?.isSaving == true)
  }

  private func isSavingNewRequest(of place: RequestWindowFeature.State, as origin: SaveRequestFeature.Origin) -> Bool {
    place.isAwaitingSaveRequest && appStore.saveRequest.awaitingDisclosure?.origin != origin
  }

  var requestExitAlert: AlertContent {
    let stay = AlertAction(title: "Cancel", role: .secondary, shortcut: .cancel) { [self] in
      pendingRequestExit = nil
    }
    let review = AlertAction(title: "Review Requests", role: .primary, shortcut: .return) { [self] in
      reviewEditedRequest()
    }
    let discard = AlertAction(title: "Discard All", role: .destructive) { [self] in
      SecondClickGuard.shared.start()
      goOnWithRequestExit(discarding: requestExitQuestion)
    }
    switch requestExitQuestion {
    case .sending, .sendingInWindow:
      let goOn = AlertAction(title: "Cancel Requests and Continue", role: .destructive) { [self] in
        cancelRequestsAndLeave()
      }
      return AlertContent(
        title: String(localized: "Requests in Progress"),
        message: String(localized: "You can cancel them and continue, or stay and wait for the responses."),
        actions: [stay, goOn, review],
      )

    case let .saving(title):
      return AlertContent(
        title: String(localized: "Saving changes to “\(title)”…"),
        message: pendingRequestExit == .quit
          ? String(localized: "Lens quits as soon as they're saved.")
          : String(localized: "Lens switches Spaces as soon as they're saved."),
        actions: [stay],
      )

    case let .edited(titles):
      return .unsavedRequests(titles, actions: [stay, discard, review])

    case let .editedInWindow(title):
      return .unsavedRequests([title], actions: [stay, discard, review])

    case nil:
      return AlertContent(title: "", message: "", actions: [])
    }
  }

  func askAboutEditsOverScreen(byItself: Bool) -> Bool {
    let titles = editedRequestTitles + [editedTitleInWindow].compactMap(\.self)
    guard !titles.isEmpty else { return false }
    askOverScreen(.unsavedRequests(titles, opensByItself: byItself, actions: [
      AlertAction(title: "Cancel", role: .secondary, shortcut: .cancel) { [self] in answerLogout(quits: false) },
      AlertAction(title: "Discard All", role: .destructive) { [self] in quitDiscardingRequests() },
    ]))
    return true
  }

  func askBeforeRequestExit(_ question: RequestExitQuestion) {
    requestExitWait?.cancel()
    guard case .saving = question, let exit = pendingRequestExit else {
      requestExitQuestion = question
      if pendingRequestExit == .quit {
        activate()
      }
      return
    }
    requestExitQuestion = nil
    requestExitWait = Task { [weak self] in
      async let _ = self?.askOnceSaveTookLong(question)
      for await isSaving in Observations({ [weak self] in self?.isSavingRequest(before: exit) == true }) where !isSaving {
        break
      }
      guard !Task.isCancelled else { return }
      self?.goOnWithRequestExit()
    }
  }

  private func askOnceSaveTookLong(_ question: RequestExitQuestion) async throws {
    try await Task.sleep(for: .seconds(1))
    try Task.checkCancellation()
    requestExitQuestion = question
  }

  func cancelRequestsAndLeave() {
    SecondClickGuard.shared.start()
    cancelSendsInTabs()
    if let exit = pendingRequestExit, endsSendInWindow(exit) {
      cancelSendInWindow()
    }
    goOnWithRequestExit()
  }

  func cancelRequestsBeforeQuitting() {
    cancelSendsInTabs()
    cancelSendInWindow()
    core.flush()
  }

  private func goOnWithRequestExit(discarding asked: RequestExitQuestion? = nil) {
    guard let exit = pendingRequestExit else { return }
    if let question = nextRequestExitQuestion(before: exit), !question.isSettled(byDiscarding: asked) {
      askBeforeRequestExit(question)
    } else {
      discardAndLeaveRequests()
    }
  }

  private func cancelSendsInTabs() {
    for tab in appStore.collectionsRequest.tabs where tab.editor.canCancelSend {
      appStore.send(.collectionsRequest(.tabs(.element(id: tab.id, action: .editor(cancelSend(of: tab.editor))))))
    }
  }

  private func cancelSendInWindow() {
    guard let editor = appStore.requestWindow.editor, editor.canCancelSend else { return }
    appStore.send(.requestWindow(.editor(cancelSend(of: editor))))
  }

  private func cancelSend(of editor: RequestEditor.State) -> RequestEditor.Action {
    .cancelSendButtonTapped(hasResponse: editor.lastSend.map { showsResponse(to: $0.transactionID) } ?? false)
  }
}

extension AlertContent {
  fileprivate static func unsavedRequests(
    _ titles: [String],
    opensByItself: Bool = false,
    actions: [AlertAction],
  ) -> Self {
    Self(
      title: String(localized: "Unsaved Requests"),
      message: titles.joined(separator: ", "),
      actions: actions,
      opensByItself: opensByItself,
    )
  }
}
