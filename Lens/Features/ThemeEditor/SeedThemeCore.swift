import Foundation

nonisolated enum SeedThemeCore {
  struct Point: Codable, Sendable, Equatable {
    var x: Double
    var y: Double
    init(x: Double, y: Double) {
      self.x = x; self.y = y
    }
  }

  struct Color: Codable, Sendable, Equatable {
    var hue: Double
    var lightness: Double
    init(hue: Double, lightness: Double) {
      self.hue = hue; self.lightness = lightness
    }
  }

  struct HSLColor: Codable, Sendable, Equatable {
    let hue: Double
    let saturation: Double
    let lightness: Double
    let alpha: Double
  }

  enum ResolvedAppearance: String, Codable, Sendable {
    case automatic
    case light
    case dark
  }

  struct ColorPadInput: Codable, Sendable {
    var hasPrimaryColor: Bool
    var colors: [Color]
    var lower: Double
    var upper: Double
    var saturation: Double
    var wheelTag: UInt8
    var appearance: ResolvedAppearance
    var hasAppeared: Bool
    init(
      hasPrimaryColor: Bool,
      colors: [Color],
      lightness: ClosedRange<Double>,
      saturation: Double,
      wheelTag: UInt8 = 0,
      appearance: ResolvedAppearance = .automatic,
      hasAppeared: Bool = true,
    ) {
      self.hasPrimaryColor = hasPrimaryColor; self.colors = colors
      lower = lightness.lowerBound; upper = lightness.upperBound
      self.saturation = saturation; self.wheelTag = wheelTag
      self.appearance = appearance; self.hasAppeared = hasAppeared
    }
  }

  struct Knob: Codable, Sendable, Equatable {
    let id: Int
    let x: Double
    let y: Double
    let isSelected: Bool
    var position: Point {
      Point(x: x, y: y)
    }
  }

  struct ColorPadProjection: Codable, Sendable {
    let knobs: [Knob]
    let canAddColor: Bool
    let canRemoveColor: Bool
    let wheelTag: UInt8
    let saturation: Double
    let lower: Double
    let upper: Double
    let isDark: Bool
    let isLight: Bool
    let isAutomatic: Bool
  }

  static func projectColorPad(_ input: ColorPadInput) -> ColorPadProjection {
    precondition(input.lower.isFinite && input.upper.isFinite && input.lower <= input.upper)
    let colors = input.hasPrimaryColor ? input.colors : []
    let knobs = colors.enumerated().map { index, color in
      let radius: Double
      if input.lower == input.upper {
        radius = 0
      } else {
        let fraction = (color.lightness - input.lower) / (input.upper - input.lower)
        radius = min(max(fraction, 0), 1) * 0.99
      }
      let angle = ((color.hue * 360) * Double.pi) / 180
      return Knob(id: index, x: cos(angle) * radius, y: sin(angle) * radius, isSelected: index == 0)
    }
    return ColorPadProjection(
      knobs: knobs,
      canAddColor: input.hasPrimaryColor && knobs.count < 3,
      canRemoveColor: !knobs.isEmpty,
      wheelTag: input.wheelTag,
      saturation: input.saturation,
      lower: input.lower,
      upper: input.upper,
      isDark: input.appearance == .dark,
      isLight: input.appearance == .light,
      isAutomatic: input.appearance == .automatic && input.hasAppeared,
    )
  }

  static func color(at point: Point, lightness: ClosedRange<Double>, saturation: Double) -> HSLColor {
    let degrees = (atan2(point.y, point.x) * 180) / Double.pi
    let distance = sqrt(point.x * point.x + point.y * point.y)
    let radiusFraction = min(max(distance / 0.99, 0), 1)
    let value = lightness.lowerBound + radiusFraction * (lightness.upperBound - lightness.lowerBound)
    let hue = (degrees + 360).truncatingRemainder(dividingBy: 360) / 360
    return HSLColor(hue: hue, saturation: saturation, lightness: value, alpha: 1)
  }

  static func noiseFactor(at point: Point, dimension: Double) -> Double {
    let center = dimension * 0.5
    var angle = atan2(point.y - center, point.x - center) + Double.pi / 2
    if angle < 0 {
      angle += 2 * Double.pi
    }
    return angle / (2 * Double.pi)
  }

  enum SamplingError: Error, Equatable { case invalidInput, sampleLimitExceeded }

  static func sineWave(
    from start: Double,
    through end: Double,
    by step: Double,
    divisor: Double,
    amplitude: Double,
    phase: Double,
    baseline: Double,
    maximumSamples: Int = 10000,
  ) throws -> [Point] {
    guard
      [start, end, step, divisor, amplitude, phase, baseline].allSatisfy(\.isFinite),
      step != 0, divisor != 0, maximumSamples > 0
    else { throw SamplingError.invalidInput }
    var points = [Point]()
    var index = 0
    var x = start
    while step > 0 ? x <= end : x >= end {
      guard points.count < maximumSamples else { throw SamplingError.sampleLimitExceeded }
      points.append(Point(x: x, y: sin(x / divisor + phase) * amplitude + baseline))
      if x == end {
        break
      }
      index += 1
      x = start.addingProduct(Double(index), step)
    }
    return points
  }
}
