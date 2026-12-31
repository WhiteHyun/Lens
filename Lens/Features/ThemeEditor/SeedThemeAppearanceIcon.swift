import SwiftUI

enum SeedThemeAppearanceMotion {
  static let framesPerSecond = 60.0

  static func frameCount(for appearance: SeedThemeCore.ResolvedAppearance) -> Double {
    appearance == .light ? 60 : 90
  }

  static func sunRotation(frame: Double) -> Double {
    45 * min(max(frame / 59, 0), 1)
  }

  static func starScale(appearance: SeedThemeCore.ResolvedAppearance, index: Int, frame: Double) -> Double {
    let start: Double
    let base: Double
    if appearance == .automatic {
      start = [0.0, 10, 22][index]
      base = index == 0 ? 176.799 : 122.501
    } else {
      start = index == 0 ? 0 : 14
      base = 100
    }
    let times = [start, start + 27, start + 50, start + 68]
    let values = [base, base - 70, base + 5.866, base]
    guard frame > times[0] else { return base / 100 }
    for segment in 0 ..< 3 where frame < times[segment + 1] {
      let progress = (frame - times[segment]) / (times[segment + 1] - times[segment])
      let curve = curves[segment]
      return (values[segment] + (values[segment + 1] - values[segment]) * curve.value(at: progress)) / 100
    }
    return base / 100
  }

  private static let curves: [CubicTiming] = [
    .init(x1: 0.441, y1: 0, x2: 0.415, y2: 1.835),
    .init(x1: 0.23, y1: 0.258, x2: 0.667, y2: 1),
    .init(x1: 0.333, y1: 0, x2: 0.359, y2: 1),
  ]

  struct CubicTiming {
    let x1: Double
    let y1: Double
    let x2: Double
    let y2: Double

    func value(at progress: Double) -> Double {
      var lower = 0.0
      var upper = 1.0
      for _ in 0 ..< 24 {
        let t = (lower + upper) / 2
        if cubic(t, x1, x2) < progress {
          lower = t
        } else {
          upper = t
        }
      }
      return cubic((lower + upper) / 2, y1, y2)
    }

    private func cubic(_ t: Double, _ a: Double, _ b: Double) -> Double {
      3 * (1 - t) * (1 - t) * t * a + 3 * (1 - t) * t * t * b + t * t * t
    }
  }

  struct Playback {
    private var frameOffset = 0.0
    private var startedAt: TimeInterval?
    private var finalFrame: Double?

    var isRunning: Bool {
      startedAt != nil
    }

    func frame(at time: TimeInterval, frameCount: Double) -> Double {
      absoluteFrame(at: time).truncatingRemainder(dividingBy: frameCount)
    }

    mutating func play(at time: TimeInterval) {
      if startedAt == nil || finalFrame != nil {
        frameOffset = absoluteFrame(at: time)
        startedAt = time
      }
      finalFrame = nil
    }

    mutating func update(
      selected: Bool,
      allowsAnimation: Bool,
      appearance: SeedThemeCore.ResolvedAppearance,
      at time: TimeInterval,
    ) -> TimeInterval {
      if !allowsAnimation {
        pause(at: time)
      } else if selected {
        play(at: time)
      } else if appearance == .light {
        pause(at: time)
      } else {
        return finishCycle(at: time, frameCount: SeedThemeAppearanceMotion.frameCount(for: appearance))
      }
      return 0
    }

    mutating func pause(at time: TimeInterval) {
      frameOffset = absoluteFrame(at: time)
      startedAt = nil
      finalFrame = nil
    }

    mutating func finishCycle(at time: TimeInterval, frameCount: Double) -> TimeInterval {
      guard isRunning else { return 0 }
      let current = absoluteFrame(at: time)
      let end = (floor(current / frameCount) + 1) * frameCount
      finalFrame = end
      return (end - current) / framesPerSecond
    }

    private func absoluteFrame(at time: TimeInterval) -> Double {
      let elapsed = startedAt.map { max(0, time - $0) * framesPerSecond } ?? 0
      return min(frameOffset + elapsed, finalFrame ?? .infinity)
    }
  }
}

struct SeedThemeAppearanceIcon: View {
  let appearance: SeedThemeCore.ResolvedAppearance
  let isSelected: Bool
  let isPresented: Bool
  let color: Color
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var playback = SeedThemeAppearanceMotion.Playback()

  private struct PlaybackRequest: Equatable {
    let selected: Bool
    let allowsAnimation: Bool
  }

  var body: some View {
    TimelineView(.animation(minimumInterval: 1 / 60, paused: !playback.isRunning)) { timeline in
      let frame = playback.frame(
        at: timeline.date.timeIntervalSinceReferenceDate,
        frameCount: SeedThemeAppearanceMotion.frameCount(for: appearance),
      )
      Canvas { context, size in
        context.scaleBy(x: size.width / 500, y: size.height / 500)
        switch appearance {
        case .light: drawSun(context: context, frame: frame)
        case .dark: drawMoon(context: context, frame: frame)
        case .automatic: drawAutomatic(context: context, frame: frame)
        }
      }
    }
    .frame(width: 20, height: 20)
    .accessibilityHidden(true)
    .task(id: PlaybackRequest(selected: isSelected, allowsAnimation: isPresented && !reduceMotion)) {
      let now = Date.timeIntervalSinceReferenceDate
      let remaining = playback.update(
        selected: isSelected,
        allowsAnimation: isPresented && !reduceMotion,
        appearance: appearance,
        at: now,
      )
      guard remaining > 0 else { return }
      do {
        try await Task.sleep(for: .seconds(remaining))
        playback.pause(at: now + remaining)
      } catch {
      }
    }
    .onDisappear { playback.pause(at: Date.timeIntervalSinceReferenceDate) }
  }

  private func drawSun(context: GraphicsContext, frame: Double) {
    context.fill(Path(ellipseIn: CGRect(x: 148, y: 148, width: 203, height: 203)), with: .color(color))
    var rays = context
    rays.translateBy(x: 249.5, y: 249.5)
    rays.rotate(by: .degrees(SeedThemeAppearanceMotion.sunRotation(frame: frame)))
    for _ in 0 ..< 8 {
      let rect = CGRect(x: -22.71, y: -174.063 - 40.437, width: 45.42, height: 80.874)
      rays.fill(Path(roundedRect: rect, cornerRadius: 22.71), with: .color(color))
      rays.rotate(by: .degrees(45))
    }
  }

  private func drawMoon(context: GraphicsContext, frame: Double) {
    let outline = Path(ellipseIn: CGRect(x: 46, y: 118, width: 346, height: 348))
    var moon = outline
    moon.addEllipse(in: CGRect(x: 168, y: 70, width: 280, height: 280))
    var crescent = context
    crescent.clip(to: outline)
    crescent.fill(moon, with: .color(color), style: FillStyle(eoFill: true))
    drawStar(context: context, center: CGPoint(x: 377.5, y: 188.5), size: 151, index: 0, frame: frame)
    drawStar(context: context, center: CGPoint(x: 285, y: 82), size: 96, index: 1, frame: frame)
  }

  private func drawAutomatic(context: GraphicsContext, frame: Double) {
    drawStar(context: context, center: CGPoint(x: 185.5, y: 342.5), size: 151, index: 0, frame: frame)
    drawStar(context: context, center: CGPoint(x: 344.5, y: 188.5), size: 151, index: 1, frame: frame)
    drawStar(context: context, center: CGPoint(x: 212, y: 82), size: 96, index: 2, frame: frame)
  }

  private func drawStar(context: GraphicsContext, center: CGPoint, size: Double, index: Int, frame: Double) {
    let scale = SeedThemeAppearanceMotion.starScale(appearance: appearance, index: index, frame: frame)
    var star = context
    star.translateBy(x: center.x, y: center.y)
    star.scaleBy(x: size * scale, y: size * scale)
    star.translateBy(x: -0.5, y: -0.5)
    var path = Path()
    path.move(to: CGPoint(x: 0, y: 0.5))
    for quarter in 0 ..< 4 {
      let transform = CGAffineTransform(translationX: 0.5, y: 0.5)
        .rotated(by: Double(quarter) * .pi / 2).translatedBy(x: -0.5, y: -0.5)
      func point(_ x: Double, _ y: Double) -> CGPoint {
        CGPoint(x: x, y: y).applying(transform)
      }
      path.addCurve(to: point(0.05, 0.444), control1: point(0, 0.47), control2: point(0.025, 0.447))
      path.addCurve(to: point(0.444, 0.053), control1: point(0.393, 0.397), control2: point(0.403, 0.387))
      path.addCurve(to: point(0.5, 0), control1: point(0.448, 0.025), control2: point(0.47, 0))
    }
    path.closeSubpath()
    star.fill(path, with: .color(color))
  }
}
