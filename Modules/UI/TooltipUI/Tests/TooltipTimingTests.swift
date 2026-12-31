import CoreGraphics
import Foundation
import Testing
@testable import TooltipUI

struct TooltipTimingTests {
  private let timing: TooltipTiming = .init(restDelay: 0.5, warmWindow: 0.25)
  private let now: Date = .init(timeIntervalSinceReferenceDate: 1000)

  @Test
  func `the first tooltip waits for the pointer to rest`() {
    #expect(timing.delay(now: now, lastDismissedAt: nil) == 0.5)
  }

  @Test
  func `moving straight to another control shows its tooltip at once`() {
    #expect(timing.delay(now: now, lastDismissedAt: now.addingTimeInterval(-0.1)) == 0)
  }

  @Test
  func `after a pause the delay applies again`() {
    #expect(timing.delay(now: now, lastDismissedAt: now.addingTimeInterval(-1)) == 0.5)
  }
}

struct TooltipPlacementTests {
  private let screen: CGRect = .init(x: 0, y: 0, width: 1000, height: 800)
  private let size: CGSize = .init(width: 100, height: 24)

  @Test
  func `sits centered below the control`() {
    let anchor = CGRect(x: 400, y: 500, width: 40, height: 20)
    #expect(TooltipPlacement.frame(size: size, anchor: anchor, screen: screen) == CGRect(x: 370, y: 470, width: 100, height: 24))
  }

  @Test
  func `flips above when there is no room below`() {
    let anchor = CGRect(x: 400, y: 10, width: 40, height: 20)
    #expect(TooltipPlacement.frame(size: size, anchor: anchor, screen: screen).minY == 36)
  }

  @Test
  func `stays on screen near the edge`() {
    let anchor = CGRect(x: 0, y: 500, width: 20, height: 20)
    #expect(TooltipPlacement.frame(size: size, anchor: anchor, screen: screen).minX == 8)
  }
}
