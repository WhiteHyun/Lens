import DesignTokens
import SwiftUI
import Testing
@testable import ThemeUI

@MainActor
struct ChromeGlyphTests {
  private func lowestContrast(of glyph: Color, in skin: ColorScheme) throws -> Double {
    var environment = EnvironmentValues()
    environment.colorScheme = skin
    let resolved = glyph.resolve(in: environment)
    let ink = SIMD3(Double(resolved.red), Double(resolved.green), Double(resolved.blue))
    let steps = stride(from: 0.0, through: 1, by: 0.125)

    let contrasts = steps.flatMap { red in
      steps.flatMap { green in steps.map { blue in SIMD3(red, green, blue) } }
    }
    .filter { canvas in
      let takesWhite = ThemeCanvasComposer.contrastRatio(canvas, SIMD3(repeating: 1))
        > ThemeCanvasComposer.contrastRatio(canvas, .zero)
      return takesWhite == (skin == .dark)
    }
    .map { canvas in
      let drawn = ThemeCanvasComposer.blend(ink, canvas, weight: Double(resolved.opacity))
      return ThemeCanvasComposer.contrastRatio(drawn, canvas)
    }
    return try #require(contrasts.min())
  }

  @Test(arguments: [ColorScheme.light, .dark])
  func `chrome glyphs can be seen on a canvas of any color`(skin: ColorScheme) throws {
    let active = try lowestContrast(of: .lensChromeActive, in: skin)
    let muted = try lowestContrast(of: .lensChromeMuted, in: skin)

    #expect(active >= 3)
    #expect(muted >= 1.85)
    #expect(muted < active)
  }
}
