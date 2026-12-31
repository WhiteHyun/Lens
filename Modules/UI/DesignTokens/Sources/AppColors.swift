import ProxyEngine
import SwiftUI

extension Color {
  public nonisolated static func appDynamic(light: String, dark: String) -> Color {
    Color(nsColor: NSColor(name: nil) { appearance in
      let isDark = appearance.bestMatch(from: [.darkAqua, .vibrantDark]) != nil
      return NSColor.appHex(isDark ? dark : light)
    })
  }

  public nonisolated init?(appHex hex: String) {
    let raw = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
    guard raw.count == 6 || raw.count == 8, UInt64(raw, radix: 16) != nil else {
      return nil
    }
    self.init(nsColor: NSColor.appHex(hex))
  }
}

extension NSColor {
  public nonisolated static func appHex(_ hex: String) -> NSColor {
    let raw = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
    guard let value = UInt64(raw, radix: 16) else {
      return .clear
    }

    let red: UInt64
    let green: UInt64
    let blue: UInt64
    let alpha: UInt64

    switch raw.count {
    case 6:
      red = (value >> 16) & 0xFF
      green = (value >> 8) & 0xFF
      blue = value & 0xFF
      alpha = 0xFF

    case 8:
      red = (value >> 24) & 0xFF
      green = (value >> 16) & 0xFF
      blue = (value >> 8) & 0xFF
      alpha = value & 0xFF

    default:
      return .clear
    }

    return NSColor(
      srgbRed: CGFloat(red) / 255,
      green: CGFloat(green) / 255,
      blue: CGFloat(blue) / 255,
      alpha: CGFloat(alpha) / 255,
    )
  }
}

extension Color {
  public static let lensCanvas = appDynamic(light: "#e6ebfb", dark: "#101013")
  public static let lensBackgroundDefault = appDynamic(light: "#ffffff", dark: "#17171c")
  public static let lensBackgroundLower = appDynamic(light: "#f2f4f6", dark: "#101013")
  public static let lensBackgroundFloated = appDynamic(light: "#ffffff", dark: "#202027")
  public static let lensBackgroundUpper = appDynamic(light: "#00173305", dark: "#d1d1fd0d")
  public static let lensBorderDefault = appDynamic(light: "#001b371a", dark: "#dedeff30")
  public static let lensBorderThick = appDynamic(light: "#f2f4f6", dark: "#101013")

  public static let lensTextStrong = appDynamic(light: "#191f28", dark: "#ffffff")
  public static let lensTextPrimary = appDynamic(light: "#000c1ecc", dark: "#e4e4e5")
  public static let lensTextSecondary = appDynamic(light: "#031228b2", dark: "#fdfdffbf")
  public static let lensTextTertiary = appDynamic(light: "#00132b94", dark: "#f8f8ff99")
  public static let lensTextQuaternary = appDynamic(light: "#03183275", dark: "#f2f2ff78")
  public static let lensTextOnFill = appDynamic(light: "#ffffff", dark: "#ffffff")

  public static let lensTextBrand = appDynamic(light: "#3d5bf2", dark: "#5b73ff")
  public static let lensFillBrand = appDynamic(light: "#3d5bf2", dark: "#5b73ff")
  public static let lensFillBrandWeak = appDynamic(light: "#3d5bf229", dark: "#5b73ff29")

  public static let lensFillNeutral = appDynamic(light: "#4e5968", dark: "#b0b8c1")
  public static let lensFillNeutralWeak = appDynamic(light: "#07194c0d", dark: "#d9d9ff1c")
  public static let lensFillPressed = appDynamic(light: "#0220470d", dark: "#d9d9ff1c")

  public static let lensTextDanger = appDynamic(light: "#e42939", dark: "#fa616d")
  public static let lensFillDanger = appDynamic(light: "#f04452", dark: "#f04251")
  public static let lensFillDangerWeak = appDynamic(light: "#f0445229", dark: "#f0445229")

  public static let lensTextSuccess = appDynamic(light: "#029359", dark: "#4ee4a6")
  public static let lensFillSuccess = appDynamic(light: "#03b26c", dark: "#16bb76")
  public static let lensFillSuccessWeak = appDynamic(light: "#02a26229", dark: "#02a26229")

  public static let lensTextWarning = appDynamic(light: "#dd7d02", dark: "#ffd68a")
  public static let lensFillWarning = appDynamic(light: "#ffc342", dark: "#ffb134")
  public static let lensFillWarningWeak = appDynamic(light: "#ffb33129", dark: "#ffb33129")
  public static let lensTextOnWarningFill = appDynamic(light: "#1c1c1cf2", dark: "#1c1c1cf2")
}

extension Color {
  public nonisolated static let lensChromeActive = appDynamic(light: "#0000009E", dark: "#FFFFFFC2")
  public nonisolated static let lensChromeMuted = appDynamic(light: "#00000066", dark: "#FFFFFF80")
}

public struct LensChromeStyle: ShapeStyle {
  public func resolve(in environment: EnvironmentValues) -> Color {
    guard environment.isEnabled else { return .lensChromeMuted }
    switch environment.controlActiveState {
    case .key, .active: return .lensChromeActive
    case .inactive: return .lensChromeMuted
    @unknown default: return .lensChromeActive
    }
  }
}

extension ShapeStyle where Self == LensChromeStyle {
  public static var lensChrome: LensChromeStyle {
    LensChromeStyle()
  }
}

extension Color {
  public static let lensFillHover = Color.primary.opacity(0.06)
}

extension HighlightColor {
  public var color: Color {
    switch self {
    case .red: .red
    case .orange: .orange
    case .yellow: .yellow
    case .green: .green
    case .blue: .blue
    case .purple: .purple
    case .gray: .gray
    }
  }
}

extension AppliedRule.Kind {
  public var tint: Color {
    switch self {
    case .breakpoint: .lensTextDanger
    case .rewrite: .lensTextBrand
    case .mapLocal: .purple
    }
  }

  public var glyph: String {
    switch self {
    case .mapLocal: "doc.fill"
    case .rewrite: "pencil"
    case .breakpoint: "pause.fill"
    }
  }

  public var outlineGlyph: String {
    switch self {
    case .mapLocal: "doc"
    case .rewrite: "pencil"
    case .breakpoint: "pause.circle"
    }
  }

  public var label: String {
    switch self {
    case .mapLocal: "Map Local"
    case .rewrite: "Rewrite"
    case .breakpoint: "Breakpoint"
    }
  }

  public static let displayOrder: [AppliedRule.Kind] = [.mapLocal, .rewrite, .breakpoint]
}

extension Color {
  public static func forHTTPMethod(_ method: String) -> Color {
    switch method.uppercased() {
    case "GET": Color("MethodGet", bundle: .main)
    case "POST": Color("MethodPost", bundle: .main)
    case "PUT": Color("MethodPut", bundle: .main)
    case "DELETE": Color("MethodDelete", bundle: .main)
    case "PATCH": Color("MethodPatch", bundle: .main)
    case "WS": Color("MethodWs", bundle: .main)
    default: .secondary
    }
  }

  public static func forStatusCode(_ code: Int) -> Color {
    switch code {
    case 100 ..< 200: .secondary
    case 200 ..< 300: .green
    case 300 ..< 400: .yellow
    case 400 ..< 600: .red
    default: .secondary
    }
  }
}

public nonisolated struct LensIdentityColor: Identifiable, Hashable, Sendable {
  public let name: String
  public let hex: String
  public var id: String {
    hex
  }

  public var fill: Color {
    Color(appHex: hex) ?? .accentColor
  }

  public var swatch: NSImage {
    NSImage(size: NSSize(width: 14, height: 14), flipped: false) { rect in
      NSColor.appHex(hex).setFill()
      NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)).fill()
      return true
    }
  }

  public static let palette: [Self] = [
    Self(name: String(localized: "Cobalt"), hex: "#3D5BF2"),
    Self(name: String(localized: "Violet"), hex: "#7A5AF8"),
    Self(name: String(localized: "Magenta"), hex: "#A33399"),
    Self(name: String(localized: "Crimson"), hex: "#9A2D3F"),
    Self(name: String(localized: "Amber"), hex: "#C26114"),
    Self(name: String(localized: "Forest"), hex: "#2E7D4F"),
    Self(name: String(localized: "Teal"), hex: "#1A8580"),
    Self(name: String(localized: "Graphite"), hex: "#615F63"),
  ]
}
