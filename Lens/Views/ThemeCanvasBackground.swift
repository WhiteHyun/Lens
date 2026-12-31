import SwiftUI
import ThemeUI

struct ThemeCanvasBackground: View {
  var renderState: ThemeRenderState?

  @Environment(ThemeManager.self) private var theme: ThemeManager?
  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    let seedTheme = (renderState ?? theme?.renderState)?.seedTheme ?? SeedThemeSnapshot()
    if seedTheme.count == 0, seedTheme.noise == 0 {
      Color.clear
        .ignoresSafeArea()
    } else {
      let parameters = SeedThemeState.renderParameters(for: seedTheme, systemIsDark: colorScheme == .dark)
      SeedThemeBackground(
        colors: parameters.colors,
        saturation: parameters.saturation,
        intensity: parameters.intensity,
        noise: parameters.noise,
        isDark: colorScheme == .dark,
        texture: parameters.texture,
      )
      .ignoresSafeArea()
    }
  }
}

#Preview("Three-dot aurora") {
  let theme = ThemeManager()
  return ThemeCanvasBackground()
    .environment(theme)
    .frame(width: 900, height: 560)
}
