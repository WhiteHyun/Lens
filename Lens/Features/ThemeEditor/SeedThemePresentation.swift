import CoreGraphics
import Foundation

enum SeedThemePopoverPlacement {
  static func anchor(
    hostSize: CGSize,
    headerWidth: CGFloat,
    pointerY: CGFloat,
    usesTrailingOrigin: Bool,
  ) -> CGRect {
    CGRect(
      x: usesTrailingOrigin ? hostSize.width - 1 : 0,
      y: min(max(pointerY, 0), hostSize.height - 1),
      width: headerWidth,
      height: 1,
    )
  }
}

enum SeedThemeSinePresentation {
  static let maxAmplitude = 15.0
  static let initialThumbWidth = 12.0
  static let wavePadding = 8.0
  static let size: CGSize = .init(width: 224, height: 44)

  static func waveAmplitude(value: Double) -> Double {
    maxAmplitude * value
  }

  static func thumbSize(value: Double) -> CGSize {
    CGSize(width: initialThumbWidth + maxAmplitude * value, height: size.height + maxAmplitude * value)
  }

  static func thumbCenter(value: Double) -> CGPoint {
    CGPoint(x: wavePadding + (size.width - 2 * wavePadding) * value, y: size.height / 2)
  }

  static func foregroundClipWidth(value: Double) -> Double {
    thumbCenter(value: value).x - thumbSize(value: value).width / 2
  }
}

struct SeedThemePresentation<Value: Equatable> {
  struct Layer {
    var value: Value
    var weight: Double
  }

  private(set) var target: Value
  private var origin: [Layer]
  private(set) var timeline: SeedThemeTransition.Timeline?

  init(_ value: Value) {
    target = value
    origin = [Layer(value: value, weight: 1)]
  }

  mutating func update(_ value: Value, at time: TimeInterval, animated: Bool, duration: TimeInterval) {
    guard value != target else {
      if !animated {
        origin = [Layer(value: value, weight: 1)]
        timeline = nil
      }
      return
    }
    let current = layers(at: time)
    target = value
    if animated {
      origin = current
      timeline = .init(startedAt: time, duration: duration, curve: .easeInOut)
    } else {
      origin = [Layer(value: value, weight: 1)]
      timeline = nil
    }
  }

  func layers(at time: TimeInterval) -> [Layer] {
    guard let timeline else { return origin }
    let progress = timeline.sample(at: time).progress
    guard progress < 1 else { return [Layer(value: target, weight: 1)] }
    var result = origin.map { Layer(value: $0.value, weight: $0.weight * (1 - progress)) }
    if let index = result.firstIndex(where: { $0.value == target }) {
      result[index].weight += progress
    } else if progress > 0 {
      result.append(Layer(value: target, weight: progress))
    }
    return result.filter { $0.weight > 0 }
  }

  mutating func settle(at time: TimeInterval) -> Bool {
    guard let timeline else { return false }
    guard !timeline.sample(at: time).isActive else { return false }
    origin = [Layer(value: target, weight: 1)]
    self.timeline = nil
    return true
  }
}
