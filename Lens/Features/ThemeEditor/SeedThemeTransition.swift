import Foundation
import SwiftUI

struct SeedThemeNoiseDialRotation {
  private(set) var degrees: Double
  private var previousNoise: Double

  init(noise: Double) {
    degrees = noise * 360
    previousNoise = noise
  }

  mutating func update(noise: Double) {
    var delta = (noise - previousNoise) * 360
    if delta > 180 {
      delta -= 360
    } else if delta < -180 {
      delta += 360
    }
    degrees += delta
    previousNoise = noise
  }
}

enum SeedThemeTransition {
  struct Spring: Equatable, Sendable {
    let response: Double
    let dampingFraction: Double
    let blendDuration: Double

    var animation: Animation {
      .spring(response: response, dampingFraction: dampingFraction, blendDuration: blendDuration)
    }
  }

  static let knobPositionSpring: Spring = .init(response: 0.28, dampingFraction: 0.63, blendDuration: 0)

  static func knobPosition(isDragging: Bool) -> Animation? {
    isDragging ? nil : knobPositionSpring.animation
  }

  static let presetPageSpring: Spring = .init(response: 0.35, dampingFraction: 0.9, blendDuration: 0)
  static var presetPage: Animation {
    presetPageSpring.animation
  }

  static let buttonPressSpring: Spring = .init(response: 0.3, dampingFraction: 0.5, blendDuration: 0)
  static var buttonPress: Animation {
    buttonPressSpring.animation
  }

  static let controlEmphasisSpring: Spring = .init(response: 0.25, dampingFraction: 0.9, blendDuration: 0)
  static var controlEmphasis: Animation {
    controlEmphasisSpring.animation
  }

  static let buttonHoverDuration = 0.1
  static var buttonHover: Animation {
    .easeOut(duration: buttonHoverDuration)
  }

  static var colorPillHover: Animation {
    knobPositionSpring.animation
  }

  static func colorPillScale(isPressed: Bool, isHovered: Bool) -> Double {
    isPressed ? 0.9 : (isHovered ? 1.075 : 1)
  }

  static func buttonPressScale(isPressed: Bool) -> Double {
    isPressed ? 0.9 : 1
  }

  static func buttonHoverIsActive(isHovered: Bool, hoverStyleEnabled: Bool, isEnabled: Bool) -> Bool {
    isHovered && hoverStyleEnabled && isEnabled
  }

  static func buttonHoverScale(isActive: Bool) -> Double {
    isActive ? 1.05 : 1
  }

  struct ControlEmphasis: Equatable {
    let scale: Double
    let shadowRadius: Double
    let shadowY: Double
  }

  static func controlEmphasis(isEmphasized: Bool) -> ControlEmphasis {
    ControlEmphasis(
      scale: isEmphasized ? 1.1 : 1,
      shadowRadius: isEmphasized ? 3 : 1.5,
      shadowY: isEmphasized ? 4 : 2,
    )
  }

  static let colorPresenceDuration = 0.1
  static var colorPresence: Animation {
    .easeInOut(duration: colorPresenceDuration)
  }

  static let noiseIndicatorSpeed = 3.0
  static var noiseDialIndicator: Animation {
    .default.speed(noiseIndicatorSpeed)
  }

  static func noiseIndicatorValue(noiseFactor: Double) -> Double {
    1 - noiseFactor
  }

  enum Curve: Equatable, Sendable {
    case linear
    case easeInOut

    func progress(at fraction: Double) -> Double {
      guard fraction.isFinite else { return 1 }
      let x = min(max(fraction, 0), 1)
      guard self == .easeInOut, x > 0, x < 1 else { return x }

      var lower = 0.0
      var upper = 1.0
      for _ in 0 ..< 48 {
        let t = (lower + upper) / 2
        let oneMinusT = 1 - t
        let sampleX = 3 * oneMinusT * oneMinusT * t * 0.42
          + 3 * oneMinusT * t * t * 0.58 + t * t * t
        if sampleX < x {
          lower = t
        } else {
          upper = t
        }
      }
      let t = (lower + upper) / 2
      return 3 * (1 - t) * t * t + t * t * t
    }
  }

  struct Sample: Equatable, Sendable {
    let progress: Double
    let isActive: Bool
  }

  struct Timeline: Equatable, Sendable {
    let startedAt: TimeInterval
    let duration: TimeInterval
    let curve: Curve

    init(startedAt: TimeInterval, duration: TimeInterval, curve: Curve) {
      self.startedAt = startedAt
      self.duration = duration
      self.curve = curve
    }

    func sample(at time: TimeInterval) -> Sample {
      guard startedAt.isFinite, duration.isFinite, duration > 0, time.isFinite else {
        return Sample(progress: 1, isActive: false)
      }
      let elapsed = time - startedAt
      guard elapsed < duration else { return Sample(progress: 1, isActive: false) }
      guard elapsed > 0 else { return Sample(progress: 0, isActive: true) }
      return Sample(progress: curve.progress(at: elapsed / duration), isActive: true)
    }
  }

  static func backgroundViewOpacities(progress: Double, shouldCrossfade: Bool) -> (from: Double, to: Double) {
    (shouldCrossfade ? 1 - progress : 1, progress)
  }

  static func gradientPremultipliedColor(
    from: SIMD4<Float>,
    to: SIMD4<Float>,
    progress: Float,
  ) -> SIMD4<Float> {
    let mixed = from + (to - from) * SIMD4(repeating: progress)
    return SIMD4(mixed.x * mixed.w, mixed.y * mixed.w, mixed.z * mixed.w, mixed.w)
  }
}
