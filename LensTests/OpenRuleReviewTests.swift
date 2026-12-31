import AlertUI
import AppKit
import ComposableArchitecture
import LensFoundation
import LensPersistence
import RuleEditorFeature
import RulesFeature
import SpacesFeature
import Testing
@testable import Lens

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct OpenRuleReviewTests {
  @Test
  func `another Space waits for the answer, and Cancel stays`() async throws {
    let fixture = try await OpenRuleFixture()
    fixture.edit(name: "Checkout v2")

    for ask in [fixture.appState.requestSpaceSwitch, fixture.appState.switchSpace] {
      ask(fixture.staging)
      #expect(fixture.appState.activeSpaceId == Space.defaultID)
      #expect(fixture.rules.exitQuestion != nil)

      await fixture.send(.exitQuestion(.dismiss)).finish()
      #expect(fixture.appState.activeSpaceId == Space.defaultID)
      #expect(fixture.rules.exitQuestion == nil)
      #expect(fixture.rules.hasChanges)
    }
    expectNoDifference(fixture.savedNames, ["Checkout"])
  }

  @Test
  func `Save writes the rule into its own Space, then goes on to the other`() async throws {
    let fixture = try await OpenRuleFixture()
    fixture.edit(name: "Checkout v2")

    fixture.appState.requestSpaceSwitch(to: fixture.staging)
    await fixture.send(.exitQuestion(.presented(.save))).finish()

    #expect(fixture.appState.activeSpaceId == fixture.staging)
    #expect(fixture.rules.editor == nil)
    expectNoDifference(fixture.savedNames, ["Checkout v2"])
    expectNoDifference(fixture.persistence.loadBreakpointRules(forSpace: fixture.staging), [])
  }

  @Test
  func `Discard goes on to the other Space without saving`() async throws {
    let fixture = try await OpenRuleFixture()
    fixture.edit(name: "Checkout v2")

    fixture.appState.requestSpaceSwitch(to: fixture.staging)
    await fixture.send(.exitQuestion(.presented(.discard))).finish()

    #expect(fixture.appState.activeSpaceId == fixture.staging)
    expectNoDifference(fixture.savedNames, ["Checkout"])
  }

  @Test
  func `a Space that can't be opened is refused before anything is asked`() async throws {
    let fixture = try await OpenRuleFixture()
    fixture.edit(name: "Checkout v2")
    fixture.unavailable.setValue([fixture.staging])

    fixture.appState.requestSpaceSwitch(to: fixture.staging)

    #expect(fixture.rules.exitQuestion == nil)
    #expect(fixture.rules.hasChanges)
    #expect(fixture.appState.activeSpaceId == Space.defaultID)
    #expect(fixture.appState.workspaceMutationNotice == .spaceUnavailable)
  }

  @Test
  func `an open rule without edits holds up nothing`() async throws {
    let fixture = try await OpenRuleFixture()

    #expect(fixture.quit() == .terminateNow)
    fixture.appState.requestSpaceSwitch(to: fixture.staging)
    #expect(fixture.appState.activeSpaceId == fixture.staging)
    #expect(fixture.rules.exitQuestion == nil)
  }

  @Test
  func `quitting waits for the answer, and Save quits with the rule saved`() async throws {
    let fixture = try await OpenRuleFixture()
    fixture.edit(name: "Checkout v2")

    #expect(fixture.quit() == .terminateCancel)
    await fixture.send(.exitQuestion(.dismiss)).finish()
    expectNoDifference(fixture.replies, [])

    #expect(fixture.quit() == .terminateCancel)
    await fixture.send(.exitQuestion(.presented(.save))).finish()
    expectNoDifference(fixture.replies, [.terminateNow])
    expectNoDifference(fixture.savedNames, ["Checkout v2"])
  }

  @Test
  func `a save that fails before quitting stays in Lens, on the Rules page`() async throws {
    let fixture = try await OpenRuleFixture()
    fixture.edit(name: "Checkout v2")
    fixture.appState.selectedSidebarSection = .allTraffic
    await fixture.appState.replaceBreakpointRules([], forSpace: Space.defaultID)

    #expect(fixture.quit() == .terminateCancel)
    await fixture.send(.exitQuestion(.presented(.save))).finish()

    expectNoDifference(fixture.replies, [])
    #expect(fixture.appState.selectedSidebarSection == .rules)
    #expect(fixture.rules.hasChanges)
  }

  @Test
  func `edited requests ask next, once the rule has its answer`() async throws {
    let fixture = try await OpenRuleFixture()
    fixture.edit(name: "Checkout v2")
    fixture.openRequest()
    try #require(!fixture.appState.editedRequestTitles.isEmpty)

    #expect(fixture.quit() == .terminateCancel)
    #expect(fixture.appState.pendingRequestExit == nil)
    await fixture.send(.exitQuestion(.presented(.discard))).finish()
    expectNoDifference(fixture.replies, [])
    #expect(fixture.appState.pendingRequestExit == .quit)

    fixture.appState.discardAndLeaveRequests()
    expectNoDifference(fixture.replies, [.terminateNow])
  }

  @Test
  func `with no main window, the question is the window's, over the whole screen`() async throws {
    let fixture = try await OpenRuleFixture()
    fixture.edit(name: "Checkout v2")
    fixture.hideMainWindow()

    #expect(fixture.quit() == .terminateCancel)
    let asked = try #require(fixture.askedOverScreen)
    let inWindow = try #require(fixture.rules.exitQuestion)
    expectNoDifference(asked.title, String(state: inWindow.title))
    expectNoDifference(asked.message, String(localized: "Your edits to this rule haven't been saved."))
    let buttons = [String(localized: "Cancel"), String(localized: "Discard"), String(localized: "Save")]
    expectNoDifference(asked.actions.map(\.title), buttons)

    try fixture.pressOverScreen("Cancel")
    await fixture.wait { fixture.appState.ruleQuestionOverScreen == nil }
    expectNoDifference(fixture.replies, [])
    #expect(fixture.rules.hasChanges)
    #expect(fixture.askedOverScreen == nil)
  }

  @Test
  func `with no main window, Save writes the rule and Lens quits`() async throws {
    let fixture = try await OpenRuleFixture()
    fixture.edit(name: "Checkout v2")
    fixture.hideMainWindow()

    #expect(fixture.quit() == .terminateCancel)
    try fixture.pressOverScreen("Save")
    await fixture.wait { !fixture.replies.isEmpty }

    expectNoDifference(fixture.replies, [.terminateNow])
    expectNoDifference(fixture.savedNames, ["Checkout v2"])
    #expect(fixture.askedOverScreen == nil)
  }

  @Test
  func `with no main window, a save that fails brings the question back, and it says so`() async throws {
    let fixture = try await OpenRuleFixture()
    fixture.edit(name: "Checkout v2")
    fixture.appState.selectedSidebarSection = .allTraffic
    fixture.hideMainWindow()
    await fixture.appState.replaceBreakpointRules([], forSpace: Space.defaultID)

    #expect(fixture.quit() == .terminateCancel)
    try fixture.pressOverScreen("Save")
    await fixture.wait { fixture.askedOverScreen != nil }
    let again = try #require(fixture.askedOverScreen)
    expectNoDifference(again.message, fixture.rules.editor?.saveError)
    expectNoDifference(fixture.replies, [])
    #expect(fixture.appState.selectedSidebarSection == .allTraffic)

    try fixture.pressOverScreen("Discard")
    await fixture.wait { !fixture.replies.isEmpty }
    expectNoDifference(fixture.replies, [.terminateNow])
  }

  @Test
  func `with no main window, a rule that takes long to save says so`() async throws {
    let fixture = try await OpenRuleFixture()
    fixture.edit(name: "Checkout v2")
    fixture.startSave()
    fixture.hideMainWindow()

    #expect(fixture.quit() == .terminateCancel)
    #expect(fixture.askedOverScreen == nil)
    await fixture.wait { fixture.askedOverScreen != nil }
    expectNoDifference(fixture.askedOverScreen?.actions.map(\.title), [String(localized: "Cancel")])

    await fixture.finishSave()
    #expect(fixture.askedOverScreen == nil)
    expectNoDifference(fixture.replies, [.terminateNow])
  }

  @Test
  func `with no main window, edited requests ask next, over the whole screen too`() async throws {
    let fixture = try await OpenRuleFixture()
    fixture.edit(name: "Checkout v2")
    fixture.openRequest()
    fixture.hideMainWindow()

    #expect(fixture.quit() == .terminateCancel)
    try fixture.pressOverScreen("Discard")
    await fixture.wait { fixture.askedOverScreen != nil }
    expectNoDifference(fixture.askedOverScreen?.title, String(localized: "Unsaved Requests"))
    #expect(fixture.appState.pendingRequestExit == nil)

    try fixture.pressOverScreen("Discard All")
    expectNoDifference(fixture.replies, [.terminateNow])
  }

  @Test(arguments: [false, true])
  func `with no main window, what is asked after a slow save takes no answer at first`(isLogout: Bool) async throws {
    let fixture = try await OpenRuleFixture()
    fixture.edit(name: "Checkout v2")
    fixture.openRequest()
    fixture.startSave()
    fixture.hideMainWindow()

    #expect(isLogout ? fixture.logOut() == .terminateLater : fixture.quit() == .terminateCancel)
    await fixture.wait { fixture.askedOverScreen != nil }
    await fixture.finishSave()
    let question = try #require(fixture.askedOverScreen)
    expectNoDifference(question.title, String(localized: "Unsaved Requests"))
    #expect(question.opensByItself)
  }
}
