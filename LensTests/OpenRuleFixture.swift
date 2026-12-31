import AlertUI
import AppFeature
import AppKit
import BreakpointEditorFeature
import ComposableArchitecture
import Foundation
import LensDatabase
import LensFoundation
import LensPersistence
import ProxyEngine
import RequestWindowFeature
import RuleEditorFeature
import RulesClient
import RulesFeature
import SpaceAccessClient
import SpacesFeature
import Testing
@testable import Lens

@MainActor
final class OpenRuleFixture {
  let persistence: PersistenceManager
  let appState: AppState
  let staging: UUID
  let window: NSWindow = MainWindowDouble()
  let unavailable: LockIsolated<Set<UUID>> = .init([])
  private(set) var replies: [NSApplication.TerminateReply] = []
  private(set) var logoutAnswers: [Bool] = []
  private(set) var askedOverScreen: AlertContent?
  private(set) var activations = 0
  private let delegate: AppDelegate = .init()
  private let rule: BreakpointRule = .init(name: "Checkout", matchPattern: "*/checkout")

  init() async throws {
    persistence = try PersistenceManager(database: LensDatabase.makeTemporary())
    persistence.ensureDefaultSpace()
    appState = withDependencies {
      $0.continuousClock = ContinuousClock()
      $0.uuid = .init { UUID() }
    } operation: { [persistence, unavailable] in
      AppState(persistence: persistence, spaceAccess: SpaceAccessClient(
        access: { unavailable.value.contains($0) ? .unavailable : .personal },
        requestRefresh: { _ in },
      ))
    }
    staging = appState.createSpace(name: "Staging").id
    appState.mainWindow = window
    appState.terminate = { [weak self] in self?.terminate() }
    appState.askOverScreen = { [weak self] in self?.askedOverScreen = $0 }
    appState.activate = { [weak self] in self?.activations += 1 }
    delegate.appState = appState
    delegate.replyToLogout = { [weak self] in self?.logoutAnswers.append($0) }
    await appState.replaceBreakpointRules([rule], forSpace: Space.defaultID)
    send(.snapshotLoaded(appState.rulesSnapshot))
    send(.ruleTapped(rule.id))
    try #require(rules.isOpen(rule.id))
  }

  var rules: RulesFeature.State {
    appState.appStore.rules
  }

  var savedNames: [String] {
    persistence.loadBreakpointRules(forSpace: Space.defaultID).map(\.name)
  }

  @discardableResult
  func send(_ action: RulesFeature.Action) -> StoreTask {
    appState.appStore.send(.rules(action))
  }

  func edit(name: String) {
    send(.editor(.breakpoint(.binding(.set(\.name, name)))))
  }

  func startSave() {
    send(.editor(.breakpoint(.binding(.set(\.isSaving, true)))))
  }

  func finishSave() async {
    await send(.editor(.breakpoint(.saveFinished(succeeded: true)))).finish()
  }

  func openRequest(url: String = "https://example.com/draft") {
    appState.appStore.send(.collectionsRequest(.open(RepeatableRequest(
      id: UUID(),
      source: .new,
      name: "",
      method: "GET",
      urlString: url,
    ))))
  }

  func act(onRequest action: RequestEditor.Action) {
    guard let id = appState.appStore.collectionsRequest.activeTabID else { return }
    appState.appStore.send(.collectionsRequest(.tabs(.element(id: id, action: .editor(action)))))
  }

  func press(_ title: String.LocalizationValue) throws {
    try press(title, of: appState.requestExitAlert)
  }

  func pressOverScreen(_ title: String.LocalizationValue) throws {
    let asked = try #require(askedOverScreen)
    askedOverScreen = nil
    try press(title, of: asked)
  }

  func hideMainWindow() {
    window.alphaValue = 0
  }

  func quit() -> NSApplication.TerminateReply {
    delegate.currentAppleEvent = { nil }
    return delegate.applicationShouldTerminate(NSApplication.shared)
  }

  func logOut(reason: OSType? = kAERestart) -> NSApplication.TerminateReply {
    let event = Self.event(kAEQuitApplication, reason: reason)
    delegate.currentAppleEvent = { event }
    return delegate.applicationShouldTerminate(NSApplication.shared)
  }

  func wait(until condition: () -> Bool) async {
    while !condition(), !Task.isCancelled {
      try? await Task.sleep(for: .milliseconds(5))
    }
  }

  static func event(_ id: AEEventID, reason: OSType?) -> NSAppleEventDescriptor {
    let event = NSAppleEventDescriptor(
      eventClass: kCoreEventClass,
      eventID: id,
      targetDescriptor: nil,
      returnID: AEReturnID(kAutoGenerateReturnID),
      transactionID: AETransactionID(kAnyTransactionID),
    )
    if let reason {
      event.setAttribute(NSAppleEventDescriptor(enumCode: reason), forKeyword: kAEQuitReason)
    }
    return event
  }

  private func press(_ title: String.LocalizationValue, of question: AlertContent) throws {
    let title = String(localized: title)
    try #require(question.actions.first { $0.title == title }).action()
  }

  private func terminate() {
    replies.append(quit())
  }
}
