import Foundation
import Testing
@testable import ThemeUI

@MainActor
struct LegacyThemeSnapshotTests {
  @Test
  func `unit coordinate snapshots restore into centered coordinates`() throws {
    let saved = ThemeManager.ThemeSnapshot(
      coordinateSpace: nil,
      dots: [ThemeManager.ThemeSnapshot.Dot(baseHex: "#3D5BF2", x: 0.75, y: 0.25, shade: 1)],
      saturation: 0.5,
      noise: 0,
      activeIndex: 0,
    )
    let theme = ThemeManager()

    theme.restore(saved)

    let dot = try #require(theme.dots.first)
    #expect(abs(dot.x - 0.25) < 0.000_001)
    #expect(abs(dot.y + 0.25) < 0.000_001)
    #expect(theme.snapshot().coordinateSpace == "centered")
  }

  @Test
  func `snapshots without a harmony derive the default for their dot count`() throws {
    let json = """
      {
        "coordinateSpace": "centered",
        "dots": [
          { "baseHex": "#EF8C62", "x": 0.1, "y": -0.1, "shade": 1 },
          { "baseHex": "#EF6297", "x": -0.12, "y": 0.14, "shade": 1 }
        ],
        "intensity": 0.5,
        "noise": 0,
        "activeDotIndex": 0
      }
      """
    let snapshot = try JSONDecoder().decode(ThemeManager.ThemeSnapshot.self, from: Data(json.utf8))
    #expect(snapshot.harmony == nil)

    let theme = ThemeManager()
    theme.restore(snapshot)
    #expect(theme.harmony == .complementary)

    var mismatched = snapshot
    mismatched.harmony = ColorHarmony.triadic.rawValue
    theme.restore(mismatched)
    #expect(theme.harmony == .complementary)

    var single = snapshot
    single.dots = [ThemeManager.ThemeSnapshot.Dot(baseHex: "#EF8C62", x: 0.1, y: -0.1, shade: 1)]
    theme.restore(single)
    #expect(theme.harmony == .floating)
  }

  @Test
  func `a saved theme round-trips with its dot color modes and no seed theme`() {
    let saved = ThemeManager.ThemeSnapshot(
      coordinateSpace: "centered",
      dots: [
        .init(baseHex: "#794920", x: 0.15, y: 0.08, shade: 1, mode: "explicit-lightness"),
        .init(baseHex: "#A2C830", x: -0.2, y: 0.3, shade: 0.7, mode: "explicit-black-white"),
        .init(baseHex: "#6A3B82", x: 0.3, y: -0.2, shade: 1, mode: "standard"),
      ],
      intensity: 0.5,
      noise: 0.1,
      activeDotIndex: 0,
      harmony: "analogous",
      lightness: 30,
    )
    let theme = ThemeManager()

    theme.restore(saved)

    #expect(theme.snapshot() == saved)
    #expect(theme.seedTheme == nil)
  }

  @Test
  func `HSL conversion round-trips sRGB colors`() {
    for rgb in [SIMD3(1, 0, 0.5), SIMD3(0.24, 0.36, 0.95), SIMD3(0.5, 0.5, 0.5), SIMD3(0.1, 0.8, 0.3)] {
      let hsl = ThemeHSL.hsl(of: rgb)
      let back = ThemeHSL.rgb(hue: hsl.hue, saturation: hsl.saturation, lightness: hsl.lightness)
      #expect(abs(back.x - rgb.x) < 0.000_001)
      #expect(abs(back.y - rgb.y) < 0.000_001)
      #expect(abs(back.z - rgb.z) < 0.000_001)
    }
  }
}
