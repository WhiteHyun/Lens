import Foundation
import Testing
@testable import BreakpointInterceptUI

@MainActor
struct BreakpointWaitingLabelTests {
  @Test
  func `waiting label formats seconds and minutes`() {
    let start = Date(timeIntervalSince1970: 100)

    #expect(BreakpointWaitingLabel.text(since: start, now: start.addingTimeInterval(12)) == "Waiting 12s")
    #expect(BreakpointWaitingLabel.text(since: start, now: start.addingTimeInterval(127)) == "Waiting 2m 7s")
    #expect(BreakpointWaitingLabel.text(since: start, now: start.addingTimeInterval(11.999_999)) == "Waiting 12s")
  }
}
