import AppKit
import DesignTokens
import SwiftUI
import Testing
@testable import ThemeUI

@MainActor
struct SeedPaletteTests {
  @Test
  func `coffee seed gives its semantic palette`() {
    let palette = SeedPaletteGenerator.generate(seedHex: "#EF8C62")

    #expect(palette.style == .light)
    expectColor(palette.fillAccent, near: "#EF8C62", tolerance: 0.01)
    expectColor(palette.foregroundPrimary, near: "#EF8C62", tolerance: 0.01)
    expectColor(palette.background, near: "#F4EBE5", tolerance: 0.05)
    expectColor(palette.backgroundExtra, near: "#FEFDFC", tolerance: 0.03)
    expectColor(palette.cutoutColor, near: "#FCEBE4", tolerance: 0.05)
    expectColor(palette.title, near: "#2E1000", tolerance: 0.06)
    expectColor(palette.subtitle, near: "#D4AD97", tolerance: 0.06)
    expectColor(palette.hover, near: "#E9D6CB", tolerance: 0.06)
    expectColor(palette.focus, near: "#CA997E", tolerance: 0.08)
    expectColor(palette.maxContrastColor, near: "#993810", tolerance: 0.06)
  }

  @Test
  func `white seed produces a neutral accent instead of white controls`() {
    let palette = SeedPaletteGenerator.generate(seedHex: "#FFFFFF")

    expectColor(palette.simpleBackground, near: "#FFFFFF", tolerance: 0.001)
    expectColor(palette.foregroundPrimary, near: "#BABABA", tolerance: 0.02)
    expectColor(palette.maxContrastColor, near: "#575757", tolerance: 0.02)
    expectColor(palette.title, near: "#1A1A1A", tolerance: 0.02)
  }

  @Test
  func `cobalt seed gives one palette in both appearances`() {
    let palette = SeedPaletteGenerator.generate(seedHex: ThemeManager.defaultAccentHex)

    #expect(palette.style == .dark)
    for appearance in [NSAppearance.Name.aqua, .darkAqua] {
      expectColor(palette.foregroundPrimary, near: "#ECEDFE", tolerance: 0.03, appearance: appearance)
      expectColor(palette.maxContrastColor, near: "#ECEDFE", tolerance: 0.03, appearance: appearance)
      expectColor(palette.title, near: "#DEDFFD", tolerance: 0.04, appearance: appearance)
      expectColor(palette.subtitle, near: "#76777F", tolerance: 0.04, appearance: appearance)
      expectColor(palette.foregroundSecondary, near: "#8489FB", tolerance: 0.05, appearance: appearance)
      expectColor(palette.foregroundTertiary, near: "#3139FB", tolerance: 0.06, appearance: appearance)
      expectColor(palette.background, near: "#0A0D4B", tolerance: 0.05, appearance: appearance)
      expectColor(palette.backgroundExtra, near: "#050625", tolerance: 0.04, appearance: appearance)
      expectColor(palette.minContrastColor, near: "#212AFB", tolerance: 0.06, appearance: appearance)
      expectColor(palette.cutoutColor, near: "#212AFB", tolerance: 0.06, appearance: appearance)
      expectColor(palette.hover, near: "#5D64FB", tolerance: 0.06, appearance: appearance)
      expectColor(palette.focus, near: "#4D54FB", tolerance: 0.06, appearance: appearance)
      #expect(abs(alpha(palette.hover, appearance: appearance) - 0.48) < 0.02)
      #expect(abs(alpha(palette.focus, appearance: appearance) - 0.81) < 0.02)
    }
    expectColor(palette.fillAccent, near: "#212AFB", tolerance: 0.06)
    expectColor(palette.deepAccent, near: "#3139FB", tolerance: 0.06)
  }

  @Test
  func `the empty default theme uses the light-style brand palette`() {
    let theme = ThemeManager()
    #expect(theme.dots.isEmpty)
    #expect(theme.palette.style == .light)
    expectColor(theme.palette.fillAccent, near: "#4A67CC", tolerance: 0.03)

    theme.setAccent(hex: ThemeManager.defaultAccentHex)
    #expect(theme.palette.style == .dark)
  }

  @Test
  func `semantic palette comes from active seed while render state keeps every dot`() {
    let theme = ThemeManager()
    let saved = ThemeManager.ThemeSnapshot(
      coordinateSpace: "centered",
      dots: [
        ThemeManager.ThemeSnapshot.Dot(baseHex: "#EF8C62", x: 0.21, y: 0.07, shade: 1),
        ThemeManager.ThemeSnapshot.Dot(baseHex: "#EFEA62", x: -0.2, y: -0.08, shade: 1),
        ThemeManager.ThemeSnapshot.Dot(baseHex: "#EF6297", x: -0.05, y: 0.22, shade: 1),
      ],
      intensity: 0.5,
      noise: 0,
      activeDotIndex: 0,
    )
    theme.restore(saved)

    expectColor(theme.palette.foregroundPrimary, near: "#EF8C62", tolerance: 0.02)
    let painted = theme.renderState.dots
    let projection = SeedThemeSnapshot(projecting: saved)
    #expect(projection.wheel == 1)
    #expect(painted.map(\.hex) == ["#EF8C62"] + projection.colorHexes.dropFirst())
    expectColor(painted[1].color, near: "#EFEA62", tolerance: 0.2)
    expectColor(painted[2].color, near: "#EF6297", tolerance: 0.2)
  }

  @Test
  func `intensity and noise do not alter semantic tokens`() {
    let theme = ThemeManager()
    theme.setAccent(hex: "#E1686E")
    let title = ThemeManager.hexString(from: theme.palette.title)
    let hover = ThemeManager.hexString(from: theme.palette.hover)
    let accent = ThemeManager.hexString(from: theme.palette.foregroundPrimary)

    theme.intensity = 0
    theme.noise = 1

    #expect(ThemeManager.hexString(from: theme.palette.title) == title)
    #expect(ThemeManager.hexString(from: theme.palette.hover) == hover)
    #expect(ThemeManager.hexString(from: theme.palette.foregroundPrimary) == accent)
  }

  @Test
  func `snapshot exposes intensity and activeDotIndex while decoding legacy keys`() throws {
    let legacyJSON = Data("""
      {
        "coordinateSpace": "centered",
        "dots": [{"baseHex":"#EF8C62","x":0.1,"y":-0.1,"shade":1}],
        "saturation": 0.25,
        "noise": 0.75,
        "activeIndex": 0
      }
      """.utf8)

    let snapshot = try JSONDecoder().decode(ThemeManager.ThemeSnapshot.self, from: legacyJSON)

    #expect(snapshot.intensity == 0.25)
    #expect(snapshot.saturation == 0.25)
    #expect(snapshot.activeDotIndex == 0)
    #expect(snapshot.activeIndex == 0)
  }

  private func expectColor(
    _ color: Color,
    near expectedHex: String,
    tolerance: Double,
    appearance: NSAppearance.Name = .aqua,
  ) {
    let lhs = rgb(color, appearance: appearance)
    let rhs = rgb(Color(appHex: expectedHex) ?? .clear, appearance: appearance)
    let dr = lhs.0 - rhs.0
    let dg = lhs.1 - rhs.1
    let db = lhs.2 - rhs.2
    let distance = (dr * dr + dg * dg + db * db).squareRoot()
    #expect(distance <= tolerance, "resolved \(lhs) should be near \(expectedHex), distance \(distance)")
  }

  private func rgb(_ color: Color, appearance: NSAppearance.Name) -> (Double, Double, Double) {
    var result: (Double, Double, Double) = (0, 0, 0)
    NSAppearance(named: appearance)?.performAsCurrentDrawingAppearance {
      let ns = NSColor(color).usingColorSpace(.sRGB) ?? .black
      result = (Double(ns.redComponent), Double(ns.greenComponent), Double(ns.blueComponent))
    }
    return result
  }

  private func alpha(_ color: Color, appearance: NSAppearance.Name) -> Double {
    var result = 0.0
    NSAppearance(named: appearance)?.performAsCurrentDrawingAppearance {
      let ns = NSColor(color).usingColorSpace(.sRGB) ?? .black
      result = Double(ns.alphaComponent)
    }
    return result
  }
}
