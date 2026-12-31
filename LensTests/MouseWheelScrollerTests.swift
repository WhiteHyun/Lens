import AppKit
import Testing
@testable import Lens

@MainActor
struct MouseWheelScrollerTests {
  @Test
  func `discrete wheel only`() throws {
    let wheel = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: -1, wheel2: 0, wheel3: 0))
    wheel.flags = []
    let event = try #require(NSEvent(cgEvent: wheel))
    #expect(MouseWheelScroller.isDiscreteVerticalWheel(event))
    wheel.flags = .maskShift
    let shifted = try #require(NSEvent(cgEvent: wheel))
    #expect(!MouseWheelScroller.isDiscreteVerticalWheel(shifted))
    let pixel = try #require(CGEvent(
      scrollWheelEvent2Source: nil,
      units: .pixel,
      wheelCount: 1,
      wheel1: -15,
      wheel2: 0,
      wheel3: 0,
    ))
    pixel.flags = []
    let precise = try #require(NSEvent(cgEvent: pixel))
    #expect(!MouseWheelScroller.isDiscreteVerticalWheel(precise))
  }

  @Test
  func `ticks accumulate without adding distance`() {
    var motion = WheelMotion()
    motion.add(40, at: 0)
    let first = motion.advance(at: 0.06)
    #expect(first > 0 && first < 40)
    motion.add(20, at: 0.06)
    let second = motion.advance(at: 0.1)
    #expect(!motion.isFinished)
    #expect(first + second + motion.advance(at: 0.3) == 60)
    #expect(motion.isFinished)
    #expect(motion.advance(at: 0.4) == 0)
  }

  @Test(arguments: [60, 120])
  func `four notches at 160 ms intervals keep moving between ticks`(refreshRate: Int) {
    var motion = WheelMotion()
    var nextNotch = 0
    var distance: CGFloat = 0
    var lastMovement: TimeInterval = 0
    var longestGap: TimeInterval = 0

    for frame in 0 ... refreshRate {
      let time = Double(frame) / Double(refreshRate)
      let start = Double(nextNotch) * 0.16
      if nextNotch < 4, time >= start {
        motion.add(10, at: start)
        nextNotch += 1
      }
      let delta = motion.advance(at: time)
      #expect(delta >= 0)
      if delta > 0 {
        longestGap = max(longestGap, time - lastMovement)
        lastMovement = time
        distance += delta
      }
    }

    #expect(longestGap < 0.05)
    #expect(distance == 40)
    #expect(motion.isFinished)
  }

  @Test
  func `slow notches move on every frame of a fast display`() {
    var motion = WheelMotion()
    var steps = [CGFloat]()
    for frame in 0 ..< 144 {
      let time = Double(frame) / 120
      if frame.isMultiple(of: 12), frame < 120 {
        motion.add(15, at: time)
      }
      steps.append(motion.advance(at: time))
    }
    #expect(steps[36 ..< 108].allSatisfy { $0 > 0 })
    #expect(steps.reduce(0, +) == 150)
    #expect(motion.isFinished)
  }

  @Test
  func `direction change drops unfinished travel`() {
    var motion = WheelMotion()
    motion.add(100, at: 0)
    motion.add(30, at: 0.05)
    _ = motion.advance(at: 0.1)
    motion.add(-10, at: 0.1)
    let first = motion.advance(at: 0.12)
    #expect(first < 0)
    #expect(first + motion.advance(at: 0.35) == -10)
    #expect(motion.isFinished)
  }
}
