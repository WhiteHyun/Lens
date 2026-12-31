import Foundation
import Testing
@testable import DockUI

@MainActor
struct PaneGlideTests {
  @Test
  func `a pane goes its way frame by frame and arrives once, exactly at its end`() {
    let glide = PaneGlide()
    var lengths = [CGFloat]()
    var arrivals = 0
    glide.begin(from: 200, to: 300) { lengths.append($0) } arrived: { arrivals += 1 }

    glide.advance(to: 0.016)
    glide.advance(to: 0.064)
    #expect(lengths.count == 2)
    #expect(lengths == lengths.sorted())
    #expect(lengths.allSatisfy { $0 > 200 && $0 < 300 })
    #expect(arrivals == 0)

    glide.advance(to: 1)
    glide.advance(to: 1.1)
    #expect(lengths.count == 3)
    #expect(lengths.last == 300)
    #expect(arrivals == 1)
  }

  @Test
  func `a hand that catches the edge ends the way there`() {
    let glide = PaneGlide()
    var length: CGFloat = 200
    var arrivals = 0
    glide.begin(from: 200, to: 300) { length = $0 } arrived: { arrivals += 1 }

    glide.advance(to: 0.05)
    let caught = length
    glide.stop()
    glide.advance(to: 0.2)
    glide.advance(to: 1)
    #expect(length == caught)
    #expect(arrivals == 0)
  }

  @Test
  func `without a screen to show it on, the pane is there at once`() {
    let glide = PaneGlide()
    var length: CGFloat = 200
    var arrivals = 0
    glide.go(from: 200, to: 300, reduceMotion: false) { length = $0 } arrived: { arrivals += 1 }
    #expect(length == 300)
    #expect(arrivals == 1)
  }
}
