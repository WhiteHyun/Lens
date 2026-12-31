import BreakpointEditorFeature
import ComposableArchitecture
import Foundation
import LensFoundation
import MapLocalEditorFeature
import ProxyEngine
import RewriteEditorFeature
import RuleEditorUI
import RulesClient
import Testing
@testable import RuleEditorFeature

@MainActor
struct RuleEditorHostTests {
  @Test
  func `every kind's editor says the same things to its host`() {
    let said: [(RuleEditor.Outcome, [RuleEditor.Action])] = [
      (.closeRequested, [
        .breakpoint(.delegate(.closeRequested)),
        .mapLocal(.delegate(.closeRequested)),
        .rewrite(.delegate(.closeRequested)),
      ]),
      (.saved, [
        .breakpoint(.delegate(.saved)),
        .mapLocal(.delegate(.saved)),
        .rewrite(.delegate(.saved)),
      ]),
      (.savedInPlace, [
        .breakpoint(.delegate(.savedInPlace)),
        .mapLocal(.delegate(.savedInPlace)),
        .rewrite(.delegate(.savedInPlace)),
      ]),
      (.failed, [
        .breakpoint(.saveFinished(succeeded: false)),
        .breakpoint(.inPlaceSaveFinished(succeeded: false)),
        .mapLocal(.saveFinished(succeeded: false)),
        .mapLocal(.inPlaceSaveFinished(succeeded: false)),
        .rewrite(.saveFinished(succeeded: false)),
        .rewrite(.inPlaceSaveFinished(succeeded: false)),
      ]),
    ]
    for (outcome, actions) in said {
      for action in actions {
        #expect(action.outcome == outcome, "\(action)")
      }
    }
  }

  @Test
  func `a save that went through is told by the delegate, not by its result`() {
    #expect(RuleEditor.Action.breakpoint(.saveFinished(succeeded: true)).outcome == nil)
    #expect(RuleEditor.Action.mapLocal(.inPlaceSaveFinished(succeeded: true)).outcome == nil)
    #expect(RuleEditor.Action.rewrite(.saveTapped).outcome == nil)
  }

  @Test
  func `what a host presses goes to the editor it holds`() {
    let editors: [RuleEditor.State] = [
      .breakpoint(BreakpointEditorFeature.State(rule: nil, spaceId: UUID(9), id: UUID(0))),
      .mapLocal(MapLocalEditorFeature.State(mode: .create(), spaceId: UUID(9), id: UUID(0))),
      .rewrite(RewriteEditorFeature.State(rule: nil, spaceId: UUID(9), id: UUID(0))),
    ]
    expectNoDifference(
      editors.map(\.closeTapped),
      [.breakpoint(.closeTapped), .mapLocal(.closeTapped), .rewrite(.closeTapped)],
    )
    expectNoDifference(
      editors.map(\.saveShortcutPressed),
      [.breakpoint(.saveShortcutPressed), .mapLocal(.saveShortcutPressed), .rewrite(.saveShortcutPressed)],
    )
    expectNoDifference(
      editors.map(\.saveTapped),
      [.breakpoint(.saveTapped), .mapLocal(.saveTapped), .rewrite(.saveTapped)],
    )
  }

  @Test
  func `a rule is being saved until its last save is over, whatever was typed since`() {
    var breakpoint = BreakpointEditorFeature.State(rule: nil, spaceId: UUID(9), id: UUID(0))
    #expect(!RuleEditor.State.breakpoint(breakpoint).isBeingSaved)
    breakpoint.inPlaceSave.sent = BreakpointRule(id: UUID(0), name: "Older")
    #expect(RuleEditor.State.breakpoint(breakpoint).isBeingSaved)
    #expect(!RuleEditor.State.breakpoint(breakpoint).isSavingInPlace)

    var mapLocal = MapLocalEditorFeature.State(mode: .create(), spaceId: UUID(9), id: UUID(0))
    #expect(!RuleEditor.State.mapLocal(mapLocal).isBeingSaved)
    mapLocal.isSaving = true
    #expect(RuleEditor.State.mapLocal(mapLocal).isBeingSaved)

    var rewrite = RewriteEditorFeature.State(rule: nil, spaceId: UUID(9), id: UUID(0))
    #expect(!RuleEditor.State.rewrite(rewrite).isBeingSaved)
    rewrite.inPlaceSave.sent = RewriteRule(id: UUID(0), name: "Older")
    #expect(RuleEditor.State.rewrite(rewrite).isBeingSaved)
  }

  @Test
  func `a rule that can't be saved says where the reason stands`() {
    var breakpoint = BreakpointEditorFeature.State(rule: nil, spaceId: UUID(9), id: UUID(0))
    #expect(RuleEditor.State.breakpoint(breakpoint).blockedPart == nil)
    breakpoint.interceptRequest = false
    breakpoint.interceptResponse = false
    #expect(RuleEditor.State.breakpoint(breakpoint).blockedPart == .header)

    var mapLocal = MapLocalEditorFeature.State(mode: .create(), spaceId: UUID(9), id: UUID(0))
    #expect(RuleEditor.State.mapLocal(mapLocal).blockedPart == .field(.pattern))
    mapLocal.draft.matchPattern = "*/orders"
    #expect(RuleEditor.State.mapLocal(mapLocal).blockedPart == nil)
    mapLocal.draft.responseSource = .localFile
    #expect(RuleEditor.State.mapLocal(mapLocal).blockedPart == .field(.localPath))

    var rewrite = RewriteEditorFeature.State(rule: nil, spaceId: UUID(9), id: UUID(0))
    #expect(RuleEditor.State.rewrite(rewrite).blockedPart == .header)
    rewrite.actions = [RewriteAction(id: UUID(1), type: .addHeader, phase: .request)]
    #expect(RuleEditor.State.rewrite(rewrite).blockedPart == .field(.action(UUID(1))))
  }

  @Test
  func `an editor's title is what the list calls the rule as it stands`() {
    var breakpoint = BreakpointEditorFeature.State(rule: nil, spaceId: UUID(9), id: UUID(0))
    breakpoint.name = "Checkout"
    #expect(RuleEditor.State.breakpoint(breakpoint).title == "Checkout")
    breakpoint.name = "  "
    #expect(RuleEditor.State.breakpoint(breakpoint).title == BreakpointRuleSummary.displayName(for: breakpoint.draftRule))

    var mapLocal = MapLocalEditorFeature.State(mode: .create(), spaceId: UUID(9), id: UUID(0))
    mapLocal.draft.responseSource = .inlineBody
    #expect(RuleEditor.State.mapLocal(mapLocal).title == MapLocalRuleSummary.displayName(for: mapLocal.draft.makeRule()))
    #expect(!RuleEditor.State.mapLocal(mapLocal).title.isEmpty)

    let rewrite = RewriteEditorFeature.State(rule: nil, spaceId: UUID(9), id: UUID(0))
    #expect(RuleEditor.State.rewrite(rewrite).title == RewriteRuleSummary.displayName(for: rewrite.draftRule))
    #expect(!RuleEditor.State.rewrite(rewrite).title.isEmpty)
  }
}
