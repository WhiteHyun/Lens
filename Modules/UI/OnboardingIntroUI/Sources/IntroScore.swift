import AVFoundation
import Foundation

@MainActor
protocol IntroAudioPlayback: AnyObject {
  var duration: TimeInterval { get }
  var volume: Float { get set }
  var isPlaying: Bool { get }
  func play() -> Bool
  func stop()
  func setVolume(_ volume: Float, fadeDuration: TimeInterval)
}

extension AVAudioPlayer: IntroAudioPlayback {
}

@MainActor
public final class IntroScore {
  public static let defaultVolume: Float = 0.417

  enum PlaybackState: Equatable {
    case idle
    case preparing
    case playing
    case fadingOut
    case failed
  }

  typealias PreparePlayer = @MainActor () async throws -> any IntroAudioPlayback
  typealias Sleep = @MainActor (TimeInterval) async throws -> Void

  private(set) var playbackState: PlaybackState = .idle {
    didSet {
      if playbackState != oldValue {
        onPlaybackStateChange?(playbackState)
      }
    }
  }

  private(set) var playbackError: String?
  var onPlaybackStateChange: ((PlaybackState) -> Void)?
  var isPlaying: Bool {
    player?.isPlaying == true
  }

  private let preparePlayer: PreparePlayer
  private let sleep: Sleep
  private var player: (any IntroAudioPlayback)?
  private var preparationTask: Task<Void, Never>?
  private var stopTask: Task<Void, Never>?
  private var generation: UInt = 0

  init(
    preparePlayer: @escaping PreparePlayer = IntroScore.prepareDefaultPlayer,
    sleep: @escaping Sleep = { try await Task.sleep(for: .seconds($0)) },
  ) {
    self.preparePlayer = preparePlayer
    self.sleep = sleep
  }

  func start(volume: Float = defaultVolume) {
    begin(fadeDuration: 0, volume: volume)
  }

  func fadeIn(over duration: TimeInterval, to volume: Float) {
    guard playbackState != .playing, playbackState != .preparing else { return }
    begin(fadeDuration: validDuration(duration), volume: volume)
  }

  func fadeOut(over duration: TimeInterval) {
    guard let player else {
      stop()
      return
    }
    guard playbackState != .fadingOut else { return }
    let duration = validDuration(duration)
    guard duration > 0 else {
      stop()
      return
    }
    player.setVolume(0, fadeDuration: duration)
    playbackState = .fadingOut
    scheduleStop(after: duration, generation: generation)
  }

  func stop() {
    generation &+= 1
    preparationTask?.cancel()
    preparationTask = nil
    stopTask?.cancel()
    stopTask = nil
    player?.stop()
    player = nil
    playbackState = .idle
  }

  private func begin(fadeDuration: TimeInterval, volume: Float) {
    stop()
    playbackError = nil
    playbackState = .preparing
    let generation = generation
    let volume = volume.isFinite ? min(1, max(0, volume)) : 0
    preparationTask = Task { [weak self] in
      guard let self else { return }
      do {
        let player = try await preparePlayer()
        guard !Task.isCancelled, self.generation == generation else { return }
        self.player = player
        player.volume = fadeDuration > 0 ? 0 : volume
        guard player.play() else {
          player.stop()
          self.player = nil
          playbackError = "The intro audio player could not start."
          playbackState = .failed
          return
        }
        if fadeDuration > 0 {
          player.setVolume(volume, fadeDuration: fadeDuration)
        }
        preparationTask = nil
        playbackState = .playing
        scheduleStop(after: player.duration, generation: generation)
      } catch {
        guard !Task.isCancelled, self.generation == generation else { return }
        preparationTask = nil
        playbackError = error.localizedDescription
        playbackState = .failed
      }
    }
  }

  private func scheduleStop(after duration: TimeInterval, generation: UInt) {
    stopTask?.cancel()
    stopTask = Task { [self] in
      do {
        try await sleep(validDuration(duration))
        guard !Task.isCancelled, self.generation == generation else { return }
        stop()
      } catch {
      }
    }
  }

  private func validDuration(_ duration: TimeInterval) -> TimeInterval {
    duration.isFinite ? max(0, duration) : 0
  }

  private static func prepareDefaultPlayer() async throws -> any IntroAudioPlayback {
    let data = await IntroAudioSynthesis.preparedWAV.value
    let player = try AVAudioPlayer(data: data, fileTypeHint: AVFileType.wav.rawValue)
    player.prepareToPlay()
    return player
  }
}
