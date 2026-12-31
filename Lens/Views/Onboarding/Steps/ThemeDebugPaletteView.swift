import DesignTokens
import SwiftUI
import ThemeUI
import TooltipUI

#if DEBUG

struct ThemeDebugPaletteView: View {
  @Environment(ThemeManager.self) private var theme

  private static let columns: Array = .init(
    repeating: GridItem(.flexible(minimum: 180), spacing: 8),
    count: 4,
  )

  private var palette: SeedPalette {
    theme.palette
  }

  var body: some View {
    VStack(spacing: 0) {
      LazyVGrid(columns: Self.columns, alignment: .leading, spacing: 8) {
        ForEach(rows) { row in
          swatchCard(row)
        }
      }
      .padding(8)

      Spacer(minLength: 0)
    }
    .background(ThemeDebugStripeBackground())
    .clipShape(Rectangle())
    .overlay {
      Rectangle()
        .strokeBorder(.black.opacity(0.55), lineWidth: 1)
    }
  }

  private func swatchCard(_ row: ThemeDebugColorRow) -> some View {
    ZStack(alignment: .bottomTrailing) {
      if let color = row.color {
        color
      }

      Text(row.name)
        .font(.system(size: 12, weight: .bold, design: .monospaced))
        .foregroundStyle(.white)
        .lineLimit(1)
        .minimumScaleFactor(0.72)
        .shadow(color: .black.opacity(0.35), radius: 1, y: 1)
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }
    .frame(maxWidth: .infinity)
    .frame(height: 58)
    .background(Color.clear)
    .overlay {
      Rectangle()
        .strokeBorder(.black, lineWidth: 1.2)
    }
    .lensTooltip("\(row.name): \(row.debugValue)")
  }

  private var rows: [ThemeDebugColorRow] {
    [
      .init(name: "--palette-foregroundPrimary", color: palette.foregroundPrimary),
      .init(name: "--palette-foregroundSecondary", color: palette.foregroundSecondary),
      .init(name: "--palette-foregroundTertiary", color: palette.foregroundTertiary),
      .init(name: "--palette-maxContrastColor", color: palette.maxContrastColor),
      .init(name: "--palette-minContrastColor", color: palette.minContrastColor),
      .init(name: "--palette-backgroundExtra", color: palette.backgroundExtra),
      .init(name: "--palette-background", color: palette.background),
      .init(name: "--palette-focus", color: palette.focus),
      .init(name: "--palette-hover", color: palette.hover),
      .init(name: "--palette-cutoutColor", color: palette.cutoutColor),
      .init(name: "--palette-title", color: palette.title),
      .init(name: "--palette-subtitle", color: palette.subtitle),
      .init(name: "--background-simple-color", color: simpleBackgroundColor),
      .init(name: "--background-gradient-color0", color: gradientColor(0)),
      .init(name: "--background-gradient-color1", color: gradientColor(1)),
      .init(name: "--background-gradient-color2", color: gradientColor(2)),
      .init(name: "--background-gradient-overlay-color0", color: overlayColor(0)),
      .init(name: "--background-gradient-overlay-color1", color: overlayColor(1)),
      .init(name: "--background-gradient-overlay-color2", color: overlayColor(2)),
    ]
  }

  private var orderedDots: [ThemeDot] {
    guard let active = theme.activeDot else { return theme.dots }
    return [active] + theme.dots.filter { $0.id != active.id }
  }

  private var simpleBackgroundColor: Color? {
    orderedDots.count == 1 ? palette.simpleBackground : nil
  }

  private func gradientColor(_ index: Int) -> Color? {
    guard orderedDots.count > 1, index < 2, orderedDots.indices.contains(index) else { return nil }
    return orderedDots[index].color
  }

  private func overlayColor(_ index: Int) -> Color? {
    guard orderedDots.count > 2, index == 1 else { return nil }
    return orderedDots[2].color
  }
}

private struct ThemeDebugColorRow: Identifiable {
  var name: String
  var color: Color?

  var id: String {
    name
  }

  var debugValue: String {
    guard let color else { return "transparent" }
    return ThemeManager.hexString(from: color)
  }
}

private struct ThemeDebugStripeBackground: View {
  var body: some View {
    Canvas { context, size in
      context.fill(
        Path(CGRect(origin: .zero, size: size)),
        with: .color(Color(appHex: "#8E8E8E") ?? .gray),
      )

      var stripes = Path()
      let spacing: CGFloat = 18
      for offset in stride(from: -size.height, through: size.width, by: spacing) {
        stripes.move(to: CGPoint(x: offset, y: 0))
        stripes.addLine(to: CGPoint(x: offset + size.height, y: size.height))
      }
      context.stroke(stripes, with: .color(.black.opacity(0.12)), lineWidth: 8)
    }
  }
}

#Preview("Theme Debug Palette") {
  ThemeDebugPaletteView()
    .environment(ThemeManager())
    .frame(width: 960, height: 508)
}
#endif
