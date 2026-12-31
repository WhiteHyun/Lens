import AppKit
import DesignTokens
import SwiftUI

public nonisolated enum ColorHarmony: String, CaseIterable, Codable {
  case floating
  case complementary
  case singleAnalogous
  case splitComplementary
  case analogous
  case triadic

  public static func options(forDotCount count: Int) -> [ColorHarmony] {
    switch count {
    case 2: [.complementary, .singleAnalogous]
    case 3: [.splitComplementary, .analogous, .triadic]
    default: [.floating]
    }
  }

  public static func `default`(forDotCount count: Int) -> ColorHarmony {
    options(forDotCount: count)[0]
  }

  public func isValid(forDotCount count: Int) -> Bool {
    Self.options(forDotCount: count).contains(self)
  }
}

public nonisolated enum ThemeCanvasComposer {
  public static func blend(_ a: SIMD3<Double>, _ b: SIMD3<Double>, weight: Double) -> SIMD3<Double> {
    let w = min(1, max(0, weight))
    return a * w + b * (1 - w)
  }

  public static let darkChromeBias = 0.3

  public static func relativeLuminance(_ rgb: SIMD3<Double>) -> Double {
    func lin(_ c: Double) -> Double {
      c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }
    return 0.2126 * lin(rgb.x) + 0.7152 * lin(rgb.y) + 0.0722 * lin(rgb.z)
  }

  public static func contrastRatio(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double {
    let la = relativeLuminance(a)
    let lb = relativeLuminance(b)
    return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
  }

  public static func prefersDarkChrome(canvas: SIMD3<Double>) -> Bool {
    let darkSkinText = blend(SIMD3(1, 1, 1), canvas, weight: 0.8)
    let lightSkinText = blend(SIMD3(0, 0, 0), canvas, weight: 0.8 - darkChromeBias)
    return contrastRatio(canvas, darkSkinText) > contrastRatio(canvas, lightSkinText)
  }

  public static func toolbarText(isDark: Bool, opacity: Double = 0.8) -> Color {
    (isDark ? Color.white : Color.black).opacity(opacity)
  }

  public static func uiAccent(_ rgb: SIMD3<Double>, isDark: Bool) -> Color {
    guard !isDark else {
      return Color(.sRGB, red: rgb.x, green: rgb.y, blue: rgb.z)
    }
    let hsl = ThemeHSL.hsl(of: rgb)
    let adjusted = ThemeHSL.rgb(
      hue: hsl.hue,
      saturation: min(1, hsl.saturation + 0.3),
      lightness: hsl.lightness * 0.4 + 0.42 * 0.6,
    )
    return Color(.sRGB, red: adjusted.x, green: adjusted.y, blue: adjusted.z)
  }

  public static func rgb(ofHex hex: String) -> SIMD3<Double> {
    let ns = NSColor.appHex(hex).usingColorSpace(.sRGB) ?? .black
    return SIMD3(Double(ns.redComponent), Double(ns.greenComponent), Double(ns.blueComponent))
  }
}
