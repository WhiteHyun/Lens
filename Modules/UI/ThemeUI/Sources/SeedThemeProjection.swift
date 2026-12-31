import AppKit
import DesignTokens
import SwiftUI

extension SeedThemeSnapshot {
  public nonisolated static func hueOffsets(count: Int, wheel: UInt8) -> [Double] {
    switch count {
    case ...0: []
    case 1: [0]
    case 2: wheel & 1 == 1 ? [0, 40] : [0, 180]
    default: wheel & 1 == 1 ? [0, 40, -40] : [0, 150, 210]
    }
  }

  public var colorHexes: [String] {
    let saturation = primaryColorSaturation ?? saturation
    return Self.hueOffsets(count: count, wheel: wheel).map { offset in
      let rgb = ThemeHSL.rgb(hue: Self.wrapped(hue + offset / 360), saturation: saturation, lightness: lightness)
      return ThemeManager.hexString(from: Color(.displayP3, red: rgb.x, green: rgb.y, blue: rgb.z))
    }
  }
}

extension SeedThemeSnapshot {
  public init(projecting theme: ThemeManager.ThemeSnapshot?) {
    let dots = theme?.dots ?? []
    let colors = dots.map { Self.hsl(ofHex: ThemeManager.shaded($0.baseHex, shade: $0.shade)) }
    let seedIndex = theme?.activeDotIndex.flatMap { colors.indices.contains($0) ? $0 : nil } ?? 0
    let seed = colors.indices.contains(seedIndex) ? colors[seedIndex] : nil
    let lightness = seed?.lightness ?? 0.75
    let count = min(dots.count, 3)
    let companions = colors.enumerated().filter { $0.offset != seedIndex }.prefix(max(count - 1, 0)).map(\.element)
    self.init(
      hue: seed?.hue ?? 0,
      lightness: lightness,
      saturation: max(seed?.saturation ?? 1, 0.01),
      primaryColorSaturation: seed?.saturation,
      count: count,
      wheel: Self.nearestWheel(seedHue: seed?.hue ?? 0, companions: companions, harmony: theme?.harmony),
      intensity: Self.unit(theme?.intensity ?? 0.5),
      noise: Self.unit(theme?.noise ?? 0),
      lower: seed == nil ? 0.75 : max(lightness - 0.25, 0.01),
      upper: seed == nil ? 0.97 : min(lightness + 0.25, 0.97),
    )
  }

  nonisolated static func nearestWheel(
    seedHue: Double,
    companions: [(hue: Double, saturation: Double, lightness: Double)],
    harmony: String?,
  ) -> UInt8 {
    let savedWheel: UInt8 = [ColorHarmony.analogous.rawValue, ColorHarmony.singleAnalogous.rawValue]
      .contains(harmony ?? "") ? 1 : 0
    let hasHue = companions.allSatisfy { $0.saturation * (1 - abs(2 * $0.lightness - 1)) > 0.04 }
    guard !companions.isEmpty, hasHue else { return savedWheel }
    let saved = companions.map { wrapped($0.hue - seedHue) * 360 }
    func distance(to wheel: UInt8) -> Double {
      let targets = Array(hueOffsets(count: saved.count + 1, wheel: wheel).dropFirst())
      func cost(_ order: [Double]) -> Double {
        zip(saved, order).reduce(0) { $0 + degreesApart($1.0, $1.1) }
      }
      return min(cost(targets), cost(targets.reversed()))
    }
    let complementary = distance(to: 0)
    let analogous = distance(to: 1)
    if abs(complementary - analogous) < 0.000_1 {
      return savedWheel
    }
    return analogous < complementary ? 1 : 0
  }

  private nonisolated static func degreesApart(_ a: Double, _ b: Double) -> Double {
    let difference = abs(a - b).truncatingRemainder(dividingBy: 360)
    return min(difference, 360 - difference)
  }

  public nonisolated static func wrapped(_ turns: Double) -> Double {
    (turns.truncatingRemainder(dividingBy: 1) + 1).truncatingRemainder(dividingBy: 1)
  }

  private nonisolated static func unit(_ value: Double) -> Double {
    value.isFinite ? min(1, max(0, value)) : 0
  }

  private static func hsl(ofHex hex: String) -> (hue: Double, saturation: Double, lightness: Double) {
    let color = NSColor.appHex(hex).usingColorSpace(.displayP3) ?? .black
    return ThemeHSL.hsl(of: SIMD3(unit(color.redComponent), unit(color.greenComponent), unit(color.blueComponent)))
  }
}

extension ThemeManager {
  static func seedPresented(_ dots: [ThemeDot], seedIndex: Int?, hexes: [String]) -> [ThemeDot] {
    let seedIndex = seedIndex.flatMap { dots.indices.contains($0) ? $0 : nil } ?? 0
    var nextCompanion = 1
    return dots.enumerated().compactMap { index, dot in
      guard index != seedIndex else { return dot }
      guard hexes.indices.contains(nextCompanion) else { return nil }
      var companion = dot
      companion.baseHex = hexes[nextCompanion]
      companion.shade = 1
      nextCompanion += 1
      return companion
    }
  }
}
