import Foundation
import Testing
@testable import FeatureTourUI

struct FeatureTourPlaybackTests {
  @Test
  func `automatic playback changes chapters without losing fractional time`() {
    var playback = FeatureTourPlayback()
    playback.advance(by: 8.75)
    #expect(playback.chapter == .spaces)
    #expect(abs(playback.elapsed - 0.25) < 0.0001)
    playback.advance(by: 25.5)
    #expect(playback.chapter == .inspect)
    #expect(abs(playback.elapsed - 0.25) < 0.0001)
  }

  @Test
  func `selection restarts the selected demonstration and preserves pause`() {
    var playback = FeatureTourPlayback()
    playback.advance(by: 4)
    playback.isPaused = true
    playback.select(.rules)
    #expect(playback.chapter == .rules)
    #expect(playback.progress == 0)
    playback.advance(by: 20)
    #expect(playback.chapter == .rules)
    #expect(playback.elapsed == 0)
    playback.isPaused = false
    playback.advance(by: 3)
    #expect(playback.elapsed == 3)
    playback.select(.rules)
    #expect(playback.elapsed == 0)
  }

  @Test
  func `reduced motion preserves playback position until motion is allowed`() {
    var playback = FeatureTourPlayback()
    playback.advance(by: 2)
    let original = playback
    playback.advance(by: 100, reduceMotion: true)
    #expect(playback == original)
    playback.advance(by: 1)
    #expect(playback.elapsed == 3)
  }

  @Test(arguments: [-1.0, .nan, .infinity, -.infinity])
  func `invalid clock samples leave playback unchanged`(interval: Double) {
    var playback = FeatureTourPlayback()
    let original = playback
    playback.advance(by: interval)
    #expect(playback == original)
  }
}
