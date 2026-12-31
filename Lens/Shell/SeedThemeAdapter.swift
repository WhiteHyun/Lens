import Foundation
import ThemeUI

@MainActor
enum SeedThemeAdapter {
  static func editorSnapshot(
    from theme: ThemeManager.ThemeSnapshot,
    appearance: ThemeManager.AppearancePreference,
  ) -> SeedThemeSnapshot {
    var snapshot = theme.seedTheme.flatMap { (try? $0.validate()) != nil ? $0 : nil }
      ?? SeedThemeSnapshot(projecting: theme)
    snapshot.appearance = appearanceValue(appearance)
    return snapshot
  }

  static var emptyTheme: ThemeManager.ThemeSnapshot {
    lensSnapshot(from: SeedThemeSnapshot())
  }

  static func lensSnapshot(from source: SeedThemeSnapshot) -> ThemeManager.ThemeSnapshot {
    var saved = source
    saved.appearance = "automatic"
    let values = SeedThemeState.Values(snapshot: saved)
    let parameters = SeedThemeState.renderParameters(for: saved, systemIsDark: false)
    let projection = SeedThemeCore.projectColorPad(.init(
      hasPrimaryColor: saved.count > 0,
      colors: parameters.colors,
      lightness: saved.lower ... saved.upper,
      saturation: saved.saturation,
      wheelTag: saved.wheel,
    ))
    let dots = zip(saved.colorHexes, projection.knobs).map { hex, knob in
      ThemeManager.ThemeSnapshot.Dot(
        baseHex: hex,
        x: knob.x / 2,
        y: knob.y / 2,
        shade: 1,
        mode: ThemeDotColorMode.explicitLightness.rawValue,
      )
    }
    return ThemeManager.ThemeSnapshot(
      coordinateSpace: "centered",
      dots: dots,
      intensity: values.intensity,
      noise: values.noise,
      activeDotIndex: dots.isEmpty ? nil : 0,
      harmony: (saved.wheel == 1 ? ColorHarmony.analogous : ColorHarmony.default(forDotCount: dots.count)).rawValue,
      lightness: values.lightness * 100,
      seedTheme: saved,
    )
  }

  static func sameTheme(_ lhs: SeedThemeSnapshot, _ rhs: SeedThemeSnapshot) -> Bool {
    var lhs = lhs
    var rhs = rhs
    lhs.appearance = "automatic"
    rhs.appearance = "automatic"
    return lhs == rhs
  }

  static func appearance(from snapshot: SeedThemeSnapshot) -> ThemeManager.AppearancePreference {
    switch snapshot.appearance {
    case "light": .light
    case "dark": .dark
    default: .auto
    }
  }

  private static func appearanceValue(_ appearance: ThemeManager.AppearancePreference) -> String {
    appearance == .auto ? "automatic" : appearance.rawValue
  }
}
