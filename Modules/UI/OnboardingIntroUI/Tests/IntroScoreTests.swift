import AVFoundation
import Foundation
import Testing
@testable import OnboardingIntroUI

@MainActor
struct IntroScoreTests {
  @Test(.enabled(if: ProcessInfo.processInfo.environment["LENS_INTRO_AUDIO_SMOKE"] == "1"))
  func `real audio player starts and fades out cleanly`() async throws {
    let score = IntroScore()
    defer { score.stop() }
    score.start()
    let startDeadline = ContinuousClock.now.advanced(by: .seconds(5))
    while score.playbackState == .preparing, ContinuousClock.now < startDeadline {
      try await Task.sleep(for: .milliseconds(10))
    }
    try #require(score.playbackState == .playing, "Real audio startup: \(score.playbackError ?? "timed out")")
    #expect(score.isPlaying)

    score.fadeOut(over: 0.05)
    let stopDeadline = ContinuousClock.now.advanced(by: .milliseconds(500))
    while score.playbackState == .fadingOut, ContinuousClock.now < stopDeadline {
      try await Task.sleep(for: .milliseconds(10))
    }
    #expect(score.playbackState == .idle)
    #expect(!score.isPlaying)
  }

  @Test
  func `rendered cue decodes with measured duration stereo and silent endpoints`() throws {
    let data = IntroAudioSynthesis.makeWAV(sampleRate: 8000)
    let player = try AVAudioPlayer(data: data, fileTypeHint: AVFileType.wav.rawValue)
    #expect(abs(player.duration - 21.336) < 0.001)
    #expect(player.numberOfChannels == 2)
    #expect(data.prefix(4) == Data("RIFF".utf8))
    #expect(data[44 ..< 48].allSatisfy { $0 == 0 })
    #expect(data.suffix(4).allSatisfy { $0 == 0 })
    #expect(data.count == 44 + 170_688 * 4)
  }

  @Test
  func `cue has a slow swell a sustained body and a quiet tail`() {
    #expect(IntroAudioSynthesis.envelope(at: 1) < IntroAudioSynthesis.envelope(at: 4))
    #expect(IntroAudioSynthesis.envelope(at: 4) < IntroAudioSynthesis.envelope(at: 6))
    #expect(IntroAudioSynthesis.envelope(at: 14) > 0.7)
    #expect(IntroAudioSynthesis.envelope(at: 18) < 0.11)
    #expect(IntroAudioSynthesis.envelope(at: 20) < 0.002)
    #expect(IntroAudioSynthesis.envelope(at: -.infinity) == 0)
    #expect(IntroAudioSynthesis.envelope(at: .nan) == 0)
    #expect(IntroAudioSynthesis.envelope(at: 30) == 0)
  }

  @Test
  func `natural completion clears playback without requiring a view transition`() async throws {
    let player = TestPlayer()
    let clock = TestClock()
    let score = IntroScore(preparePlayer: { player }, sleep: clock.sleep)
    await startAndWait(score)
    await settleTasks()
    #expect(score.isPlaying)
    #expect(player.volume == IntroScore.defaultVolume)
    #expect(clock.durations == [21.336])
    try clock.release(0)
    await settleTasks()
    #expect(score.playbackState == .idle)
    #expect(!score.isPlaying)
    #expect(player.stopCount == 1)
  }

  @Test
  func `replay ignores old natural completion and old fade completion`() async throws {
    let first = TestPlayer()
    let second = TestPlayer()
    var players = [first, second]
    let clock = TestClock()
    let score = IntroScore(preparePlayer: { players.removeFirst() }, sleep: clock.sleep)
    await startAndWait(score)
    await settleTasks()
    score.fadeOut(over: 0.8)
    await settleTasks()
    #expect(score.playbackState == .fadingOut)
    #expect(first.fades.last?.duration == 0.8)
    await startAndWait(score)
    await settleTasks()
    #expect(first.stopCount == 1)
    try clock.release(0)
    try clock.release(1)
    await settleTasks()
    #expect(score.isPlaying)
    #expect(second.stopCount == 0)
    try clock.release(2)
    await settleTasks()
    #expect(score.playbackState == .idle)
    #expect(second.stopCount == 1)
  }

  @Test
  func `stop during preparation prevents late playback`() async throws {
    let player = TestPlayer()
    var preparation: CheckedContinuation<any IntroAudioPlayback, Never>?
    let score = IntroScore(preparePlayer: {
      await withCheckedContinuation { preparation = $0 }
    })
    score.start()
    await settleTasks()
    #expect(score.playbackState == .preparing)
    score.stop()
    let continuation = try #require(preparation)
    continuation.resume(returning: player)
    await settleTasks()
    #expect(score.playbackState == .idle)
    #expect(player.playCount == 0)
  }

  @Test
  func `repeated appearance and fade requests do not layer or restart the cue`() async throws {
    let player = TestPlayer()
    let clock = TestClock()
    var prepareCount = 0
    let score = IntroScore(preparePlayer: {
      prepareCount += 1
      return player
    }, sleep: clock.sleep)
    score.fadeIn(over: 0.5, to: 0.4)
    score.fadeIn(over: 0.5, to: 0.4)
    await settleTasks()
    score.fadeIn(over: 0.5, to: 0.4)
    #expect(prepareCount == 1)
    #expect(player.playCount == 1)
    score.fadeOut(over: 0.5)
    score.fadeOut(over: 4)
    await settleTasks()
    #expect(clock.durations == [21.336, 0.5])
    #expect(player.fades.map(\.duration) == [0.5, 0.5])
    score.stop()
    try clock.release(0)
    try clock.release(1)
  }

  @Test
  func `audio failure is reported while allowing a later retry`() async {
    let player = TestPlayer()
    player.canPlay = false
    let clock = TestClock()
    let score = IntroScore(preparePlayer: { player }, sleep: clock.sleep)
    var states = [IntroScore.PlaybackState]()
    score.onPlaybackStateChange = { states.append($0) }
    score.start()
    await settleTasks()
    #expect(score.playbackState == .failed)
    #expect(score.playbackError != nil)
    #expect(states == [.preparing, .failed])
    player.canPlay = true
    await startAndWait(score)
    await settleTasks()
    #expect(score.playbackError == nil)
    #expect(score.isPlaying)
    score.fadeOut(over: 0)
    #expect(score.playbackState == .idle)
    clock.releaseAll()
  }

  private func startAndWait(_ score: IntroScore) async {
    await withCheckedContinuation { continuation in
      score.onPlaybackStateChange = { state in
        if state == .playing || state == .failed {
          score.onPlaybackStateChange = nil
          continuation.resume()
        }
      }
      score.start()
    }
  }

  private func settleTasks() async {
    for _ in 0 ..< 20 {
      await Task.yield()
    }
  }
}

@MainActor
private final class TestPlayer: IntroAudioPlayback {
  let duration: TimeInterval = 21.336
  var volume: Float = 0
  var isPlaying = false
  var canPlay = true
  var playCount = 0
  var stopCount = 0
  var fades: [(volume: Float, duration: TimeInterval)] = []

  func play() -> Bool {
    playCount += 1
    isPlaying = canPlay
    return canPlay
  }

  func stop() {
    stopCount += 1
    isPlaying = false
  }

  func setVolume(_ volume: Float, fadeDuration: TimeInterval) {
    fades.append((volume, fadeDuration))
    self.volume = volume
  }
}

@MainActor
private final class TestClock {
  var durations: [TimeInterval] = []
  private var waits: [CheckedContinuation<Void, any Error>?] = []

  func sleep(_ duration: TimeInterval) async throws {
    durations.append(duration)
    try await withCheckedThrowingContinuation { waits.append($0) }
  }

  func release(_ index: Int) throws {
    #expect(waits.indices.contains(index))
    let continuation = try #require(waits.indices.contains(index) ? waits[index] : nil)
    waits[index] = nil
    continuation.resume()
  }

  func releaseAll() {
    for index in waits.indices {
      waits[index]?.resume()
      waits[index] = nil
    }
  }
}
