import CustomDump
import Foundation
import ProxyEngine
import Testing
@testable import TransactionDetailUI

extension UUID {
  init(_ number: UInt8) {
    self.init(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, number))
  }
}

@MainActor
struct RuleLinkTests {
  private let mock: AppliedRule = .init(ruleID: UUID(1), ruleName: "Mock orders", kind: .mapLocal, phase: .response)
  private let header: AppliedRule = .init(ruleID: UUID(2), ruleName: "Debug header", kind: .rewrite, phase: .request)
  private let pause: AppliedRule = .init(ruleID: UUID(3), ruleName: "", kind: .breakpoint, phase: .request)

  @Test
  func `rules that acted keep their order, and each says where it is now`() {
    var asked = [Set<UUID>]()
    let links = RuleLinks(
      places: { ids in
        asked.append(ids)
        return [UUID(1): .activeSpace, UUID(2): .otherSpace, UUID(3): .deleted]
      },
      open: { _ in },
    )

    let rows = RuleLink.acted([header, mock, pause, mock], links: links)

    expectNoDifference(rows, [
      RuleLink(id: .acted(0), ruleID: UUID(2), kind: .rewrite, name: "Debug header", place: .otherSpace),
      RuleLink(id: .acted(1), ruleID: UUID(1), kind: .mapLocal, name: "Mock orders", place: .activeSpace),
      RuleLink(id: .acted(2), ruleID: UUID(3), kind: .breakpoint, name: "", place: .deleted),
      RuleLink(id: .acted(3), ruleID: UUID(1), kind: .mapLocal, name: "Mock orders", place: .activeSpace),
    ])
    #expect(rows.map(\.opens) == [false, true, false, true])
    #expect(asked == [[UUID(1), UUID(2), UUID(3)]])
  }

  @Test
  func `without the app's links a rule is its name alone`() {
    let row = RuleLink.acted([mock], links: nil)[0]
    #expect(!row.opens)
    #expect(row.note == nil)
  }

  @Test
  func `VoiceOver reads the name, the kind, what the row shows and why it can't open`() {
    let places: [UUID: RuleLinks.Place] = [UUID(1): .activeSpace, UUID(2): .otherSpace, UUID(3): .deleted]
    let rows = RuleLink.acted([mock, header, pause], links: RuleLinks(places: { _ in places }, open: { _ in }))
    #expect(rows[0].spokenLabel(["Response"]) == "Mock orders, Map Local, Response")
    #expect(rows[1].spokenLabel(["Request"]) == "Debug header, Rewrite, Request, Not in this Space")
    #expect(rows[2].title == "Breakpoint")
    #expect(rows[2].spokenLabel(["Request"]) == "Breakpoint, Request, Deleted")
  }
}

@MainActor
struct RuleLinkHighlightTests {
  private let rows: [RuleLink.ID] = [.acted(0), .acted(2), .acted(3)]
  private let still: CGPoint = .init(x: 10, y: 10)

  @Test
  func `the arrows start at an end and stop at the other`() {
    let highlight = RuleLinkHighlight()
    var seen = [RuleLink.ID?]()
    for step in [1, 1, 1, 1, -1] {
      highlight.move(by: step, in: rows, pointer: still)
      seen.append(highlight.id)
    }
    #expect(seen == [.acted(0), .acted(2), .acted(3), .acted(3), .acted(2)])

    let upwards = RuleLinkHighlight()
    upwards.move(by: -1, in: rows, pointer: still)
    #expect(upwards.id == .acted(3))
  }

  @Test
  func `nothing to open, nothing to highlight`() {
    let highlight = RuleLinkHighlight()
    highlight.move(by: 1, in: [], pointer: still)
    #expect(highlight.id == nil)
  }

  @Test
  func `the pointer and the arrows share one highlight`() {
    let highlight = RuleLinkHighlight()
    highlight.pointerMoved(over: .acted(2), at: still)
    highlight.move(by: 1, in: rows, pointer: still)
    #expect(highlight.id == .acted(3))

    highlight.pointerLeft(.acted(2))
    #expect(highlight.id == .acted(3))

    highlight.pointerMoved(over: .acted(0), at: CGPoint(x: 11, y: 10))
    #expect(highlight.id == .acted(0))
    highlight.pointerLeft(.acted(0))
    #expect(highlight.id == nil)
  }

  @Test
  func `a row that scrolls under a resting pointer doesn't take the highlight`() {
    let highlight = RuleLinkHighlight()
    highlight.move(by: -1, in: rows, pointer: still)
    highlight.pointerMoved(over: .acted(0), at: still)
    #expect(highlight.id == .acted(3))
  }
}
