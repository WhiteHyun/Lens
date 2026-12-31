import Foundation
import Testing
@testable import ThemeUI

@MainActor
struct SeedThemeProjectionTests {
  @Test
  func `the projection keeps the seed and the modifiers`() {
    let projected = SeedThemeSnapshot(projecting: trio(harmony: "analogous"))

    #expect(abs(projected.hue - 0) < 0.02 || abs(projected.hue - 1) < 0.02)
    #expect(projected.count == 3)
    #expect(projected.intensity == 0.4)
    #expect(projected.noise == 0.2)
    #expect(projected.appearance == "automatic")
    #expect(projected.lower <= projected.lightness)
    #expect(projected.lightness <= projected.upper)
    #expect((try? projected.validate()) != nil)
  }

  @Test
  func `no theme and an empty theme project to an empty seed theme`() {
    let none = SeedThemeSnapshot(projecting: nil)
    #expect(none.count == 0)
    #expect(none.noise == 0)
    #expect((try? none.validate()) != nil)

    let empty = ThemeManager.ThemeSnapshot(coordinateSpace: "centered", dots: [], intensity: 0.5, noise: 0, activeDotIndex: nil)
    #expect(SeedThemeSnapshot(projecting: empty) == none)
    #expect(ThemeManager.renderState(from: nil).seedTheme == none)
    #expect(ThemeManager().renderState.seedTheme == none)
  }

  @Test
  func `companions move onto the nearest wheel`() {
    func wheel(_ offsets: [Double], harmony: String? = nil) -> UInt8 {
      SeedThemeSnapshot.nearestWheel(
        seedHue: 0.1,
        companions: offsets.map { (hue: SeedThemeSnapshot.wrapped(0.1 + $0 / 360), saturation: 0.8, lightness: 0.5) },
        harmony: harmony,
      )
    }
    #expect(wheel([180]) == 0)
    #expect(wheel([150]) == 0)
    #expect(wheel([310]) == 1)
    #expect(wheel([40]) == 1)
    #expect(wheel([50, 310]) == 1)
    #expect(wheel([310, 50]) == 1)
    #expect(wheel([120, 240]) == 0)
    #expect(wheel([150, 210]) == 0)
    #expect(wheel([180], harmony: "analogous") == 0)
  }

  @Test
  func `a companion with no real chroma leaves the choice to the saved harmony`() {
    let nearWhite = [(hue: 0.08, saturation: 1.0, lightness: 0.992)]
    let nearBlack = [(hue: 0.6, saturation: 0.9, lightness: 0.01)]
    #expect(SeedThemeSnapshot.nearestWheel(seedHue: 0, companions: nearWhite, harmony: "complementary") == 0)
    #expect(SeedThemeSnapshot.nearestWheel(seedHue: 0, companions: nearWhite, harmony: "singleAnalogous") == 1)
    #expect(SeedThemeSnapshot.nearestWheel(seedHue: 0.1, companions: nearBlack, harmony: "analogous") == 1)
  }

  @Test
  func `a grey companion leaves the choice to the saved harmony`() {
    let grey = [(hue: 0.0, saturation: 0.0, lightness: 0.6)]
    #expect(SeedThemeSnapshot.nearestWheel(seedHue: 0.3, companions: grey, harmony: "singleAnalogous") == 1)
    #expect(SeedThemeSnapshot.nearestWheel(seedHue: 0.3, companions: grey, harmony: "complementary") == 0)
    #expect(SeedThemeSnapshot.nearestWheel(seedHue: 0.3, companions: grey, harmony: nil) == 0)
    #expect(SeedThemeSnapshot.nearestWheel(seedHue: 0.3, companions: [], harmony: "analogous") == 1)
  }

  @Test
  func `painted dots keep the seed and take the wheel companions`() {
    let saved = trio(harmony: "analogous", activeIndex: 1)
    let painted = ThemeManager.renderState(from: saved)
    let seedTheme = painted.seedTheme
    let hexes = seedTheme.colorHexes

    #expect(seedTheme == SeedThemeSnapshot(projecting: saved))
    #expect(hexes.count == 3)
    #expect(painted.dots.count == 3)
    #expect(painted.dots[1].hex == "#FF0000")
    #expect(painted.dots[0].hex == hexes[1])
    #expect(painted.dots[2].hex == hexes[2])
    #expect(painted.dots[0].hex != "#00C853")
  }

  @Test
  func `the live theme paints the same projection and saves nothing new`() {
    let saved = trio(harmony: "analogous", activeIndex: 1)
    let theme = ThemeManager()

    theme.restore(saved)

    let live = theme.renderState
    let frozen = ThemeManager.renderState(from: saved)
    #expect(live.seedTheme == frozen.seedTheme)
    #expect(live.dots.map(\.hex) == frozen.dots.map(\.hex))
    #expect(theme.seedTheme == nil)
    #expect(theme.snapshot() == saved)
    #expect(!theme.hasPendingSpaceThemeChanges(comparedTo: saved))
  }

  @Test
  func `a saved seed theme is painted as it is`() {
    let payload = SeedThemeSnapshot(hue: 0.6, lightness: 0.5, saturation: 0.8, count: 2, wheel: 1, noise: 0.3, texture: 2)
    let saved = ThemeManager.ThemeSnapshot(
      coordinateSpace: "centered",
      dots: [.init(baseHex: "#123456", x: 0.1, y: 0.1, shade: 1), .init(baseHex: "#654321", x: -0.1, y: 0, shade: 1)],
      intensity: 0.8,
      noise: 0.3,
      activeDotIndex: 0,
      seedTheme: payload,
    )

    let painted = ThemeManager.renderState(from: saved)

    #expect(painted.seedTheme == payload)
    #expect(painted.dots.map(\.hex) == ["#123456", "#654321"])
  }

  @Test
  func `a state built from colors alone paints their projection`() {
    let state = ThemeRenderState(
      dots: [ThemeDot(baseHex: "#3D5BF2", x: 0, y: 0)],
      intensity: 0.35,
      noise: 0,
      usesThemedMesh: true,
    )

    #expect(state.seedTheme.count == 1)
    #expect(state.seedTheme.intensity == 0.35)
    #expect(state.seedTheme == SeedThemeSnapshot(projecting: .init(
      coordinateSpace: "centered",
      dots: [.init(baseHex: "#3D5BF2", x: 0, y: 0, shade: 1)],
      intensity: 0.35,
      noise: 0,
      activeDotIndex: 0,
    )))
  }

  @Test
  func `an identity color without a hash or with a bad value still projects`() {
    func wash(_ hex: String) -> SeedThemeSnapshot {
      ThemeRenderState(dots: [ThemeDot(baseHex: hex, x: 0, y: 0)], intensity: 0.42, noise: 0, usesThemedMesh: true)
        .seedTheme
    }
    #expect(wash("ff0000") == wash("#FF0000"))
    #expect((wash("ff0000").primaryColorSaturation ?? 0) > 0.6)
    let bad = wash("not-a-color")
    #expect(bad.count == 1)
    #expect(bad.lightness == 0)
    #expect(bad.primaryColorSaturation == 0)
    #expect((try? bad.validate()) != nil)
  }

  @Test
  func `colors follow the wheel tables and convert to sRGB hex`() {
    #expect(SeedThemeSnapshot.hueOffsets(count: 0, wheel: 0).isEmpty)
    #expect(SeedThemeSnapshot.hueOffsets(count: 1, wheel: 1) == [0])
    #expect(SeedThemeSnapshot.hueOffsets(count: 2, wheel: 0) == [0, 180])
    #expect(SeedThemeSnapshot.hueOffsets(count: 2, wheel: 1) == [0, 40])
    #expect(SeedThemeSnapshot.hueOffsets(count: 3, wheel: 0) == [0, 150, 210])
    #expect(SeedThemeSnapshot.hueOffsets(count: 3, wheel: 1) == [0, 40, -40])

    let grey = SeedThemeSnapshot(lightness: 0.5, saturation: 0.01, primaryColorSaturation: 0, count: 3)
    #expect(grey.colorHexes == ["#808080", "#808080", "#808080"])
    #expect(SeedThemeSnapshot().colorHexes.isEmpty)
  }

  private func trio(harmony: String?, activeIndex: Int = 0) -> ThemeManager.ThemeSnapshot {
    var dots: [ThemeManager.ThemeSnapshot.Dot] = [
      .init(baseHex: "#00C853", x: -0.2, y: 0.1, shade: 1, mode: "standard"),
      .init(baseHex: "#2962FF", x: 0.2, y: -0.1, shade: 1, mode: "standard"),
    ]
    dots.insert(.init(baseHex: "#FF0000", x: 0, y: 0.2, shade: 1, mode: "standard"), at: activeIndex)
    return ThemeManager.ThemeSnapshot(
      coordinateSpace: "centered",
      dots: dots,
      intensity: 0.4,
      noise: 0.2,
      activeDotIndex: activeIndex,
      harmony: harmony,
      lightness: 50,
    )
  }
}
