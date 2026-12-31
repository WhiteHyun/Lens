import SwiftUI

struct ToastSuccessGlyph: View {
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.colorScheme) private var scheme
  @State private var angles: [Double] = ToastGlyphMotion.jitteredAngles()
  @State private var isShown: Bool = false

  var body: some View {
    KeyframeAnimator(initialValue: ToastGlyphFrame(), trigger: isShown) { frame in
      drawing(reduceMotion ? .settled : frame)
    } keyframes: { _ in
      ToastGlyphMotion.keyframes(particlePeak: particlePeak)
    }
    .frame(width: ToastGlyphMotion.size, height: ToastGlyphMotion.size)
    .accessibilityHidden(true)
    .onAppear { isShown = true }
  }

  private func drawing(_ frame: ToastGlyphFrame) -> some View {
    ZStack {
      Circle()
        .fill(ink.opacity(ToastStyle.inkOpacity))
        .mask {
          Rectangle()
            .overlay {
              ToastCheckShape()
                .trim(from: 0, to: frame.check)
                .stroke(style: StrokeStyle(lineWidth: ToastGlyphMotion.checkWidth, lineCap: .round, lineJoin: .round))
                .blendMode(.destinationOut)
            }
            .compositingGroup()
        }
        .scaleEffect(frame.circleScale)
      ToastBurstShape(distance: frame.particleDistance, length: frame.particleLength, angles: angles)
        .fill(ink)
        .opacity(frame.particleOpacity)
    }
  }

  private var ink: Color {
    scheme == .dark ? .white : .black
  }

  private var particlePeak: Double {
    scheme == .dark ? ToastGlyphMotion.particlePeakDark : ToastGlyphMotion.particlePeakLight
  }
}

nonisolated struct ToastGlyphFrame: Equatable {
  var circleScale: Double = 0
  var particleDistance: Double = ToastGlyphMotion.particleStart
  var particleLength: Double = ToastGlyphMotion.particleLength
  var particleOpacity: Double = 0
  var check: Double = 0

  static let settled: ToastGlyphFrame = .init(
    circleScale: 1,
    particleDistance: ToastGlyphMotion.particleEnd,
    particleLength: ToastGlyphMotion.particleEndLength,
    particleOpacity: 0,
    check: 1,
  )
}

nonisolated enum ToastGlyphMotion {
  static let size: CGFloat = 15
  static let checkPoints: [CGPoint] = [.init(x: 4, y: 7.5), .init(x: 6.5, y: 10), .init(x: 10.5, y: 5)]
  static let checkWidth: CGFloat = 1.5

  static let start: TimeInterval = 0.16
  static let circleSpring: Spring = .init(response: 0.36, dampingRatio: 0.42)

  static let burstDelay: TimeInterval = 0.175
  static let burstDuration: TimeInterval = 0.3
  static let particleRise: Double = 0.08
  static let particleAngles: [Double] = [-155, -95, -35, 40, 110, 170, 5]
  static let angleJitter: Double = 2
  static let particleWidth: CGFloat = 1
  static let particleLength: Double = 2.5
  static let particleEndLength: Double = 1
  static let particleStart: Double = 8
  static let particleEnd: Double = 14
  static let particlePeakLight: Double = 0.95
  static let particlePeakDark: Double = 0.8
  static let particleTravelCurve: UnitCurve = .bezier(
    startControlPoint: .init(x: 0.16, y: 0.5),
    endControlPoint: .init(x: 0.35, y: 1),
  )
  static let particleFadeCurve: UnitCurve = .bezier(
    startControlPoint: .init(x: 0.4, y: 0),
    endControlPoint: .init(x: 0.7, y: 1),
  )

  static let checkDelay: TimeInterval = 0.27
  static let checkDuration: TimeInterval = 0.25

  static func jitteredAngles() -> [Double] {
    particleAngles.map { $0 + .random(in: -angleJitter ... angleJitter) }
  }

  @KeyframesBuilder<ToastGlyphFrame>
  static func keyframes(particlePeak: Double) -> some Keyframes<ToastGlyphFrame> {
    let burstStart = start + burstDelay
    let rise = burstDuration * particleRise
    let fall = burstDuration - rise
    KeyframeTrack(\.circleScale) {
      LinearKeyframe(0, duration: start)
      SpringKeyframe(1, spring: circleSpring)
    }
    KeyframeTrack(\.particleDistance) {
      LinearKeyframe(particleStart, duration: burstStart)
      LinearKeyframe(particleEnd, duration: burstDuration, timingCurve: particleTravelCurve)
    }
    KeyframeTrack(\.particleLength) {
      LinearKeyframe(particleLength, duration: burstStart + rise)
      LinearKeyframe(particleEndLength, duration: fall, timingCurve: particleFadeCurve)
    }
    KeyframeTrack(\.particleOpacity) {
      LinearKeyframe(0, duration: burstStart)
      LinearKeyframe(particlePeak, duration: rise, timingCurve: .easeOut)
      LinearKeyframe(0, duration: fall, timingCurve: particleFadeCurve)
    }
    KeyframeTrack(\.check) {
      LinearKeyframe(0, duration: start + checkDelay)
      LinearKeyframe(1, duration: checkDuration, timingCurve: .easeInOut)
    }
  }
}

nonisolated struct ToastCheckShape: Shape {
  func path(in rect: CGRect) -> Path {
    let unit = rect.width / ToastGlyphMotion.size
    var path = Path()
    path.addLines(
      ToastGlyphMotion.checkPoints.map { CGPoint(x: rect.minX + $0.x * unit, y: rect.minY + $0.y * unit) }
    )
    return path
  }
}

nonisolated struct ToastBurstShape: Shape {
  var distance: Double
  var length: Double
  var angles: [Double]

  func path(in rect: CGRect) -> Path {
    let outerEnd = distance + ToastGlyphMotion.particleLength / 2
    let width = ToastGlyphMotion.particleWidth
    let bar = CGRect(x: outerEnd - length, y: -width / 2, width: length, height: width)
    let corner = CGSize(width: width / 2, height: width / 2)
    var path = Path()
    for angle in angles {
      let transform = CGAffineTransform(translationX: rect.midX, y: rect.midY).rotated(by: angle * .pi / 180)
      path.addRoundedRect(in: bar, cornerSize: corner, transform: transform)
    }
    return path
  }
}
