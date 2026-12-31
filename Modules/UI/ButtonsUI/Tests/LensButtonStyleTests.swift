import AppKit
import DesignTokens
import SwiftUI
import Testing
@testable import ButtonsUI

@MainActor
struct LensButtonStyleTests {
  @Test(arguments: [ColorScheme.light, .dark])
  func `the primary button is the dialog's ink with panel-colored text`(scheme: ColorScheme) {
    let colors = LensButtonStyle.colors(tone: .ink, variant: .fill, scheme: scheme, isHovered: false)

    #expect(colors.background == LensInk.primaryFill(hovered: false, scheme: scheme))
    #expect(colors.foreground == LensInk.panel(scheme))
  }

  @Test(arguments: [ColorScheme.light, .dark])
  func `the quiet button is a faint ink wash with ink text`(scheme: ColorScheme) {
    let colors = LensButtonStyle.colors(tone: .ink, variant: .weak, scheme: scheme, isHovered: false)

    #expect(colors.background == LensInk.quietFill(hovered: false, scheme: scheme))
    #expect(colors.foreground == LensInk.color(scheme: scheme))
  }

  @Test(arguments: [ColorScheme.light, .dark], [LensButtonStyle.Variant.fill, .weak])
  func `an ink button's label clears 4.5 to 1 on its fill, resting and hovered`(
    scheme: ColorScheme,
    variant: LensButtonStyle.Variant,
  ) {
    for isHovered in [false, true] {
      let colors = LensButtonStyle.colors(tone: .ink, variant: variant, scheme: scheme, isHovered: isHovered)
      let panel = LensInk.panel(scheme)
      let fill = composite(colors.background, over: panel)
      let label = composite(colors.foreground, over: fill)

      #expect(contrast(label, fill) >= 4.5, "\(scheme) \(variant) hovered \(isHovered)")
    }
  }

  @Test(arguments: [ColorScheme.light, .dark])
  func `hovering darkens an ink fill`(scheme: ColorScheme) {
    for variant in [LensButtonStyle.Variant.fill, .weak] {
      let resting = LensButtonStyle.colors(tone: .ink, variant: variant, scheme: scheme, isHovered: false)
      let hovered = LensButtonStyle.colors(tone: .ink, variant: variant, scheme: scheme, isHovered: true)

      #expect(alpha(hovered.background) > alpha(resting.background))
    }
  }

  @Test
  func `the three roles map to ink fill, ink wash and danger text`() {
    #expect(LensButtonStyle.lensPrimary.tone == .ink)
    #expect(LensButtonStyle.lensPrimary.variant == .fill)
    #expect(LensButtonStyle.lensQuiet.tone == .ink)
    #expect(LensButtonStyle.lensQuiet.variant == .weak)
    #expect(LensButtonStyle.lensDanger.tone == .danger)
    #expect(LensButtonStyle.lensDanger.variant == .weak)
  }

  @Test(arguments: [ColorScheme.light, .dark])
  func `a warning button's label clears 4.5 to 1 on its fill`(scheme: ColorScheme) {
    let appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
    appearance?.performAsCurrentDrawingAppearance {
      let colors = LensButtonStyle.colors(tone: .warning, variant: .fill, scheme: scheme, isHovered: false)
      let fill = composite(colors.background, over: LensInk.panel(scheme))
      let label = composite(colors.foreground, over: fill)

      #expect(contrast(label, fill) >= 4.5)
    }
  }

  @Test
  func `a destructive quiet button is a danger button, and a filled one keeps its tone`() {
    #expect(LensButtonStyle.tone(.ink, variant: .weak, role: .destructive) == .danger)
    #expect(LensButtonStyle.tone(.ink, variant: .weak, role: .cancel) == .ink)
    #expect(LensButtonStyle.tone(.ink, variant: .weak, role: nil) == .ink)
    #expect(LensButtonStyle.tone(.ink, variant: .fill, role: .destructive) == .ink)
  }

  @Test(arguments: [ColorScheme.light, .dark])
  func `pressing a button changes its fill enough to see`(scheme: ColorScheme) {
    let panel = LensInk.panel(scheme)
    for variant in [LensButtonStyle.Variant.fill, .weak] {
      let colors = LensButtonStyle.colors(tone: .ink, variant: variant, scheme: scheme, isHovered: true)
      let resting = composite(colors.background, over: panel)
      let pressed = composite(
        LensInk.pressedOverlay(onInkFill: variant == .fill, scheme: scheme),
        over: resting,
      )

      #expect(contrast(pressed, resting) >= 1.1, "\(scheme) \(variant)")
    }
  }

  @Test
  func `every switch is on in the system green`() {
    #expect(LensSwitchToggleStyle.onColor == .green)
  }

  private typealias RGB = (red: Double, green: Double, blue: Double)

  private func components(_ color: Color) -> (rgb: RGB, alpha: Double) {
    let ns = NSColor(color).usingColorSpace(.sRGB) ?? .black
    return ((Double(ns.redComponent), Double(ns.greenComponent), Double(ns.blueComponent)), Double(ns.alphaComponent))
  }

  private func alpha(_ color: Color) -> Double {
    components(color).alpha
  }

  private func composite(_ color: Color, over background: Color) -> RGB {
    composite(color, over: components(background).rgb)
  }

  private func composite(_ color: Color, over background: RGB) -> RGB {
    let (top, alpha) = components(color)
    return (
      top.red * alpha + background.red * (1 - alpha),
      top.green * alpha + background.green * (1 - alpha),
      top.blue * alpha + background.blue * (1 - alpha),
    )
  }

  private func luminance(_ rgb: RGB) -> Double {
    func linear(_ channel: Double) -> Double {
      channel <= 0.03928 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
    }
    return 0.2126 * linear(rgb.red) + 0.7152 * linear(rgb.green) + 0.0722 * linear(rgb.blue)
  }

  private func contrast(_ first: RGB, _ second: RGB) -> Double {
    let lighter = max(luminance(first), luminance(second))
    let darker = min(luminance(first), luminance(second))
    return (lighter + 0.05) / (darker + 0.05)
  }
}
