import Foundation

public nonisolated enum IntroTimeline {
  public static let sellIntroTime = 3.3
  public static let expansionTime = 3.75
  public static let expansionDuration = 1.0
  public static let completionTime = 9.8
  static let restTime = 13.0
  public static let headlineTime = 7.3
  public static let buttonTime = 8.9
  public static let orbLoopDuration = 6.0
  public static let backgroundLoopDuration = 8.0
  public static let logoResponse = 1.25
  public static let logoDamping = 0.9

  struct Frame: Equatable {
    var elapsed: Double
    var backgroundOpacity: Double
    var orbOpacity: Double
    var orbScale: Double
    var orbRotation: Double
    var blobScale: Double
    var maskRadius: Double
    var logoOpacity: Double
    var logoScale: Double
    var logoBlur: Double
    var logoOffset: Double
    var headlineProgress: Double
    var buttonProgress: Double
    var isReady: Bool
    var isSurfaceRevealed: Bool
  }

  static func frame(at elapsed: TimeInterval, reduceMotion: Bool = false, clockwise: Bool = true) -> Frame {
    let time = elapsed.isFinite ? max(0, elapsed) : 0
    if reduceMotion {
      return Frame(
        elapsed: 0,
        backgroundOpacity: 1,
        orbOpacity: 0,
        orbScale: 8,
        orbRotation: 0,
        blobScale: 30,
        maskRadius: 2000,
        logoOpacity: 0,
        logoScale: 1,
        logoBlur: 0,
        logoOffset: 0,
        headlineProgress: 1,
        buttonProgress: 1,
        isReady: true,
        isSurfaceRevealed: true,
      )
    }
    let emergence = easeOut(time)
    let expansion = easeInOut((time - expansionTime) / expansionDuration)
    let logoEntrance = spring(time - sellIntroTime - 1, response: logoResponse, damping: logoDamping)
    let logoDrift = clamp((time - sellIntroTime - 2) / 1.25)
    let logoExit = spring(time - sellIntroTime - 3.15, response: logoResponse, damping: logoDamping)
    let headline = clamp((time - headlineTime) / 1.6)
    let button = spring(time - buttonTime, response: logoResponse, damping: logoDamping)
    return Frame(
      elapsed: time,
      backgroundOpacity: easeInOut((time - 3.7) / 0.75),
      orbOpacity: emergence * (1 - expansion),
      orbScale: 1 + 7 * expansion,
      orbRotation: (clockwise ? 360 : -360) * clamp(time / orbLoopDuration),
      blobScale: 1.2 * emergence + 28.8 * expansion,
      maskRadius: 160 * emergence + 1840 * expansion,
      logoOpacity: clamp(logoEntrance - 2 * logoExit),
      logoScale: 0.5 + 0.5 * logoEntrance - 0.5 * logoExit,
      logoBlur: 25 - 24 * clamp(logoEntrance) + 24 * clamp(logoExit),
      logoOffset: 250 * (1 - logoEntrance) - 20 * logoDrift - 330 * logoExit,
      headlineProgress: headline,
      buttonProgress: clamp(button),
      isReady: time >= buttonTime,
      isSurfaceRevealed: time >= expansionTime,
    )
  }

  public static func characterProgress(index: Int, isPeriod: Bool, elapsed: Double, reduceMotion: Bool = false) -> Double {
    guard !reduceMotion else { return 1 }
    let delay = isPeriod ? 0.65 : Double(max(0, index)) * 0.03
    let time = elapsed.isFinite ? max(0, elapsed) : 0
    return clamp(spring(time - headlineTime - delay, response: logoResponse, damping: logoDamping))
  }

  private static func clamp(_ value: Double) -> Double {
    min(1, max(0, value))
  }

  private static func easeOut(_ progress: Double) -> Double {
    cubicBezier(progress, first: (0, 0), second: (0.58, 1))
  }

  private static func easeInOut(_ progress: Double) -> Double {
    cubicBezier(progress, first: (0.42, 0), second: (0.58, 1))
  }

  private static func cubicBezier(
    _ progress: Double,
    first: (Double, Double),
    second: (Double, Double),
  ) -> Double {
    let target = clamp(progress)
    guard target > 0, target < 1 else { return target }
    func coordinate(_ t: Double, _ a: Double, _ b: Double) -> Double {
      3 * (1 - t) * (1 - t) * t * a + 3 * (1 - t) * t * t * b + t * t * t
    }
    var low = 0.0
    var high = 1.0
    for _ in 0 ..< 24 {
      let middle = (low + high) * 0.5
      if coordinate(middle, first.0, second.0) < target {
        low = middle
      } else {
        high = middle
      }
    }
    return coordinate((low + high) * 0.5, first.1, second.1)
  }

  private static func spring(_ time: Double, response: Double, damping: Double) -> Double {
    guard time > 0 else { return 0 }
    guard time < 10 else { return 1 }
    let frequency = 2 * Double.pi / response
    let damped = frequency * sqrt(1 - damping * damping)
    return 1 - exp(-damping * frequency * time)
      * (cos(damped * time) + damping * frequency / damped * sin(damped * time))
  }
}
