import Foundation
import Testing
@testable import DockUI

struct PaneRangeTests {
  private let range: PaneRange = .init(minimum: 240, limit: 500)

  @Test
  func `a drag goes on from the length that is shown`() {
    #expect(range.dragged(from: 320, by: 25) == 345)
    #expect(range.dragged(from: 320, by: -25) == 295)
  }

  @Test
  func `a drag stops at the limit and at the minimum`() {
    #expect(range.dragged(from: 320, by: 400) == 500)
    #expect(range.dragged(from: 320, by: -90) == 240)
  }

  @Test
  func `with less than half the minimum left the pane closes, and not before`() {
    #expect(range.dragged(from: 320, by: -200) == 240)
    #expect(range.dragged(from: 320, by: -201) == nil)
    #expect(range.dragged(from: 320, by: -190) == 240)
    #expect(range.dragged(from: 320, by: -30) == 290)
  }

  @Test
  func `where there is less room than the minimum, the minimum counts`() {
    let tight = PaneRange(minimum: 240, limit: 100)
    #expect(tight.fitted(80) == 240)
    #expect(tight.fitted(600) == 240)
  }
}
