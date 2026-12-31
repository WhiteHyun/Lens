import AppKit
import DesignTokens
import SwiftUI

public nonisolated struct SeedPalette {
  public enum Style {
    case light
    case dark
  }

  public var style: Style
  public var simpleBackground: Color
  public var gradientColors: [Color]
  public var background: Color
  public var backgroundExtra: Color
  public var foregroundPrimary: Color
  public var foregroundSecondary: Color
  public var foregroundTertiary: Color
  public var title: Color
  public var subtitle: Color
  public var hover: Color
  public var focus: Color
  public var minContrastColor: Color
  public var maxContrastColor: Color
  public var cutoutColor: Color

  public var fillAccent: Color {
    style == .dark ? minContrastColor : foregroundPrimary
  }

  public var deepAccent: Color {
    style == .dark ? foregroundTertiary : maxContrastColor
  }
}

public struct ThemeRenderState: Equatable {
  public var dots: [ThemeDot]
  public var intensity: Double
  public var noise: Double
  public var usesThemedMesh: Bool
  public var seedTheme: SeedThemeSnapshot

  public init(dots: [ThemeDot], intensity: Double, noise: Double, usesThemedMesh: Bool, seedTheme: SeedThemeSnapshot? = nil) {
    self.dots = dots
    self.intensity = intensity
    self.noise = noise
    self.usesThemedMesh = usesThemedMesh
    self.seedTheme = seedTheme ?? SeedThemeSnapshot(projecting: ThemeManager.ThemeSnapshot(
      coordinateSpace: "centered",
      dots: dots.map { .init(baseHex: $0.hex, x: $0.x, y: $0.y, shade: 1) },
      intensity: intensity,
      noise: noise,
      activeDotIndex: dots.isEmpty ? nil : 0,
    ))
  }
}

public nonisolated enum SeedPaletteGenerator {
  private nonisolated(unsafe) static var cache: [String: SeedPalette] = [:]
  private static let cacheLock: NSLock = .init()
  private static let cacheLimit = 256

  public static func generate(seed: Color) -> SeedPalette {
    generate(seedColor: SRGB(color: seed))
  }

  public static func generate(seedHex: String, style: SeedPalette.Style? = nil) -> SeedPalette {
    let key = "\(seedHex.uppercased())|\(style.map(String.init(describing:)) ?? "seed")"
    cacheLock.lock()
    let cached = cache[key]
    cacheLock.unlock()
    if let cached {
      return cached
    }

    let seed = SRGB(nsColor: NSColor.appHex(seedHex))
    let palette =
      switch style {
      case .light: lightPalette(seedColor: seed)
      case .dark: darkPalette(seedColor: seed)
      case nil: generate(seedColor: seed)
      }
    cacheLock.lock()
    if cache.count >= cacheLimit {
      cache.removeAll(keepingCapacity: true)
    }
    cache[key] = palette
    cacheLock.unlock()
    return palette
  }

  private static let darkSeedCrossover = 0.179

  private static func generate(seedColor seed: SRGB) -> SeedPalette {
    let linear = seed.linear
    let luminance = 0.2126 * linear.x + 0.7152 * linear.y + 0.0722 * linear.z
    return luminance < darkSeedCrossover ? darkPalette(seedColor: seed) : lightPalette(seedColor: seed)
  }

  private static func darkPalette(seedColor seed: SRGB) -> SeedPalette {
    let lch = OKLCH(srgb: seed)
    guard lch.chroma >= 0.015 else {
      return neutralDarkPalette(seed: seed, lightness: lch.lightness)
    }

    let hue = lch.hue
    let pale = color(lightness: 0.950, chroma: 0.023, hue: hue + 15)
    let vivid = color(lightness: 0.477, chroma: min(lch.chroma * 1.27, 0.290), hue: hue - 2)
    let wallpaper = color(lightness: 0.119, chroma: min(lch.chroma * 0.29, 0.066), hue: hue)

    return SeedPalette(
      style: .dark,
      simpleBackground: wallpaper,
      gradientColors: [wallpaper],
      background: color(lightness: 0.215, chroma: min(lch.chroma * 0.48, 0.110), hue: hue + 2),
      backgroundExtra: color(lightness: 0.149, chroma: min(lch.chroma * 0.28, 0.064), hue: hue + 5),
      foregroundPrimary: pale,
      foregroundSecondary: color(lightness: 0.678, chroma: min(max(lch.chroma * 0.73, 0.10), 0.166), hue: hue + 10),
      foregroundTertiary: color(lightness: 0.500, chroma: min(lch.chroma * 1.20, 0.274), hue: hue),
      title: color(lightness: 0.912, chroma: 0.041, hue: hue + 15),
      subtitle: color(lightness: 0.571, chroma: 0.012, hue: hue + 12),
      hover: color(lightness: 0.586, chroma: min(lch.chroma * 0.97, 0.221), hue: hue + 6).opacity(0.48),
      focus: color(lightness: 0.550, chroma: min(lch.chroma * 1.06, 0.242), hue: hue + 5).opacity(0.81),
      minContrastColor: vivid,
      maxContrastColor: pale,
      cutoutColor: vivid,
    )
  }

  private static func neutralDarkPalette(seed _: SRGB, lightness: Double) -> SeedPalette {
    let t = lightness.clamped01
    let pale = mix("#E4E4E4", "#F2F2F2", t)
    let deep = mix("#0E0E0E", "#151515", t)
    let vivid = mix("#4A4A4A", "#606060", t)

    return SeedPalette(
      style: .dark,
      simpleBackground: deep,
      gradientColors: [deep],
      background: mix("#1C1C1C", "#242424", t),
      backgroundExtra: mix("#101010", "#171717", t),
      foregroundPrimary: pale,
      foregroundSecondary: mix("#9A9A9A", "#B4B4B4", t),
      foregroundTertiary: mix("#6E6E6E", "#8C8C8C", t),
      title: mix("#E6E6E6", "#F4F4F4", t),
      subtitle: mix("#8A8A8A", "#9E9E9E", t),
      hover: mix("#5A5A5A", "#6E6E6E", t).opacity(0.48),
      focus: mix("#7A7A7A", "#8E8E8E", t).opacity(0.81),
      minContrastColor: vivid,
      maxContrastColor: pale,
      cutoutColor: vivid,
    )
  }

  private static func lightPalette(seedColor seed: SRGB) -> SeedPalette {
    let lch = OKLCH(srgb: seed)
    guard lch.chroma >= 0.015 else {
      return neutralPalette(seed: seed, lightness: lch.lightness)
    }

    let hue = lch.hue
    let isYellow = hue >= 65 && hue <= 115
    let isWarmRed = hue <= 30 || hue >= 330
    let isOrange = hue > 30 && hue < 70
    let isPastel = lch.lightness > 0.82

    let primaryChroma: Double =
      if isPastel {
        min(0.16, max(lch.chroma * 1.22, isWarmRed ? 0.088 : 0.14))
      } else {
        min(lch.chroma, 0.16)
      }

    let primaryHue = isYellow ? hue - 4 : hue
    let primary = color(lightness: min(lch.lightness, 0.80), chroma: primaryChroma, hue: primaryHue)
    let backgroundHue = isWarmRed ? hue - 12 : (isOrange ? hue + 10 : hue + 2)
    let softHue = isWarmRed ? hue - 8 : (isOrange ? hue + 8 : hue + 3)

    let foregroundTertiary = color(
      lightness: 0.953,
      chroma: isYellow ? 0.058 : 0.019,
      hue: hue,
    )

    return SeedPalette(
      style: .light,
      simpleBackground: seed.color,
      gradientColors: [seed.color],
      background: color(lightness: 0.942, chroma: isYellow ? 0.016 : 0.014, hue: backgroundHue),
      backgroundExtra: color(lightness: 0.995, chroma: 0.002, hue: hue),
      foregroundPrimary: primary,
      foregroundSecondary: primary,
      foregroundTertiary: foregroundTertiary,
      title: color(
        lightness: 0.212,
        chroma: isYellow ? 0.045 : (isPastel && isWarmRed ? 0.082 : min(max(lch.chroma * 0.48, 0.052), 0.074)),
        hue: hue,
      ),
      subtitle: color(
        lightness: isYellow ? 0.792 : 0.766,
        chroma: isYellow ? 0.052 : (isPastel && isWarmRed ? 0.083 : min(max(lch.chroma * 0.42, 0.055), 0.072)),
        hue: softHue,
      ),
      hover: color(
        lightness: isYellow ? 0.896 : 0.880,
        chroma: isYellow || isOrange ? 0.026 : (isPastel && isWarmRed ? 0.039 : 0.034),
        hue: softHue,
      ),
      focus: color(
        lightness: isYellow ? 0.738 : 0.700,
        chroma: isYellow ? 0.064 : (isPastel && isWarmRed ? 0.107 : min(max(lch.chroma * 0.58, 0.070), 0.092)),
        hue: isWarmRed ? hue - 5 : (isOrange ? hue + 7 : hue + 3),
      ),
      minContrastColor: foregroundTertiary,
      maxContrastColor: color(
        lightness: isYellow ? 0.464 : 0.478,
        chroma: isYellow ? 0.091 : (isPastel && isWarmRed ? 0.179 : min(lch.chroma * 1.08, 0.170)),
        hue: isWarmRed ? hue + 8 : (isYellow ? hue - 2 : hue - 4),
      ),
      cutoutColor: foregroundTertiary,
    )
  }

  private static func neutralPalette(seed: SRGB, lightness: Double) -> SeedPalette {
    let t = lightness.clamped01
    let foregroundTertiary = mix("#F0F0F0", "#F7F7F7", t)

    return SeedPalette(
      style: .light,
      simpleBackground: seed.color,
      gradientColors: [seed.color],
      background: mix("#E6E5E6", "#EEEEEE", t),
      backgroundExtra: mix("#FCFCFC", "#FDFDFD", t),
      foregroundPrimary: mix("#000000", "#BABABA", t),
      foregroundSecondary: mix("#969696", "#BABABA", t),
      foregroundTertiary: foregroundTertiary,
      title: mix("#000000", "#1A1A1A", t),
      subtitle: mix("#999999", "#BCBCBC", t),
      hover: mix("#CCCCCC", "#DDDDDD", t),
      focus: mix("#808080", "#ABABAB", t),
      minContrastColor: foregroundTertiary,
      maxContrastColor: mix("#000000", "#575757", t),
      cutoutColor: foregroundTertiary,
    )
  }

  private static func mix(_ startHex: String, _ endHex: String, _ amount: Double) -> Color {
    let start = SRGB(nsColor: NSColor.appHex(startHex))
    let end = SRGB(nsColor: NSColor.appHex(endHex))
    let t = amount.clamped01
    return SRGB(
      red: start.red + (end.red - start.red) * t,
      green: start.green + (end.green - start.green) * t,
      blue: start.blue + (end.blue - start.blue) * t,
    ).color
  }

  private static func color(lightness: Double, chroma: Double, hue: Double) -> Color {
    let fittedChroma = fittedChroma(lightness: lightness, chroma: chroma, hue: hue)
    return SRGB(linear: linearSRGB(lightness: lightness, chroma: fittedChroma, hue: hue)).color
  }

  private static func fittedChroma(lightness: Double, chroma: Double, hue: Double) -> Double {
    guard !linearSRGB(lightness: lightness, chroma: chroma, hue: hue).isInDisplayGamut else {
      return chroma
    }

    var low = 0.0
    var high = chroma
    for _ in 0 ..< 24 {
      let mid = (low + high) / 2
      if linearSRGB(lightness: lightness, chroma: mid, hue: hue).isInDisplayGamut {
        low = mid
      } else {
        high = mid
      }
    }
    return low
  }

  private static func linearSRGB(lightness: Double, chroma: Double, hue: Double) -> SIMD3<Double> {
    let hueRadians = hue.normalizedHue * .pi / 180
    let a = chroma * cos(hueRadians)
    let b = chroma * sin(hueRadians)

    let lPrime = lightness + 0.396_337_777_4 * a + 0.215_803_757_3 * b
    let mPrime = lightness - 0.105_561_345_8 * a - 0.063_854_172_8 * b
    let sPrime = lightness - 0.089_484_177_5 * a - 1.291_485_548_0 * b

    let l = lPrime * lPrime * lPrime
    let m = mPrime * mPrime * mPrime
    let s = sPrime * sPrime * sPrime

    return SIMD3(
      +4.076_741_662_1 * l - 3.307_711_591_3 * m + 0.230_969_929_2 * s,
      -1.268_438_004_6 * l + 2.609_757_401_1 * m - 0.341_319_396_5 * s,
      -0.004_196_086_3 * l - 0.703_418_614_7 * m + 1.707_614_701_0 * s,
    )
  }
}

extension EnvironmentValues {
  @Entry public var lensThemePalette: SeedPalette = SeedPaletteGenerator.generate(
    seedHex: ThemeManager.defaultAccentHex,
    style: .light,
  )
}

private nonisolated struct SRGB {
  var red: Double
  var green: Double
  var blue: Double

  init(red: Double, green: Double, blue: Double) {
    self.red = red.clamped01
    self.green = green.clamped01
    self.blue = blue.clamped01
  }

  init(nsColor: NSColor) {
    let color = nsColor.usingColorSpace(.sRGB) ?? nsColor
    self.init(
      red: Double(color.redComponent),
      green: Double(color.greenComponent),
      blue: Double(color.blueComponent),
    )
  }

  init(color: Color) {
    self.init(nsColor: NSColor(color).usingColorSpace(.sRGB) ?? NSColor(color))
  }

  init(linear: SIMD3<Double>) {
    self.init(
      red: Self.toSRGB(linear.x),
      green: Self.toSRGB(linear.y),
      blue: Self.toSRGB(linear.z),
    )
  }

  var color: Color {
    Color(.sRGB, red: red, green: green, blue: blue)
  }

  var linear: SIMD3<Double> {
    SIMD3(Self.toLinear(red), Self.toLinear(green), Self.toLinear(blue))
  }

  private static func toLinear(_ value: Double) -> Double {
    value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
  }

  private static func toSRGB(_ value: Double) -> Double {
    let clamped = value.clamped01
    return clamped <= 0.003_130_8 ? 12.92 * clamped : 1.055 * pow(clamped, 1 / 2.4) - 0.055
  }
}

private nonisolated struct OKLCH {
  var lightness: Double
  var chroma: Double
  var hue: Double

  init(srgb: SRGB) {
    let rgb = srgb.linear
    let l = 0.412_221_470_8 * rgb.x + 0.536_332_536_3 * rgb.y + 0.051_445_992_9 * rgb.z
    let m = 0.211_903_498_2 * rgb.x + 0.680_699_545_1 * rgb.y + 0.107_396_956_6 * rgb.z
    let s = 0.088_302_461_9 * rgb.x + 0.281_718_837_6 * rgb.y + 0.629_978_700_5 * rgb.z

    let lRoot = pow(l, 1 / 3)
    let mRoot = pow(m, 1 / 3)
    let sRoot = pow(s, 1 / 3)

    let a = 1.977_998_495_1 * lRoot - 2.428_592_205_0 * mRoot + 0.450_593_709_9 * sRoot
    let b = 0.025_904_037_1 * lRoot + 0.782_771_766_2 * mRoot - 0.808_675_766_0 * sRoot

    lightness = 0.210_454_255_3 * lRoot + 0.793_617_785_0 * mRoot - 0.004_072_046_8 * sRoot
    chroma = (a * a + b * b).squareRoot()
    hue = atan2(b, a) * 180 / .pi
    if hue < 0 {
      hue += 360
    }
  }
}

extension SIMD3 where Scalar == Double {
  fileprivate nonisolated var isInDisplayGamut: Bool {
    x >= -0.000_001 && x <= 1.000_001
      && y >= -0.000_001 && y <= 1.000_001
      && z >= -0.000_001 && z <= 1.000_001
  }
}

extension Double {
  fileprivate nonisolated var clamped01: Double {
    min(1, max(0, self))
  }

  fileprivate nonisolated var normalizedHue: Double {
    let value = truncatingRemainder(dividingBy: 360)
    return value < 0 ? value + 360 : value
  }
}
