import DesignTokens
import MotionUI
import SwiftUI
import ThemeUI

public struct CobaltBackground: View {
  public init(animated: Bool = true, forceCobalt: Bool = false) {
    self.animated = animated
    self.forceCobalt = forceCobalt
  }

  var animated = true
  var forceCobalt = false

  @Environment(ThemeManager.self) private var theme: ThemeManager?
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.ambientMotion) private var ambientMotion
  @Environment(\.colorScheme) private var colorScheme

  private static let frameInterval: TimeInterval = 1.0 / 30

  private static func color(_ hex: String) -> Color {
    Color(appHex: hex) ?? .blue
  }

  private static let cobaltColors: [Color] = [
    color("#4458DC"),
    color("#5E7EF7"),
    color("#8AADFF"),
    color("#3D54E0"),
    color("#4A66F5"),
    color("#93AFFC"),
    color("#222BA2"),
    color("#3040C4"),
    color("#6E93FF"),
  ]

  private static let cellLight: [Double] = [
    -0.08,
    -0.02,
    0.06,
    -0.06,
    0.00,
    0.05,
    -0.16,
    -0.02,
    0.14,
  ]

  private var renderState: ThemeRenderState {
    guard !forceCobalt, let theme else {
      return ThemeRenderState(dots: [], intensity: 0.5, noise: 0, usesThemedMesh: false)
    }
    return theme.renderState
  }

  public var body: some View {
    let state = renderState
    Group {
      if animated, !reduceMotion {
        TimelineView(
          .animation(minimumInterval: Self.frameInterval, paused: !ambientMotion.isRunning)
        ) { context in
          mesh(at: ambientMotion.time(at: context.date), state: state)
        }
      } else {
        mesh(at: 0, state: state)
      }
    }
    .animation(.easeInOut(duration: 0.45), value: colorScheme)
    .overlay {
      if state.noise > 0.01 {
        FilmGrain()
          .opacity(0.05 + state.noise * 0.22)
          .blendMode(.overlay)
          .ignoresSafeArea()
      }
    }
    .ignoresSafeArea()
  }

  private func mesh(at time: TimeInterval, state: ThemeRenderState) -> some View {
    let t = time * 0.5

    return MeshGradient(
      width: 3,
      height: 3,
      points: [
        [0, 0],
        [0.5 + Float(sin(t * 0.7) * 0.16), 0],
        [1, 0],
        [0, 0.5 + Float(cos(t * 0.55) * 0.18)],
        SIMD2<Float>(
          0.5 + Float(sin(t * 0.8 + 0.4) * 0.21),
          0.5 + Float(cos(t * 0.6 + 1.9) * 0.22),
        ),
        [1, 0.5 + Float(sin(t * 0.62 + 0.8) * 0.18)],
        [0, 1],
        [0.5 + Float(cos(t * 0.5 + 1.2) * 0.16), 1],
        [1, 1],
      ],
      colors: Self.meshPalette(
        dots: state.dots,
        intensity: state.intensity,
        usesThemedMesh: state.usesThemedMesh,
        colorScheme: colorScheme,
      ),
    )
    .ignoresSafeArea()
  }

  public static func usesThemedMesh(isDefaultAccent: Bool, intensity: Double) -> Bool {
    ThemeManager.usesThemedMesh(isDefaultAccent: isDefaultAccent, intensity: intensity)
  }

  public static func meshPalette(
    dots: [ThemeDot],
    intensity: Double,
    usesThemedMesh: Bool,
    colorScheme: ColorScheme,
  ) -> [Color] {
    let effectiveDots = dots.isEmpty ? [ThemeDot(baseHex: ThemeManager.defaultAccentHex, x: 0, y: 0)] : dots
    let base: [Color] = usesThemedMesh
      ? Self.blendedPalette(from: effectiveDots, intensity: intensity)
      : Self.cobaltColors
    return colorScheme == .dark ? base.map(Self.deepened) : base
  }

  private static func deepened(_ color: Color) -> Color {
    let ns = NSColor(color).usingColorSpace(.sRGB) ?? .black
    var h: CGFloat = 0
    var s: CGFloat = 0
    var b: CGFloat = 0
    var a: CGFloat = 0
    ns.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
    return Color(nsColor: NSColor(hue: h, saturation: min(1, s * 1.1), brightness: max(0.18, b * 0.42), alpha: 1))
  }

  private static func blendedPalette(from dots: [ThemeDot], intensity: Double) -> [Color] {
    let rgbs = dots.map { (rgb: rgb(of: $0.hex, intensity: intensity), x: $0.unitX, y: $0.unitY) }
    let cells: [(Double, Double)] = [
      (0, 0),
      (0.5, 0),
      (1, 0),
      (0, 0.5),
      (0.5, 0.5),
      (1, 0.5),
      (0, 1),
      (0.5, 1),
      (1, 1),
    ]

    return cells.enumerated().map { index, cell in
      var sum = SIMD3<Double>(0, 0, 0)
      var total = 0.0
      for dot in rgbs {
        let dx = dot.x - cell.0
        let dy = dot.y - cell.1
        let weight = 1.0 / (dx * dx + dy * dy + 0.06)
        sum += dot.rgb * weight
        total += weight
      }
      var blended = sum / total

      let light = cellLight[index]
      if light >= 0 {
        blended += (SIMD3<Double>(1, 1, 1) - blended) * light
      } else {
        blended *= (1 + light * 1.6)
      }
      return Color(red: blended.x, green: blended.y, blue: blended.z)
    }
  }

  private static func rgb(of hex: String, intensity: Double) -> SIMD3<Double> {
    ThemeManager.canvasRGB(of: hex, intensity: intensity)
  }
}

public struct FilmGrain: View {
  public init() {
  }

  private static let tile: CGImage? = {
    let size = 256
    var rng = SystemRandomish(seed: 0x5EED_5EED)
    var pixels = [UInt8](repeating: 0, count: size * size)
    for index in pixels.indices {
      pixels[index] = UInt8(truncatingIfNeeded: rng.next())
    }
    guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
    return CGImage(
      width: size,
      height: size,
      bitsPerComponent: 8,
      bitsPerPixel: 8,
      bytesPerRow: size,
      space: CGColorSpaceCreateDeviceGray(),
      bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
      provider: provider,
      decode: nil,
      shouldInterpolate: false,
      intent: .defaultIntent,
    )
  }()

  public var body: some View {
    if let tile = Self.tile {
      Image(decorative: tile, scale: 1)
        .resizable(resizingMode: .tile)
        .opacity(0.55)
    }
  }
}

private struct SystemRandomish {
  var state: UInt64
  init(seed: UInt64) {
    state = seed &* 0x9E37_79B9_7F4A_7C15 &+ 1
  }

  mutating func next() -> UInt64 {
    state ^= state >> 12
    state ^= state << 25
    state ^= state >> 27
    return state &* 0x2545_F491_4F6C_DD1D
  }
}

#Preview {
  CobaltBackground()
    .frame(width: 900, height: 560)
}
