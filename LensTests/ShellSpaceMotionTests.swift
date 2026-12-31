import Foundation
import Testing
@testable import Lens

struct ShellSpaceMotionTests {
  @Test
  func `cancel source return follows the recorded residual while the draft is already gone`() {
    let motion = ShellSpaceCreationReturn(width: 452)
    let observations: [(time: Double, offset: Double)] = [
      (27.308333, -242),
      (27.333333, -172),
      (27.353333, -81),
      (27.37, -54),
      (27.395, -36),
      (27.411667, -29),
      (27.428333, -15),
      (27.453333, -10),
      (27.47, -5),
      (27.495, -3),
      (27.511667, -2),
      (27.533333, -1),
      (27.55, 0),
      (27.566667, 0),
      (27.583333, 0),
      (27.6, 0),
    ]
    let errorSquared = observations.reduce(0.0) { result, observation in
      let error = motion.sample(at: observation.time - 27.308333).position - observation.offset
      return result + error * error
    }
    #expect(sqrt(errorSquared / Double(observations.count)) < 8.1)
    #expect(abs(motion.sample(at: 0).position + 242) < 1e-10)
    #expect(motion.sample(at: 2).isSettled)

    let partialEntry = ShellSpaceCreationReturn(width: 452, entryElapsed: 0.02)
    #expect(abs(partialEntry.sample(at: 0).position) < 30)
    let instantCancel = ShellSpaceCreationReturn(width: 452, entryElapsed: 0)
    #expect(instantCancel.sample(at: 0).position == 0)
    let reduced = ShellSpaceCreationReturn(width: 452, reduceMotion: true)
    #expect(reduced.sample(at: 0).position == 0)
    #expect(reduced.sample(at: 0).isSettled)
  }

  @Test
  func `recorded clicks settle sooner without retuning native finger release`() {
    var click = ShellSpaceMotion()
    click.begin(selectedIndex: 1, count: 4, width: 256)
    click.settle(to: 2, at: 0, response: ShellSpaceMotionTiming.programmaticResponse)
    _ = click.advance(elapsed: 0.1)
    #expect((1.75 ... 1.80).contains(click.position))

    var release = ShellSpaceMotion()
    release.begin(selectedIndex: 1, count: 4, width: 256)
    release.settle(to: 2, at: 0)
    _ = release.advance(elapsed: 0.1)
    #expect((1.44 ... 1.49).contains(release.position))

    let current = click.position
    click.begin(selectedIndex: 2, count: 4, width: 256)
    #expect(abs(click.position - current) < 1e-12)
    click.settle(to: 2, at: 1)
    _ = click.advance(elapsed: 0.1)
    let remainingFraction = (2 - click.position) / (2 - current)
    #expect((0.51 ... 0.56).contains(remainingFraction))
  }

  @Test
  func `nonadjacent selection blends source and destination without intermediate themes`() throws {
    let forward = try #require(ShellSpaceMotionPolicy.themeBlend(position: 1, count: 4, transition: 0 ... 3))
    #expect(forward.lower == 0 && forward.upper == 3)
    #expect(abs(forward.fraction - 1.0 / 3) < 1e-12)
    let reverse = try #require(ShellSpaceMotionPolicy.themeBlend(position: 2, count: 4, transition: 0 ... 3))
    #expect(abs(reverse.fraction - 2.0 / 3) < 1e-12)
    let tracking = try #require(ShellSpaceMotionPolicy.themeBlend(position: 1.25, count: 4))
    #expect(tracking == .init(lower: 1, upper: 2, fraction: 0.25))
    #expect(ShellSpaceMotionPolicy.themeBlend(position: 0, count: 0) == nil)
    #expect(ShellSpaceMotionPolicy.themeBlend(position: -1, count: 4, transition: 1 ... 3)?.fraction == 0)
    #expect(ShellSpaceMotionPolicy.themeBlend(position: 5, count: 4, transition: 0 ... 2)?.fraction == 1)
  }

  @Test
  func `bounded original arithmetic matches captured native values`() {
    #expect(ShellSpaceMotionPolicy.dragPosition(current: 242, deltaX: -300) == 392)
    #expect(abs(ShellSpaceMotionPolicy.presentationPosition(raw: 1000, lower: 0, upper: 968)
        - 972.7113163972286) < 1e-10)
    #expect(abs(ShellSpaceMotionPolicy.presentationPosition(raw: -1000, lower: 0, upper: 242)
        + 94.44444444444447) < 1e-10)
    #expect(ShellSpaceMotionPolicy.isSlowRelease(velocity: 4.9999))
    #expect(!ShellSpaceMotionPolicy.isSlowRelease(velocity: 5))
    #expect(ShellSpaceMotionPolicy.settlingVelocity(current: 100, target: 200, velocity: -10) == 0)
  }

  @Test
  func `short release uses time not event count and stale samples stop flicks`() {
    var motion = ShellSpaceMotion()
    motion.begin(selectedIndex: 2, count: 5, width: 256)
    motion.change(deltaX: -10, time: 1)
    motion.change(deltaX: -10, time: 1.02)
    #expect(motion.proposedTarget(at: 1.03, cancelled: false) == 3)
    #expect(motion.proposedTarget(at: 1.2, cancelled: false) == 2)
  }

  @Test
  func `single sample and exact velocity window have no velocity`() {
    var tracker = ShellSpaceVelocityTracker()
    tracker.append(position: 10, time: 0)
    #expect(tracker.velocity(now: 0) == 0)
    tracker.append(position: 30, time: 0.1)
    #expect(tracker.velocity(now: 0.1) == 0)
  }

  @Test
  func `release is bounded to one neighbor and cancellation stays selected`() {
    var motion = ShellSpaceMotion()
    motion.begin(selectedIndex: 2, count: 7, width: 256)
    motion.change(deltaX: -10000, time: 0)
    motion.change(deltaX: -100, time: 0.02)
    #expect(motion.proposedTarget(at: 0.02, cancelled: false) == 3)
    #expect(motion.proposedTarget(at: 0.02, cancelled: true) == 2)
  }

  @Test
  func `interrupted edge return preserves presentation without double resistance`() {
    var motion = ShellSpaceMotion()
    motion.begin(selectedIndex: 3, count: 4, width: 256)
    motion.change(deltaX: -400, time: 0)
    let outside = motion.position
    #expect(outside > 3 && outside < 3.2)
    motion.settle(to: 3, at: 0)
    _ = motion.advance(elapsed: 0.05)
    let returning = motion.position
    motion.begin(selectedIndex: 3, count: 4, width: 256)
    #expect(abs(motion.position - returning) < 1e-12)
    #expect(motion.position < outside)
    motion.settle(to: 3, at: 1)
    let settled = motion.advance(elapsed: 2)
    #expect(settled)
    #expect(motion.position == 3)
  }

  @Test
  func `new swipe interrupts settling from current position`() {
    var motion = ShellSpaceMotion()
    motion.begin(selectedIndex: 2, count: 5, width: 256)
    motion.change(deltaX: -200, time: 0)
    motion.settle(to: 3, at: 0)
    _ = motion.advance(elapsed: 0.04)
    let displayed = motion.position
    motion.begin(selectedIndex: 3, count: 5, width: 256)
    #expect(abs(motion.position - displayed) < 1e-12)
    motion.change(deltaX: 20, time: 1)
    #expect(motion.position < displayed)
  }

  @Test
  func `consecutive flicks advance from the committed space`() {
    for direction in [-1, 1] {
      var motion = ShellSpaceMotion()
      motion.begin(selectedIndex: 3, count: 7, width: 256)
      motion.change(deltaX: -20 * Double(direction), time: 0)
      motion.settle(to: 3 + direction, at: 0)
      _ = motion.advance(elapsed: 0.03)
      let visible = motion.position
      motion.begin(selectedIndex: 3 + direction, count: 7, width: 256)
      #expect(abs(motion.position - visible) < 1e-12)
      motion.change(deltaX: -20 * Double(direction), time: 0.04)
      motion.change(deltaX: -20 * Double(direction), time: 0.06)
      #expect(motion.proposedTarget(at: 0.07, cancelled: false) == 3 + 2 * direction)
      #expect(motion.proposedTarget(at: 0.07, cancelled: true) == 3 + direction)
    }
  }

  @Test
  func `critical spring has no overshoot and manager can settle at zero`() {
    let spring = ShellSpaceSpring(origin: 1, target: 0, velocity: 0)
    let samples = (0 ... 60).map { spring.sample(at: Double($0) / 60).position }
    #expect(samples.allSatisfy { (0 ... 1).contains($0) })
    #expect(zip(samples, samples.dropFirst()).allSatisfy { $0 >= $1 })
    var motion = ShellSpaceMotion()
    motion.begin(selectedIndex: 1, count: 3, width: 256)
    motion.change(deltaX: 400, time: 0)
    #expect(motion.proposedTarget(at: 1, cancelled: false) == 0)
  }
}
