import AlertUI
import AppKit
import ComposableArchitecture
import Foundation
import LensFoundation
import RequestWindowFeature
import RuleEditorFeature
import RulesFeature
import Testing
@testable import Lens

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct LogoutWaitTests {
  @Test(arguments: [kAEReallyLogOut, kAERestart, kAEShutDown])
  func `a logout, a restart and a shutdown wait for the answer`(reason: OSType) async throws {
    let fixture = try await OpenRuleFixture()
    fixture.edit(name: "Checkout v2")

    #expect(fixture.logOut(reason: reason) == .terminateLater)
    expectNoDifference(fixture.logoutAnswers, [])

    await fixture.send(.exitQuestion(.dismiss)).finish()
    expectNoDifference(fixture.logoutAnswers, [false])
    expectNoDifference(fixture.replies, [])
    #expect(fixture.rules.hasChanges)
  }

  @Test(arguments: [nil, kAEQuitAll])
  func `any other quit is told no, and Lens quits by itself`(reason: OSType?) async throws {
    let fixture = try await OpenRuleFixture()
    fixture.edit(name: "Checkout v2")

    #expect(fixture.logOut(reason: reason) == .terminateCancel)
    await fixture.send(.exitQuestion(.presented(.discard))).finish()

    expectNoDifference(fixture.logoutAnswers, [])
    expectNoDifference(fixture.replies, [.terminateNow])
  }

  @Test
  func `the reason is read from the event that asks to quit, and from no other`() {
    #expect(OpenRuleFixture.event(kAEQuitApplication, reason: kAERestart).endsSession)
    #expect(!OpenRuleFixture.event(kAEReopenApplication, reason: kAERestart).endsSession)

    let event = OpenRuleFixture.event(kAEQuitApplication, reason: nil)
    event.setParam(NSAppleEventDescriptor(enumCode: kAEReallyLogOut), forKeyword: kAEQuitReason)
    #expect(event.endsSession)
  }

  @Test
  func `with nothing to lose, the logout goes on at once`() async throws {
    let fixture = try await OpenRuleFixture()

    #expect(fixture.logOut() == .terminateNow)
    expectNoDifference(fixture.logoutAnswers, [])
  }

  @Test(arguments: [(RulesFeature.ExitAnswer.save, "Checkout v2"), (.discard, "Checkout")])
  func `Save and Discard let it go on`(answer: RulesFeature.ExitAnswer, savedName: String) async throws {
    let fixture = try await OpenRuleFixture()
    fixture.edit(name: "Checkout v2")

    #expect(fixture.logOut() == .terminateLater)
    await fixture.send(.exitQuestion(.presented(answer))).finish()

    expectNoDifference(fixture.logoutAnswers, [true])
    expectNoDifference(fixture.savedNames, [savedName])
    expectNoDifference(fixture.replies, [])
  }

  @Test
  func `a save that fails ends it, and the Rules page says why`() async throws {
    let fixture = try await OpenRuleFixture()
    fixture.edit(name: "Checkout v2")
    fixture.appState.selectedSidebarSection = .allTraffic
    await fixture.appState.replaceBreakpointRules([], forSpace: Space.defaultID)

    #expect(fixture.logOut() == .terminateLater)
    await fixture.send(.exitQuestion(.presented(.save))).finish()

    expectNoDifference(fixture.logoutAnswers, [false])
    expectNoDifference(fixture.replies, [])
    #expect(fixture.appState.selectedSidebarSection == .rules)
  }

  @Test
  func `a save under way is waited for, and then it goes on by itself`() async throws {
    let fixture = try await OpenRuleFixture()
    fixture.edit(name: "Checkout v2")
    fixture.startSave()

    #expect(fixture.logOut() == .terminateLater)
    #expect(fixture.rules.exitQuestion == nil)
    await fixture.finishSave()

    expectNoDifference(fixture.logoutAnswers, [true])
    expectNoDifference(fixture.replies, [])
  }

  @Test
  func `a save that hangs says so, and Cancel ends the wait`() async throws {
    let fixture = try await OpenRuleFixture()
    fixture.edit(name: "Checkout v2")
    fixture.startSave()

    #expect(fixture.logOut() == .terminateLater)
    await fixture.wait { fixture.rules.exitQuestion != nil }
    expectNoDifference(fixture.logoutAnswers, [])
    await fixture.send(.exitQuestion(.dismiss)).finish()
    expectNoDifference(fixture.logoutAnswers, [false])

    await fixture.finishSave()
    expectNoDifference(fixture.logoutAnswers, [false])
    expectNoDifference(fixture.replies, [])
  }

  @Test
  func `another Space asked for in its place ends it`() async throws {
    let fixture = try await OpenRuleFixture()
    fixture.edit(name: "Checkout v2")

    #expect(fixture.logOut() == .terminateLater)
    fixture.appState.requestSpaceSwitch(to: fixture.staging)
    await fixture.wait { !fixture.logoutAnswers.isEmpty }
    expectNoDifference(fixture.logoutAnswers, [false])

    await fixture.send(.exitQuestion(.presented(.discard))).finish()
    expectNoDifference(fixture.logoutAnswers, [false])
    expectNoDifference(fixture.replies, [])
    #expect(fixture.appState.activeSpaceId == fixture.staging)
  }

  @Test
  func `a Space that goes by itself takes the question along, and ends it`() async throws {
    let fixture = try await OpenRuleFixture()
    fixture.edit(name: "Checkout v2")

    #expect(fixture.logOut() == .terminateLater)
    await fixture.send(.activeSpaceChanged(fixture.staging)).finish()

    #expect(fixture.rules.exitQuestion == nil)
    expectNoDifference(fixture.logoutAnswers, [false])
  }

  @Test
  func `edited requests are asked about after the rule, and only then it goes on`() async throws {
    let fixture = try await OpenRuleFixture()
    fixture.edit(name: "Checkout v2")
    fixture.openRequest()

    #expect(fixture.logOut() == .terminateLater)
    #expect(fixture.appState.requestExitQuestion == nil)
    await fixture.send(.exitQuestion(.presented(.save))).finish()
    #expect(fixture.appState.requestExitQuestion != nil)
    expectNoDifference(fixture.logoutAnswers, [])

    try fixture.press("Discard All")
    expectNoDifference(fixture.logoutAnswers, [true])
    expectNoDifference(fixture.replies, [])
  }

  @Test(arguments: ["Cancel", "Review Requests"] as [String.LocalizationValue])
  func `Cancel and Review Requests end it`(button: String.LocalizationValue) async throws {
    let fixture = try await OpenRuleFixture()
    fixture.openRequest()

    #expect(fixture.logOut() == .terminateLater)
    try fixture.press(button)

    expectNoDifference(fixture.logoutAnswers, [false])
    expectNoDifference(fixture.replies, [])
    #expect(fixture.appState.requestExitQuestion == nil)
    #expect(!fixture.appState.editedRequestTitles.isEmpty)
  }

  @Test
  func `requests on their way are asked about too, and it goes on once they are cancelled`() async throws {
    let fixture = try await OpenRuleFixture()
    fixture.openRequest(url: "https://")
    fixture.act(onRequest: .binding(.set(\.isStartingProxy, true)))

    #expect(fixture.logOut() == .terminateLater)
    #expect(fixture.appState.requestExitQuestion == .sending)
    try fixture.press("Cancel Requests and Continue")

    expectNoDifference(fixture.logoutAnswers, [true])
    expectNoDifference(fixture.replies, [])
  }

  @Test
  func `another Space asked for while requests are asked about ends it`() async throws {
    let fixture = try await OpenRuleFixture()
    fixture.openRequest()

    #expect(fixture.logOut() == .terminateLater)
    fixture.appState.requestSpaceSwitch(to: fixture.staging)
    expectNoDifference(fixture.logoutAnswers, [false])

    try fixture.press("Discard All")
    expectNoDifference(fixture.logoutAnswers, [false])
    expectNoDifference(fixture.replies, [])
    #expect(fixture.appState.activeSpaceId == fixture.staging)
  }

  @Test
  func `a request being saved is waited for, and then it goes on by itself`() async throws {
    let fixture = try await OpenRuleFixture()
    fixture.openRequest(url: "https://")
    fixture.act(onRequest: .binding(.set(\.isSaving, true)))

    #expect(fixture.logOut() == .terminateLater)
    #expect(fixture.appState.requestExitQuestion == nil)
    fixture.act(onRequest: .binding(.set(\.isSaving, false)))
    await fixture.wait { !fixture.logoutAnswers.isEmpty }

    expectNoDifference(fixture.logoutAnswers, [true])
    expectNoDifference(fixture.replies, [])
  }

  @Test
  func `a request whose save hangs says so, and Cancel ends the wait`() async throws {
    let fixture = try await OpenRuleFixture()
    fixture.openRequest()
    fixture.act(onRequest: .binding(.set(\.isSaving, true)))

    #expect(fixture.logOut() == .terminateLater)
    await fixture.wait { fixture.appState.requestExitQuestion != nil }
    try fixture.press("Cancel")
    expectNoDifference(fixture.logoutAnswers, [false])

    fixture.act(onRequest: .binding(.set(\.isSaving, false)))
    await fixture.appState.requestExitWait?.value
    expectNoDifference(fixture.logoutAnswers, [false])
    expectNoDifference(fixture.replies, [])
  }

  @Test
  func `a request whose save fails is asked about, and the logout waits for that`() async throws {
    let fixture = try await OpenRuleFixture()
    fixture.openRequest()
    fixture.act(onRequest: .binding(.set(\.isSaving, true)))

    #expect(fixture.logOut() == .terminateLater)
    fixture.act(onRequest: .changesFailed("No connection"))
    await fixture.wait { fixture.appState.requestExitQuestion != nil }
    #expect(fixture.appState.requestExitQuestion == .edited(fixture.appState.editedRequestTitles))
    expectNoDifference(fixture.logoutAnswers, [])

    try fixture.press("Cancel")
    expectNoDifference(fixture.logoutAnswers, [false])
  }

  @Test(arguments: [false, true])
  func `what is asked after a save brings Lens forward`(isLogout: Bool) async throws {
    let fixture = try await OpenRuleFixture()
    fixture.edit(name: "Checkout v2")
    fixture.openRequest()
    fixture.startSave()

    #expect(isLogout ? fixture.logOut() == .terminateLater : fixture.quit() == .terminateCancel)
    #expect(fixture.activations == 1)
    await fixture.finishSave()
    #expect(fixture.appState.requestExitQuestion == .edited(fixture.appState.editedRequestTitles))
    #expect(fixture.activations == 2)
  }

  @Test
  func `closing the main window with the rule's question in it ends it`() async throws {
    let fixture = try await OpenRuleFixture()
    fixture.edit(name: "Checkout v2")

    #expect(fixture.logOut() == .terminateLater)
    fixture.window.close()
    expectNoDifference(fixture.logoutAnswers, [false])
    #expect(fixture.rules.exitQuestion == nil)
    #expect(fixture.rules.hasChanges)
  }

  @Test
  func `closing the main window with the requests' question in it ends it, and no other window does`() async throws {
    let fixture = try await OpenRuleFixture()
    fixture.openRequest()

    #expect(fixture.logOut() == .terminateLater)
    MainWindowDouble().close()
    expectNoDifference(fixture.logoutAnswers, [])

    fixture.window.close()
    expectNoDifference(fixture.logoutAnswers, [false])
    #expect(fixture.appState.pendingRequestExit == nil)
  }

  @Test
  func `closing the main window while a rule is being saved ends it`() async throws {
    let fixture = try await OpenRuleFixture()
    fixture.edit(name: "Checkout v2")
    fixture.startSave()

    #expect(fixture.logOut() == .terminateLater)
    fixture.window.close()
    expectNoDifference(fixture.logoutAnswers, [false])
  }

  @Test
  func `hiding the main window with a question in it ends it`() async throws {
    let fixture = try await OpenRuleFixture()
    fixture.edit(name: "Checkout v2")

    #expect(fixture.logOut() == .terminateLater)
    fixture.appState.mainWindowGone()
    expectNoDifference(fixture.logoutAnswers, [false])
    #expect(fixture.rules.exitQuestion == nil)
  }

  @Test(arguments: [("Save", true), ("Discard", true), ("Cancel", false)] as [(String.LocalizationValue, Bool)])
  func `with no main window, the rule's question answers it from over the whole screen`(
    button: String.LocalizationValue,
    quits: Bool,
  ) async throws {
    let fixture = try await OpenRuleFixture()
    fixture.edit(name: "Checkout v2")
    fixture.hideMainWindow()

    #expect(fixture.logOut() == .terminateLater)
    try fixture.pressOverScreen(button)
    await fixture.wait { !fixture.logoutAnswers.isEmpty }

    expectNoDifference(fixture.logoutAnswers, [quits])
    expectNoDifference(fixture.replies, [])
  }

  @Test
  func `with no main window, a save that fails ends it, and the question stays`() async throws {
    let fixture = try await OpenRuleFixture()
    fixture.edit(name: "Checkout v2")
    fixture.hideMainWindow()
    await fixture.appState.replaceBreakpointRules([], forSpace: Space.defaultID)

    #expect(fixture.logOut() == .terminateLater)
    try fixture.pressOverScreen("Save")
    await fixture.wait { fixture.askedOverScreen != nil }
    expectNoDifference(fixture.logoutAnswers, [false])

    try fixture.pressOverScreen("Discard")
    await fixture.wait { !fixture.replies.isEmpty }
    expectNoDifference(fixture.logoutAnswers, [false])
    expectNoDifference(fixture.replies, [.terminateNow])
  }

  @Test(arguments: [("Discard All", true), ("Cancel", false)] as [(String.LocalizationValue, Bool)])
  func `with no main window, so does the requests' question`(button: String.LocalizationValue, quits: Bool) async throws {
    let fixture = try await OpenRuleFixture()
    fixture.openRequest()
    fixture.hideMainWindow()

    #expect(fixture.logOut() == .terminateLater)
    #expect(fixture.askedOverScreen?.opensByItself == false)
    try fixture.pressOverScreen(button)

    expectNoDifference(fixture.logoutAnswers, [quits])
    expectNoDifference(fixture.replies, [])
  }

  @Test
  func `another quit while a logout waits is told no, and the logout still waits`() async throws {
    let fixture = try await OpenRuleFixture()
    fixture.edit(name: "Checkout v2")

    #expect(fixture.logOut(reason: kAEReallyLogOut) == .terminateLater)
    #expect(fixture.logOut(reason: kAEShutDown) == .terminateCancel)
    #expect(fixture.quit() == .terminateCancel)
    expectNoDifference(fixture.logoutAnswers, [])

    await fixture.send(.exitQuestion(.presented(.save))).finish()
    expectNoDifference(fixture.logoutAnswers, [true])
    expectNoDifference(fixture.replies, [])
  }

  @Test
  func `the question that ⌘Q brought up answers a logout that comes meanwhile`() async throws {
    let fixture = try await OpenRuleFixture()
    fixture.edit(name: "Checkout v2")

    #expect(fixture.quit() == .terminateCancel)
    #expect(fixture.logOut() == .terminateLater)
    await fixture.send(.exitQuestion(.presented(.discard))).finish()

    expectNoDifference(fixture.logoutAnswers, [true])
    expectNoDifference(fixture.replies, [])
  }

  @Test
  func `after a no, ⌘Q is as before, and the next logout waits anew`() async throws {
    let fixture = try await OpenRuleFixture()
    fixture.openRequest()

    #expect(fixture.logOut() == .terminateLater)
    try fixture.press("Cancel")
    #expect(fixture.quit() == .terminateCancel)
    try fixture.press("Cancel")
    expectNoDifference(fixture.logoutAnswers, [false])

    #expect(fixture.logOut() == .terminateLater)
    try fixture.press("Discard All")
    expectNoDifference(fixture.logoutAnswers, [false, true])
    expectNoDifference(fixture.replies, [])
  }
}
