import AppKit
import OnboardingIntroUI
import SwiftUI
import Testing
import ThemeUI
@testable import Lens

@MainActor
struct CanvasColorSchemeTests {
  @Test
  func `the empty default theme keeps the appearance's chrome skin`() {
    let theme = ThemeManager()
    #expect(theme.dots.isEmpty)
    #expect(theme.canvasColorScheme(appearanceIsDark: false) == .light)
    #expect(theme.canvasColorScheme(appearanceIsDark: true) == .dark)
  }

  @Test
  func `a picked cobalt keeps its dark skin at any wash opacity`() {
    let theme = ThemeManager()
    theme.setAccent(hex: ThemeManager.defaultAccentHex)

    theme.intensity = 0
    #expect(theme.canvasColorScheme(appearanceIsDark: false) == .dark)

    theme.intensity = 1
    #expect(theme.canvasColorScheme(appearanceIsDark: false) == .dark)
  }

  @Test
  func `dark and vivid picks flip the chrome to its dark skin`() {
    for hex in ["#1A2390", "#3D5BF2", "#0000FF", "#7C3AED", "#101013"] {
      let theme = ThemeManager()
      theme.setAccent(hex: hex)
      #expect(
        theme.canvasColorScheme(appearanceIsDark: false) == .dark,
        "\(hex) reads dark → chrome should use its dark skin",
      )
    }
  }

  @Test
  func `pale and bright picks keep the light skin`() {
    for hex in ["#E9E7F2", "#FFFFFF", "#A3E635", "#00FF00", "#FFD60A"] {
      let theme = ThemeManager()
      theme.setAccent(hex: hex)
      #expect(
        theme.canvasColorScheme(appearanceIsDark: false) == .light,
        "\(hex) reads light → chrome should keep its light skin",
      )
    }
  }

  @Test
  func `a dark appearance is always dark-skinned regardless of the pick`() {
    for hex in ["#FFFFFF", "#E9E7F2", "#3D5BF2", "#1A2390"] {
      let theme = ThemeManager()
      theme.setAccent(hex: hex)
      #expect(theme.canvasColorScheme(appearanceIsDark: true) == .dark, "\(hex) in dark appearance")
    }
  }

  @Test
  func `the canvas tint follows the painted colors, not the saved companions`() throws {
    let theme = ThemeManager()
    theme.restore(ThemeManager.ThemeSnapshot(
      coordinateSpace: "centered",
      dots: [
        ThemeManager.ThemeSnapshot.Dot(baseHex: "#000000", x: -0.21, y: 0, shade: 1),
        ThemeManager.ThemeSnapshot.Dot(baseHex: "#FFFFFF", x: 0.21, y: 0, shade: 1),
      ],
      intensity: 0.5,
      noise: 0,
      activeDotIndex: 0,
    ))
    theme.intensity = 0.5
    let tint = try #require(NSColor(theme.canvasTintLight).usingColorSpace(.sRGB))
    #expect(tint.redComponent < 0.02, "the painted colors are both black, got \(tint.redComponent)")
    #expect(tint.greenComponent < 0.02)
    #expect(tint.blueComponent < 0.02)
    #expect(theme.canvasColorScheme(appearanceIsDark: false) == .dark)
  }

  @Test
  func `the empty default theme still shapes the brand mesh with intensity`() {
    let theme = ThemeManager()
    #expect(theme.dots.isEmpty)

    #expect(CobaltBackground.usesThemedMesh(isDefaultAccent: theme.isDefaultAccent, intensity: 0))
    #expect(!CobaltBackground.usesThemedMesh(isDefaultAccent: theme.isDefaultAccent, intensity: 0.5))
    #expect(CobaltBackground.usesThemedMesh(isDefaultAccent: theme.isDefaultAccent, intensity: 1))

    let low = CobaltBackground.meshPalette(
      dots: theme.dots,
      intensity: 0,
      usesThemedMesh: true,
      colorScheme: .light,
    )
    let high = CobaltBackground.meshPalette(
      dots: theme.dots,
      intensity: 1,
      usesThemedMesh: true,
      colorScheme: .light,
    )

    #expect(averageDistance(low, high) > 0.02)
    #expect(theme.dots.isEmpty)
  }

  private func averageDistance(_ lhs: [Color], _ rhs: [Color]) -> Double {
    zip(lhs, rhs).map(colorDistance).reduce(0, +) / Double(min(lhs.count, rhs.count))
  }

  private func colorDistance(_ lhs: Color, _ rhs: Color) -> Double {
    let lhsRGB = rgb(lhs)
    let rhsRGB = rgb(rhs)
    let dr = lhsRGB.0 - rhsRGB.0
    let dg = lhsRGB.1 - rhsRGB.1
    let db = lhsRGB.2 - rhsRGB.2
    return (dr * dr + dg * dg + db * db).squareRoot()
  }

  private func rgb(_ color: Color) -> (Double, Double, Double) {
    let ns = NSColor(color).usingColorSpace(.sRGB) ?? .black
    return (Double(ns.redComponent), Double(ns.greenComponent), Double(ns.blueComponent))
  }
}
