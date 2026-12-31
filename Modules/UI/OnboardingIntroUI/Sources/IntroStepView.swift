import DesignTokens
import MotionUI
import SwiftUI
import TooltipUI

public struct IntroStepView: View {
  public init(
    chrome: @escaping (Bool) -> Void = { _ in },
    dim: @escaping (Bool) -> Void = { _ in },
    onContinue: @escaping () -> Void,
  ) {
    self.chrome = chrome
    self.dim = dim
    self.onContinue = onContinue
  }

  var chrome: (Bool) -> Void = { _ in }
  var dim: (Bool) -> Void = { _ in }
  let onContinue: () -> Void

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.ambientMotion) private var ambientMotion
  @State private var score: IntroScore = .init()
  @State private var clock: IntroClock = .init()
  @State private var isComplete = false
  @State private var isAtRest = false
  @State private var isContinuing = false
  @State private var reducedMotionLatched = false
  @State private var clockwise: Bool = .random()

  private var presentsReducedMotion: Bool {
    reduceMotion || reducedMotionLatched || Self.fixtureReduceMotion
  }

  private var isStill: Bool {
    presentsReducedMotion || Self.fixtureTime != nil || clock.isResting
  }

  private var frame: IntroTimeline.Frame {
    IntroTimeline.frame(at: elapsed, reduceMotion: presentsReducedMotion, clockwise: clockwise)
  }

  public var body: some View {
    ZStack {
      TimelineView(.animation(minimumInterval: isAtRest ? 1.0 / 30 : 1.0 / 60, paused: isStill)) { _ in
        IntroMaterialView(frame: frame)
      }
      TimelineView(.animation(minimumInterval: 1.0 / 60, paused: isStill || isAtRest)) { _ in
        choreography(frame: frame)
      }
    }
    .onChange(of: isComplete && !ambientMotion.isRunning) { _, rests in clock.setResting(rests, at: .now) }
    .task { await begin() }
    .onChange(of: reduceMotion) { _, reduced in
      guard reduced else { return }
      reducedMotionLatched = true
      score.onPlaybackStateChange = nil
      score.stop()
      dim(false)
      chrome(true)
    }
    .onDisappear {
      score.onPlaybackStateChange = nil
      if !isContinuing {
        score.stop()
      }
      dim(false)
    }
  }

  private func choreography(frame: IntroTimeline.Frame) -> some View {
    content(frame: frame)
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier(frame.isReady ? "welcome-intro-ready" : "welcome-intro-playing")
      .onChange(of: frame.isSurfaceRevealed, initial: true) { _, revealed in
        chrome(revealed)
      }
      .onChange(of: frame.elapsed >= IntroTimeline.expansionTime + IntroTimeline.expansionDuration) { _, complete in
        if complete {
          dim(false)
        }
      }
      .onChange(of: frame.elapsed >= IntroTimeline.completionTime) { _, complete in
        isComplete = complete
      }
      .onChange(of: frame.elapsed >= IntroTimeline.restTime) { _, rests in
        isAtRest = rests
      }
  }

  private var elapsed: TimeInterval {
    if let fixtureTime = Self.fixtureTime {
      return fixtureTime
    }
    return clock.elapsed(at: .now)
  }

  private func begin() async {
    guard !presentsReducedMotion else {
      reducedMotionLatched = true
      chrome(true)
      dim(false)
      return
    }
    guard Self.fixtureTime == nil else {
      chrome(IntroTimeline.frame(at: elapsed).isSurfaceRevealed)
      dim(false)
      return
    }
    score.onPlaybackStateChange = { state in
      if state == .playing || state == .failed {
        startClockIfNeeded()
      }
    }
    score.start()
    do { try await Task.sleep(for: .seconds(3)) } catch { return }
    guard !Task.isCancelled else { return }
    if !clock.hasStarted, score.playbackState == .preparing {
      score.onPlaybackStateChange = nil
      score.stop()
    }
    startClockIfNeeded()
  }

  private func startClockIfNeeded() {
    guard !clock.hasStarted, !presentsReducedMotion else { return }
    clock.start(at: .now)
    dim(true)
  }

  private func content(frame: IntroTimeline.Frame) -> some View {
    ZStack {
      LensMark()
        .frame(width: 120, height: 120)
        .foregroundStyle(.white)
        .opacity(frame.logoOpacity)
        .blur(radius: frame.logoBlur)
        .scaleEffect(frame.logoScale)
        .offset(y: frame.logoOffset)
        .accessibilityHidden(true)

      VStack(spacing: 22) {
        VStack(spacing: 5) {
          headline(String(localized: "Meet your traffic,"), frame: frame)
          headline(String(localized: "for the first time."), frame: frame)
        }
        Button {
          guard frame.isReady, !isContinuing else { return }
          isContinuing = true
          score.fadeOut(over: 0.75)
          onContinue()
        } label: {
          Image(systemName: "arrow.right")
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(Color(appHex: "#3D52D6") ?? .blue)
            .frame(width: 54, height: 30)
            .background(
              Color(appHex: "#EBEDF3") ?? .white,
              in: RoundedRectangle(cornerRadius: 9, style: .continuous),
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .opacity(frame.buttonProgress)
        .blur(radius: 30 * (1 - frame.buttonProgress))
        .offset(y: 125 * (1 - frame.buttonProgress))
        .disabled(!frame.isReady || frame.buttonProgress <= 0.01 || isContinuing)
        .allowsHitTesting(frame.isReady && frame.buttonProgress > 0.01 && !isContinuing)
        .accessibilityLabel("Continue")
        .accessibilityIdentifier("welcome-intro-continue")
        .lensTooltip("Continue")
      }
    }
  }

  private func headline(_ text: String, frame: IntroTimeline.Frame) -> some View {
    let characters = Array(text)
    let font = NSFont.systemFont(ofSize: 65, weight: .bold)
    let travel = ceil(font.ascender - font.descender + font.leading) + 75
    return HStack(spacing: -3) {
      ForEach(characters.indices, id: \.self) { index in
        let amount = IntroTimeline.characterProgress(
          index: index,
          isPeriod: characters[index] == ".",
          elapsed: frame.elapsed,
          reduceMotion: presentsReducedMotion,
        )
        Text(String(characters[index]))
          .opacity(amount)
          .blur(radius: 30 * (1 - amount))
          .offset(y: travel * (1 - amount))
      }
    }
    .font(.system(size: 65, weight: .bold))
    .foregroundStyle(.white)
    .fixedSize()
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(text)
    .accessibilityHidden(frame.headlineProgress == 0)
  }

  private static var fixtureTime: TimeInterval? {
    #if DEBUG
    guard
      let value = ProcessInfo.processInfo.environment["LENS_INTRO_FRAME_TIME"],
      let time = Double(value), time.isFinite, time >= 0
    else { return nil }
    return time
    #else
    return nil
    #endif
  }

  private static var fixtureReduceMotion: Bool {
    #if DEBUG
    ProcessInfo.processInfo.environment["LENS_INTRO_REDUCE_MOTION"] == "1"
    #else
    false
    #endif
  }
}
