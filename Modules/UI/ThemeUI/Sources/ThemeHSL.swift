import Foundation

public nonisolated enum ThemeDotColorMode: String, Codable, Equatable {
  case standard
  case explicitLightness = "explicit-lightness"
  case blackWhite = "explicit-black-white"
}

public nonisolated enum ThemeHSL {
  public static func hsl(of rgb: SIMD3<Double>) -> (hue: Double, saturation: Double, lightness: Double) {
    let maxChannel = rgb.max()
    let minChannel = rgb.min()
    let lightness = (maxChannel + minChannel) / 2
    let delta = maxChannel - minChannel
    guard delta > 0.000_001 else { return (0, 0, lightness) }

    let saturation = lightness > 0.5
      ? delta / (2 - maxChannel - minChannel)
      : delta / (maxChannel + minChannel)
    var hue: Double =
      switch maxChannel {
      case rgb.x: (rgb.y - rgb.z) / delta + (rgb.y < rgb.z ? 6 : 0)
      case rgb.y: (rgb.z - rgb.x) / delta + 2
      default: (rgb.x - rgb.y) / delta + 4
      }
    hue /= 6
    return (hue, saturation, lightness)
  }

  public static func rgb(hue: Double, saturation: Double, lightness: Double) -> SIMD3<Double> {
    guard saturation > 0 else {
      return SIMD3(repeating: lightness.clampedToUnit)
    }
    let l = lightness.clampedToUnit
    let s = saturation.clampedToUnit
    let q = l < 0.5 ? l * (1 + s) : l + s - l * s
    let p = 2 * l - q
    return SIMD3(
      channel(p, q, hue + 1.0 / 3.0),
      channel(p, q, hue),
      channel(p, q, hue - 1.0 / 3.0),
    )
  }

  private static func channel(_ p: Double, _ q: Double, _ rawT: Double) -> Double {
    var t = rawT.truncatingRemainder(dividingBy: 1)
    if t < 0 {
      t += 1
    }
    if t < 1.0 / 6.0 {
      return p + (q - p) * 6 * t
    }
    if t < 1.0 / 2.0 {
      return q
    }
    if t < 2.0 / 3.0 {
      return p + (q - p) * (2.0 / 3.0 - t) * 6
    }
    return p
  }
}

extension Double {
  fileprivate nonisolated var clampedToUnit: Double {
    Swift.min(1, Swift.max(0, self))
  }
}
