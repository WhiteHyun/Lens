import Foundation
import Testing
@testable import DockUI

struct DockGeometryTests {
  private func range(in height: CGFloat) -> PaneRange {
    DockGeometry.range(in: height, minDock: 240, minPage: 140)
  }

  @Test
  func `a dock takes four fifths at most and leaves the page its minimum`() {
    #expect(range(in: 1000) == PaneRange(minimum: 240, limit: 800))
    #expect(range(in: 600) == PaneRange(minimum: 240, limit: 460))
  }

  @Test
  func `in a window too small for both, the dock keeps its minimum and stays inside`() {
    for height in stride(from: CGFloat(0), through: 380, by: 20) {
      let range = range(in: height)
      #expect(range.fitted(height * DockGeometry.peekFraction) == min(240, height))
      #expect(range.fitted(.infinity) <= height)
    }
    #expect(range(in: -10).fitted(100) == 0)
  }

  @Test
  func `a double-click goes to the standard height, and from there to the one for reading`() {
    let range = range(in: 1000)
    #expect(DockGeometry.standardHeight(from: 553, in: 1000, range: range) == 400)
    #expect(DockGeometry.standardHeight(from: 400, in: 1000, range: range) == 700)
    #expect(DockGeometry.standardHeight(from: 700, in: 1000, range: range) == 400)
    #expect(DockGeometry.standardHeight(from: 400, in: 1000, range: range, standard: 0.5) == 500)
    #expect(DockGeometry.standardHeight(from: 500, in: 1000, range: range, standard: 0.5) == 700)
  }

  @Test
  func `the standard share is kept whole, however little of it a small window shows`() {
    let small = range(in: 500)
    let shown = DockGeometry.standardHeight(from: 333, in: 500, range: small)
    #expect(shown == 240)
    #expect(DockGeometry.standardFraction(at: shown, in: 500, range: small) == DockGeometry.peekFraction)

    let next = DockGeometry.standardHeight(from: shown, in: 500, range: small)
    #expect(DockGeometry.standardFraction(at: next, in: 500, range: small) == DockGeometry.expandFraction)
  }
}
