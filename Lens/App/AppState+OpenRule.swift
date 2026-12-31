import AlertUI
import AppFeature
import AppKit
import ButtonsUI
import ComposableArchitecture
import LensFoundation
import Observation
import RuleEditorFeature
import RulesClient
import RulesFeature

extension AppState {
  func reviewOpenRule(before exit: SpaceExit) -> Bool {
    guard appStore.rules.holdsExit, spaceAccess(for: activeSpaceId) != .unavailable else { return false }
    appStore.send(.rules(.leaveRequested(exit)))
    if exit == .quit, isMainWindowHidden {
      askAboutRuleOverScreen()
    } else {
      bringMainWindowForward()
    }
    return true
  }

  func openRuleAnswered(before exit: SpaceExit) {
    switch exit {
    case let .switchSpace(spaceID): requestSpaceSwitch(to: spaceID)
    case .quit:
      ruleQuestionOverScreenEnded()
      quitAfterOpenRule()
    }
  }

  func openRuleStays(before exit: SpaceExit) {
    guard exit == .quit, appStore.rules.heldExit != .quit else { return }
    ruleQuestionOverScreenEnded()
    answerLogout(quits: false)
  }

  func showRulesPage(before exit: SpaceExit) {
    if exit == .quit, isMainWindowHidden {
      answerLogout(quits: false)
      appStore.send(.rules(.leaveRequested(exit)))
      askAboutRuleOverScreen(saying: appStore.rules.editor?.saveError)
      return
    }
    selectedSidebarSection = .rules
    bringMainWindowForward()
  }

  private var isMainWindowHidden: Bool {
    mainWindow?.alphaValue == 0
  }

  private func askAboutRuleOverScreen(saying message: String? = nil) {
    let question = appStore.rules.exitQuestion
    askOverScreen(question.map { overScreen($0, saying: message) })
    ruleQuestionOverScreen?.cancel()
    ruleQuestionOverScreen = Task { [weak self] in
      var asked = question?.id
      for await _ in Observations({ [weak self] in self?.appStore.rules.exitQuestion?.id }) {
        guard let self, !Task.isCancelled else { return }
        let question = appStore.rules.exitQuestion
        guard question?.id != asked else { continue }
        asked = question?.id
        askOverScreen(question.map { overScreen($0) })
      }
    }
  }

  private func overScreen(
    _ question: AlertState<RulesFeature.ExitAnswer>,
    saying message: String? = nil,
  ) -> AlertContent {
    var content = AlertContent(question) { [weak self] answer in
      SecondClickGuard.shared.start()
      self?.appStore.send(.rules(.exitQuestion(answer.map { .presented($0) } ?? .dismiss)))
    }
    if let message {
      content.message = message
    }
    return content
  }

  private func ruleQuestionOverScreenEnded() {
    guard let question = ruleQuestionOverScreen else { return }
    ruleQuestionOverScreen = nil
    question.cancel()
    askOverScreen(nil)
  }
}
