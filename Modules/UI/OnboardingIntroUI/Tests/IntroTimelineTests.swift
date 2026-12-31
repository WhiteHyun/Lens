import Foundation
import Testing
@testable import OnboardingIntroUI

struct IntroTimelineTests {
  @Test
  func `opening begins transparent and forms the orb before the surface`() {
    let opening = IntroTimeline.frame(at: 0)
    #expect(opening.backgroundOpacity == 0)
    #expect(opening.orbOpacity == 0)
    #expect(opening.maskRadius == 0)
    #expect(opening.logoOpacity == 0)
    #expect(opening.headlineProgress == 0)
    #expect(opening.buttonProgress == 0)
    #expect(!opening.isReady)
    #expect(!opening.isSurfaceRevealed)

    let orb = IntroTimeline.frame(at: 1)
    #expect(orb.orbOpacity == 1)
    #expect(orb.orbScale == 1)
    #expect(orb.maskRadius == 160)
    #expect(orb.backgroundOpacity == 0)
    #expect(!orb.isSurfaceRevealed)
  }

  @Test
  func `surface expansion preserves its endpoints and has a symmetric midpoint`() {
    let start = IntroTimeline.frame(at: IntroTimeline.expansionTime)
    let middle = IntroTimeline.frame(at: IntroTimeline.expansionTime + 0.5)
    let end = IntroTimeline.frame(at: IntroTimeline.expansionTime + IntroTimeline.expansionDuration)
    #expect(start.isSurfaceRevealed)
    #expect(start.orbOpacity == 1)
    #expect(start.orbScale == 1)
    #expect(start.blobScale == 1.2)
    #expect(start.maskRadius == 160)
    #expect(abs(middle.orbOpacity - 0.5) < 0.0001)
    #expect(abs(middle.orbScale - 4.5) < 0.0001)
    #expect(abs(middle.blobScale - 15.6) < 0.0001)
    #expect(abs(middle.maskRadius - 1080) < 0.001)
    #expect(end.orbOpacity == 0)
    #expect(end.orbScale == 8)
    #expect(end.blobScale == 30)
    #expect(end.maskRadius == 2000)
    #expect(end.backgroundOpacity == 1)
  }

  @Test
  func `logo reveals before the headline and leaves before controls settle`() {
    let beforeLogo = IntroTimeline.frame(at: IntroTimeline.sellIntroTime + 1)
    let logo = IntroTimeline.frame(at: IntroTimeline.sellIntroTime + 2)
    let headlineStart = IntroTimeline.frame(at: IntroTimeline.headlineTime)
    let headlineMiddle = IntroTimeline.frame(at: IntroTimeline.headlineTime + 0.8)
    let complete = IntroTimeline.frame(at: IntroTimeline.completionTime)
    #expect(beforeLogo.logoOpacity == 0)
    #expect(logo.logoOpacity > 0.9)
    #expect(logo.logoBlur < 4)
    #expect(logo.headlineProgress == 0)
    #expect(headlineStart.headlineProgress == 0)
    #expect(abs(headlineMiddle.headlineProgress - 0.5) < 0.0001)
    #expect(complete.logoOpacity == 0)
    #expect(complete.headlineProgress == 1)
    #expect(complete.buttonProgress > 0.95)
    #expect(complete.isReady)
    #expect(complete.isSurfaceRevealed)
  }

  @Test
  func `words, button, logo and orb stand still from the rest time on`() {
    let rest = IntroTimeline.frame(at: IntroTimeline.restTime)
    let later = IntroTimeline.frame(at: 120)
    #expect(rest.orbOpacity == 0)
    #expect(rest.logoOpacity == 0)
    #expect(rest.headlineProgress == later.headlineProgress)
    #expect(abs(rest.buttonProgress - later.buttonProgress) < 0.0001)
    #expect(rest.isReady)
    for index in 0 ..< 40 {
      let amount = IntroTimeline.characterProgress(index: index, isPeriod: false, elapsed: IntroTimeline.restTime)
      #expect(abs(amount - 1) < 0.0001)
    }
  }

  @Test
  func `input readiness and surface chrome switch only at their boundaries`() {
    let epsilon = 0.000_001
    #expect(!IntroTimeline.frame(at: IntroTimeline.expansionTime - epsilon).isSurfaceRevealed)
    #expect(IntroTimeline.frame(at: IntroTimeline.expansionTime).isSurfaceRevealed)
    #expect(!IntroTimeline.frame(at: IntroTimeline.buttonTime - epsilon).isReady)
    #expect(IntroTimeline.frame(at: IntroTimeline.buttonTime).isReady)
    #expect(IntroTimeline.frame(at: IntroTimeline.buttonTime + epsilon).isReady)
    #expect(IntroTimeline.frame(at: 120).isReady)
  }

  @Test
  func `reduce motion immediately exposes stable content and controls without an orb`() {
    let initial = IntroTimeline.frame(at: 0, reduceMotion: true)
    for time in [0.0, 2, 4.3, 8.9, 30, .infinity, .nan] {
      #expect(IntroTimeline.frame(at: time, reduceMotion: true) == initial)
    }
    #expect(initial.backgroundOpacity == 1)
    #expect(initial.orbOpacity == 0)
    #expect(initial.logoOpacity == 0)
    #expect(initial.logoBlur == 0)
    #expect(initial.logoOffset == 0)
    #expect(initial.headlineProgress == 1)
    #expect(initial.buttonProgress == 1)
    #expect(initial.isReady)
    #expect(initial.isSurfaceRevealed)
  }

  @Test
  func `invalid elapsed inputs normalize to the opening frame`() {
    let opening = IntroTimeline.frame(at: 0)
    for time in [-1.0, -.infinity, .infinity, .nan] {
      #expect(IntroTimeline.frame(at: time) == opening)
    }
  }

  @Test
  func `all rendered scalars stay finite and visibility stays bounded`() {
    let times = stride(from: 0.0, through: 30, by: 1.0 / 60).map(\.self)
      + [1000, 1_000_000, Double.greatestFiniteMagnitude]
    for time in times {
      let frame = IntroTimeline.frame(at: time)
      let allScalarsAreFinite = scalars(frame).allSatisfy(\.isFinite)
      #expect(allScalarsAreFinite, "Nonfinite frame at \(time)")
      for opacity in [
        frame.backgroundOpacity,
        frame.orbOpacity,
        frame.logoOpacity,
        frame.headlineProgress,
        frame.buttonProgress,
      ] {
        #expect((0 ... 1).contains(opacity))
      }
      #expect(frame.logoBlur >= 0)
      #expect(frame.maskRadius >= 0)
    }
  }

  @Test
  func `visual state is continuous across every choreography boundary`() {
    let boundaries = [
      0.0,
      1,
      IntroTimeline.sellIntroTime,
      3.7,
      IntroTimeline.expansionTime,
      IntroTimeline.sellIntroTime + 1,
      4.45,
      IntroTimeline.expansionTime + IntroTimeline.expansionDuration,
      IntroTimeline.sellIntroTime + 2,
      IntroTimeline.sellIntroTime + 3.15,
      IntroTimeline.headlineTime,
      IntroTimeline.buttonTime,
      IntroTimeline.completionTime,
    ]
    for boundary in boundaries {
      let before = scalars(IntroTimeline.frame(at: boundary - 0.000_001))
      let after = scalars(IntroTimeline.frame(at: boundary + 0.000_001))
      for (left, right) in zip(before, after) {
        #expect(abs(right - left) < 0.01, "Jump at \(boundary): \(left) -> \(right)")
      }
    }
  }

  @Test
  func `headline characters use a thirty millisecond reading order delay`() throws {
    let start = IntroTimeline.headlineTime
    for index in 0 ..< 24 {
      let onset = start + Double(index) * 0.03
      #expect(IntroTimeline.characterProgress(index: index, isPeriod: false, elapsed: onset - 0.0001) == 0)
      #expect(IntroTimeline.characterProgress(index: index, isPeriod: false, elapsed: onset + 0.05) > 0)
      let shifted = IntroTimeline.characterProgress(index: index, isPeriod: false, elapsed: onset + 0.5)
      let first = IntroTimeline.characterProgress(index: 0, isPeriod: false, elapsed: start + 0.5)
      #expect(abs(shifted - first) < 0.0001)
      #expect(IntroTimeline.characterProgress(index: index, isPeriod: false, elapsed: 30) == 1)
    }
    let halfway = (0 ..< 24).map {
      IntroTimeline.characterProgress(index: $0, isPeriod: false, elapsed: start + 0.5)
    }
    #expect(try #require(halfway.first) > halfway.last!)
    for (first, next) in zip(halfway, halfway.dropFirst()) {
      #expect(first >= next)
    }
  }

  @Test
  func `periods use their fixed delay independently of character index`() {
    let onset = IntroTimeline.headlineTime + 0.65
    for index in [0, 5, 20, 80] {
      #expect(IntroTimeline.characterProgress(index: index, isPeriod: true, elapsed: onset - 0.0001) == 0)
      #expect(IntroTimeline.characterProgress(index: index, isPeriod: true, elapsed: onset + 0.05) > 0)
      let period = IntroTimeline.characterProgress(index: index, isPeriod: true, elapsed: onset + 0.5)
      let ordinary = IntroTimeline.characterProgress(
        index: 0,
        isPeriod: false,
        elapsed: IntroTimeline.headlineTime + 0.5,
      )
      #expect(abs(period - ordinary) < 0.0001)
    }
  }

  @Test
  func `character rendering stays bounded for invalid input and obeys reduce motion`() {
    for time in [-1.0, -.infinity, .infinity, .nan] {
      #expect(IntroTimeline.characterProgress(index: 0, isPeriod: false, elapsed: time) == 0)
    }
    for time in [0.0, 8, 30, Double.greatestFiniteMagnitude] {
      for index in [-10, 0, 10, 80] {
        let value = IntroTimeline.characterProgress(index: index, isPeriod: false, elapsed: time)
        #expect(value.isFinite && (0 ... 1).contains(value))
        #expect(IntroTimeline.characterProgress(index: index, isPeriod: true, elapsed: time, reduceMotion: true) == 1)
      }
      #expect(
        IntroTimeline.characterProgress(index: -10, isPeriod: false, elapsed: time)
          == IntroTimeline.characterProgress(index: 0, isPeriod: false, elapsed: time)
      )
    }
  }

  private func scalars(_ frame: IntroTimeline.Frame) -> [Double] {
    [
      frame.elapsed,
      frame.backgroundOpacity,
      frame.orbOpacity,
      frame.orbScale,
      frame.orbRotation,
      frame.blobScale,
      frame.maskRadius,
      frame.logoOpacity,
      frame.logoScale,
      frame.logoBlur,
      frame.logoOffset,
      frame.headlineProgress,
      frame.buttonProgress,
    ]
  }
}
