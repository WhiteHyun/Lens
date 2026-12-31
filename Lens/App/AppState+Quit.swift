import AppFeature
import AppKit
import ComposableArchitecture
import Foundation
import RulesClient
import RulesFeature

extension NSAppleEventDescriptor {
  var endsSession: Bool {
    guard eventClass == kCoreEventClass, eventID == kAEQuitApplication else { return false }
    let reason = attributeDescriptor(forKeyword: kAEQuitReason) ?? paramDescriptor(forKeyword: kAEQuitReason)
    return [kAEReallyLogOut, kAERestart, kAEShutDown].contains(reason?.enumCodeValue)
  }
}

// macOS: a logout answered "no" is reported as interrupted by Lens, so it waits for the answer instead.
extension AppState {
  func quitRequested(answerLogout: ((_ quits: Bool) -> Void)?) -> NSApplication.TerminateReply {
    // AppKit: while one termination waits, another is refused without asking (macOS 27).
    guard logoutAnswer == nil else { return .terminateCancel }
    guard asksBeforeQuitting() else { return .terminateNow }
    guard let answerLogout else { return .terminateCancel }
    let closing = watchMainWindowClosing()
    logoutAnswer = { quits in
      NotificationCenter.default.removeObserver(closing)
      answerLogout(quits)
    }
    return .terminateLater
  }

  func quitAfterOpenRule() {
    guard !asksBeforeQuitting(byItself: true), !answerLogout(quits: true) else { return }
    terminate()
  }

  @discardableResult
  func answerLogout(quits: Bool) -> Bool {
    guard let logoutAnswer else { return false }
    self.logoutAnswer = nil
    logoutAnswer(quits)
    return true
  }

  func mainWindowGone() {
    guard logoutAnswer != nil else { return }
    if appStore.rules.heldExit == .quit, appStore.rules.exitQuestion != nil {
      appStore.send(.rules(.exitQuestion(.dismiss)))
    }
    if pendingRequestExit == .quit {
      pendingRequestExit = nil
    }
    answerLogout(quits: false)
  }

  private func asksBeforeQuitting(byItself: Bool = false) -> Bool {
    reviewOpenRule(before: .quit) || reviewRequestTabs(before: .quit, byItself: byItself)
  }

  private func watchMainWindowClosing() -> any NSObjectProtocol {
    NotificationCenter.default.addObserver(
      forName: NSWindow.willCloseNotification,
      object: nil,
      queue: nil,
    ) { [weak self] notification in
      let window = notification.object as? NSWindow
      MainActor.assumeIsolated { self?.windowCloses(window) }
    }
  }

  private func windowCloses(_ window: NSWindow?) {
    guard let window, window === mainWindow else { return }
    mainWindowGone()
  }
}
