import SwiftUI
import Testing
@testable import ToastUI

struct ToastGlyphMotionTests {
  private let timeline: KeyframeTimeline<ToastGlyphFrame> = .init(initialValue: ToastGlyphFrame()) {
    ToastGlyphMotion.keyframes(particlePeak: 0.95)
  }

  @Test
  func `nothing shows until the glyph's start`() {
    let frame = timeline.value(time: 0.15)
    #expect(frame.circleScale == 0)
    #expect(frame.particleOpacity == 0)
    #expect(frame.check == 0)
  }

  @Test
  func `the circle grows past its size and settles on it`() {
    let peak = stride(from: 0.16, through: 0.6, by: 0.005).map { timeline.value(time: $0).circleScale }.max() ?? 0
    #expect(peak > 1.15 && peak < 1.3)
    #expect(abs(timeline.value(time: timeline.duration).circleScale - 1) < 0.01)
  }

  @Test
  func `the particles show at once, then travel out as they fade`() {
    let shown = timeline.value(time: 0.335 + 0.024)
    #expect(abs(shown.particleOpacity - 0.95) < 0.001)
    #expect(abs(shown.particleLength - 2.5) < 0.001)

    let ended = timeline.value(time: 0.335 + 0.3)
    #expect(ended.particleOpacity < 0.001)
    #expect(abs(ended.particleDistance - 14) < 0.001)
    #expect(abs(ended.particleLength - 1) < 0.001)
  }

  @Test
  func `the check draws after the particles have left`() {
    #expect(timeline.value(time: 0.42).check == 0)
    #expect(abs(timeline.value(time: 0.43 + 0.125).check - 0.5) < 0.01)
    #expect(abs(timeline.value(time: 0.68).check - 1) < 0.001)
  }

  @Test
  func `the glyph ends as it is drawn with Reduce Motion`() {
    let end = timeline.value(time: timeline.duration)
    #expect(abs(end.circleScale - ToastGlyphFrame.settled.circleScale) < 0.01)
    #expect(end.particleOpacity == ToastGlyphFrame.settled.particleOpacity)
    #expect(end.check == ToastGlyphFrame.settled.check)
  }

  @Test
  func `a particle shortens toward its outer end`() {
    let box = CGRect(x: 0, y: 0, width: 15, height: 15)
    let long = ToastBurstShape(distance: 8, length: 2.5, angles: [0]).path(in: box).boundingRect
    let short = ToastBurstShape(distance: 8, length: 1, angles: [0]).path(in: box).boundingRect
    #expect(abs(long.maxX - short.maxX) < 0.001)
    #expect(abs(long.minX - (7.5 + 8 - 1.25)) < 0.001)
    #expect(abs(short.width - 1) < 0.001)
  }
}
