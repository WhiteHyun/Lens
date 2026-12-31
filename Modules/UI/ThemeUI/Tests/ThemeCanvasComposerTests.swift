import SwiftUI
import Testing
@testable import ThemeUI

struct ThemeCanvasComposerTests {
  @Test
  func `contrast ratio matches the WCAG anchors`() {
    #expect(abs(ThemeCanvasComposer.contrastRatio(SIMD3(0, 0, 0), SIMD3(1, 1, 1)) - 21) < 0.01)
    #expect(abs(ThemeCanvasComposer.contrastRatio(SIMD3(0.5, 0.5, 0.5), SIMD3(0.5, 0.5, 0.5)) - 1) < 0.000_001)
  }

  @Test
  func `the contrast duel sends vivid seeds dark and pale seeds light`() {
    #expect(ThemeCanvasComposer.prefersDarkChrome(canvas: ThemeCanvasComposer.rgb(ofHex: "#3D5BF2")))
    #expect(!ThemeCanvasComposer.prefersDarkChrome(canvas: SIMD3(1, 1, 1)))
  }

  @Test
  func `the ui accent keeps dark chrome verbatim and punches up light chrome`() {
    let cobalt = ThemeCanvasComposer.rgb(ofHex: "#3D5BF2")

    let dark = resolved(ThemeCanvasComposer.uiAccent(cobalt, isDark: true))
    #expect(abs(dark.x - cobalt.x) < 0.005)
    #expect(abs(dark.y - cobalt.y) < 0.005)
    #expect(abs(dark.z - cobalt.z) < 0.005)

    let light = resolved(ThemeCanvasComposer.uiAccent(cobalt, isDark: false))
    let lightSpread = light.max() - light.min()
    let seedSpread = cobalt.max() - cobalt.min()
    #expect(lightSpread > seedSpread - 0.005, "light accent should not lose saturation")
    let lightness = (light.max() + light.min()) / 2
    #expect(abs(lightness - (0.594 * 0.4 + 0.42 * 0.6)) < 0.02, "lightness pulled toward 0.42")
  }

  private func resolved(_ color: Color) -> SIMD3<Double> {
    let ns = NSColor(color).usingColorSpace(.sRGB) ?? .black
    return SIMD3(Double(ns.redComponent), Double(ns.greenComponent), Double(ns.blueComponent))
  }
}
