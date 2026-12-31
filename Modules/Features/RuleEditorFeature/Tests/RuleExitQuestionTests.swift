import BreakpointEditorFeature
import ComposableArchitecture
import Foundation
import LensFoundation
import ProxyEngine
import Testing
@testable import RuleEditorFeature

@MainActor
struct RuleExitQuestionTests {
  private let edited: BreakpointEditorFeature.State = {
    var state = BreakpointEditorFeature.State(
      rule: BreakpointRule(id: UUID(1), name: "Checkout", matchPattern: "*/checkout"),
      spaceId: UUID(9),
      id: UUID(0),
    )
    state.name = "Checkout v2"
    return state
  }()

  @Test
  func `the question names the rule as the list does, and offers Save only when it can be saved`() throws {
    let saving = AlertState<RuleExitAnswer>.saveChanges(to: .breakpoint(edited))
    expectNoDifference(String(state: saving.title), "Save changes to “Checkout v2”?")
    expectNoDifference(saving.buttons.map { String(state: $0.label) }, ["Cancel", "Discard", "Save"])
    expectNoDifference(saving.buttons.map(\.role), [.cancel, .destructive, nil])

    var unnamed = edited
    unnamed.name = ""
    let title = BreakpointRuleSummary.displayName(for: unnamed.draftRule)
    #expect(!title.isEmpty)
    let naming = AlertState<RuleExitAnswer>.saveChanges(to: .breakpoint(unnamed))
    expectNoDifference(String(state: naming.title), "Save changes to “\(title)”?")

    var blocked = edited
    blocked.matchMode = .regex
    blocked.matchPattern = "("
    let reason = try #require(blocked.saveBlockedReason)
    let discarding = AlertState<RuleExitAnswer>.saveChanges(to: .breakpoint(blocked))
    expectNoDifference(String(state: discarding.title), "Discard changes to “Checkout v2”?")
    expectNoDifference(discarding.buttons.map { String(state: $0.label) }, ["Cancel", "Discard"])
    expectNoDifference(discarding.buttons.map(\.role), [.cancel, .destructive])
    expectNoDifference(discarding.message.map { String(state: $0) }, "This rule can't be saved yet. \(reason)")

    #expect(AlertState<RuleExitAnswer>.sentence("Enter a URL pattern to match.") == "Enter a URL pattern to match.")
    #expect(AlertState<RuleExitAnswer>.sentence("Choose a local file") == "Choose a local file.")
  }

  @Test
  func `a long name gives up its middle, so the question keeps its end`() {
    #expect(AlertState<RuleExitAnswer>.shortened("Checkout") == "Checkout")
    let long = "GET " + String(repeating: "a", count: 60) + " → 404"
    let short = AlertState<RuleExitAnswer>.shortened(long)
    #expect(short.count == 48)
    #expect(short.hasPrefix("GET aaa") && short.hasSuffix("aaa → 404") && short.contains("…"))
  }
}
