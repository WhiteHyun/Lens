import AppKit
import DesignTokens
import SwiftUI

public struct ThemeDot: Identifiable, Equatable {
  public var id: UUID = .init()
  public var baseHex: String
  public var x: Double
  public var y: Double
  public var shade: Double = 1
  public var wheelMode: ThemeDotColorMode = .standard

  public init(
    id: UUID = .init(),
    baseHex: String,
    x: Double,
    y: Double,
    shade: Double = 1,
    wheelMode: ThemeDotColorMode = .standard,
  ) {
    self.id = id
    self.baseHex = baseHex
    self.x = x
    self.y = y
    self.shade = shade
    self.wheelMode = wheelMode
  }

  public var hex: String {
    ThemeManager.shaded(baseHex, shade: shade)
  }

  public var unitX: Double {
    x + 0.5
  }

  public var unitY: Double {
    y + 0.5
  }

  public var unitPoint: CGPoint {
    CGPoint(x: unitX, y: unitY)
  }

  public var color: Color {
    Color(appHex: hex) ?? .blue
  }

  public var position: CGPoint {
    CGPoint(x: x, y: y)
  }
}

@MainActor
@Observable
public final class ThemeManager {
  public private(set) var displayedSpaceID: UUID?
  @ObservationIgnored private var spaceBindingGeneration: UInt64 = 0

  public static let defaultAccentHex = "#3D5BF2"

  public enum AppearancePreference: String, CaseIterable {
    case auto
    case light
    case dark

    public var systemImage: String {
      switch self {
      case .auto: "sparkles"
      case .light: "sun.max.fill"
      case .dark: "moon.fill"
      }
    }

    public var label: String {
      switch self {
      case .auto: String(localized: "System")
      case .light: String(localized: "Light")
      case .dark: String(localized: "Dark")
      }
    }
  }

  private static let appearanceKey = "appearancePreference"

  // AppKit: `NSApp` is nil until the application exists.
  private static var persistedAppearance: AppearancePreference {
    guard
      let raw = UserDefaults.standard.string(forKey: appearanceKey),
      let stored = AppearancePreference(rawValue: raw)
    else { return .auto }
    return stored
  }

  public var appearance: AppearancePreference = ThemeManager.persistedAppearance {
    didSet {
      UserDefaults.standard.set(appearance.rawValue, forKey: Self.appearanceKey)
      applyAppearance()
    }
  }

  public var saturation: Double = 0.5

  public var intensity: Double {
    get { saturation }
    set { saturation = newValue.clamped01 }
  }

  public var noise: Double = 0

  public private(set) var seedTheme: SeedThemeSnapshot?

  public static let maxDots = 3
  private static let fieldEdgeInset: CGFloat = 0.075

  public private(set) var dots: [ThemeDot] = []

  public var activeDotID: UUID?

  public var harmony: ColorHarmony = .floating

  public var lightness: Double = 50

  public init() {
    for staleKey in ["lensThemeDots", "lensAccentHex", "lensAppearancePref"] {
      UserDefaults.standard.removeObject(forKey: staleKey)
    }
    #if DEBUG
    if let demo = ProcessInfo.processInfo.environment["LENS_THEME_DEMO"] {
      if demo.hasPrefix("accent:") {
        setAccent(hex: String(demo.dropFirst("accent:".count)))
      } else if demo.hasPrefix("preset:") {
        applyDebugPreset(String(demo.dropFirst("preset:".count)).split(separator: ",").map(String.init))
      } else if demo == "empty" {
      } else if demo == "wave-default" {
        saturation = 0.95
      } else if demo.hasPrefix("trio") {
        applyDebugPreset(["#5C4FC7", "#E9E7F2", "#5E9DAE"])
        if demo == "trio-switch" {
          Task {
            try? await Task.sleep(for: .seconds(2))
            applyDebugPreset(["#E8634A", "#F2A03D", "#EFD345"])
          }
        }
      } else {
        let points: [CGPoint] = demo == "noise"
          ? [CGPoint(x: 0.3, y: 0.4)]
          : [CGPoint(x: 0.2, y: 0.6), CGPoint(x: 0.75, y: 0.25)]
        dots = points.map { ThemeDot(baseHex: Self.hex(at: $0), x: $0.x - 0.5, y: $0.y - 0.5) }
        activeDotID = dots.last?.id
        if demo == "noise" {
          noise = 0.8
        }
      }
    }
    if
      let rawIntensity = ProcessInfo.processInfo.environment["LENS_THEME_INTENSITY"],
      let intensity = Double(rawIntensity) {
      saturation = min(1, max(0, intensity))
    }
    #endif
  }

  public var activeDot: ThemeDot? {
    dots.first { $0.id == activeDotID } ?? dots.first
  }

  private var activeIndex: Int? {
    if let id = activeDotID, let index = dots.firstIndex(where: { $0.id == id }) {
      return index
    }
    return dots.isEmpty ? nil : 0
  }

  public var accentHex: String {
    activeDot?.hex ?? Self.defaultAccentHex
  }

  public var activeDotIndex: Int {
    activeIndex ?? 0
  }

  public var activeSeed: Color {
    activeDot?.color ?? Color(appHex: Self.defaultAccentHex) ?? .blue
  }

  public var palette: SeedPalette {
    dots.isEmpty
      ? SeedPaletteGenerator.generate(seedHex: Self.defaultAccentHex, style: .light)
      : SeedPaletteGenerator.generate(seedHex: accentHex)
  }

  public var renderState: ThemeRenderState {
    let clampedIntensity = intensity.clamped01
    let projected = seedTheme == nil ? projection : nil
    return ThemeRenderState(
      dots: projected.map { Self.seedPresented(dots, seedIndex: activeIndex, hexes: $0.hexes) } ?? dots,
      intensity: clampedIntensity,
      noise: noise.clamped01,
      usesThemedMesh: seedTheme.map { $0.count > 0 }
        ?? Self.usesThemedMesh(isDefaultAccent: isDefaultAccent, intensity: clampedIntensity),
      seedTheme: seedTheme ?? projected?.seedTheme,
    )
  }

  private var projection: (seedTheme: SeedThemeSnapshot, hexes: [String]) {
    let source = snapshot()
    if let cached = cachedProjection, cached.source == source {
      return (cached.seedTheme, cached.hexes)
    }
    let seedTheme = SeedThemeSnapshot(projecting: source)
    let hexes = seedTheme.colorHexes
    cachedProjection = (source, seedTheme, hexes)
    return (seedTheme, hexes)
  }

  @ObservationIgnored private var cachedProjection: (source: ThemeSnapshot, seedTheme: SeedThemeSnapshot, hexes: [String])?

  public var accentColor: Color {
    palette.fillAccent
  }

  public var accentDeep: Color {
    palette.deepAccent
  }

  public var accentFill: Color {
    palette.fillAccent
  }

  public var isDefaultAccent: Bool {
    dots.isEmpty || (dots.count == 1 && accentHex.caseInsensitiveCompare(Self.defaultAccentHex) == .orderedSame)
  }

  public func setAccent(hex: String) {
    seedTheme = nil
    let normalized = hex.hasPrefix("#") ? hex : "#\(hex)"
    let dot = ThemeDot(baseHex: normalized, x: 0, y: 0)
    dots = [dot]
    activeDotID = dot.id
    harmony = .floating
  }

  public func setAccent(_ color: Color) {
    setAccent(hex: Self.hexString(from: color))
  }

  public func resetToDefault() {
    seedTheme = nil
    dots = []
    activeDotID = nil
    harmony = .floating
    lightness = 50
  }

  public static func usesThemedMesh(isDefaultAccent: Bool, intensity: Double) -> Bool {
    !isDefaultAccent || abs(min(1, max(0, intensity)) - 0.5) > 0.000_001
  }

  public var canvasTintLight: Color {
    let rgb = canvasTintLightRGB
    return Color(.sRGB, red: rgb.x, green: rgb.y, blue: rgb.z)
  }

  private var canvasTintLightRGB: SIMD3<Double> {
    let dots = renderState.dots
    guard !dots.isEmpty else { return ThemeCanvasComposer.rgb(ofHex: "#E6EBFB") }
    let rgbs = dots.map { ThemeCanvasComposer.rgb(ofHex: $0.hex) }
    return rgbs.reduce(SIMD3<Double>(0, 0, 0), +) / Double(rgbs.count)
  }

  public func canvasColorScheme(appearanceIsDark: Bool) -> ColorScheme {
    if appearanceIsDark {
      return .dark
    }
    if dots.isEmpty {
      return .light
    }
    return ThemeCanvasComposer.prefersDarkChrome(canvas: canvasTintLightRGB) ? .dark : .light
  }

  public struct SpaceThemeSnapshot: Equatable {
    public let spaceID: UUID
    public let generation: UInt64
    public let theme: ThemeSnapshot
  }

  public var spaceSnapshot: SpaceThemeSnapshot? {
    displayedSpaceID.map {
      SpaceThemeSnapshot(spaceID: $0, generation: spaceBindingGeneration, theme: snapshot())
    }
  }

  public func selectSpace(
    _ spaceID: UUID,
    snapshot incoming: ThemeSnapshot?,
    persist: (ThemeSnapshot, UUID) -> Void,
  ) {
    guard displayedSpaceID != spaceID else { return }
    let wasUnbound = displayedSpaceID == nil
    persistSpaceTheme(using: persist)
    displayedSpaceID = spaceID
    spaceBindingGeneration &+= 1
    if !wasUnbound || incoming != nil {
      restore(incoming)
    }
  }

  public func persistSpaceTheme(using persist: (ThemeSnapshot, UUID) -> Void) {
    guard let owned = spaceSnapshot else { return }
    persist(owned.theme, owned.spaceID)
  }

  public func hasPendingSpaceThemeChanges(comparedTo stored: ThemeSnapshot?) -> Bool {
    guard let owned = spaceSnapshot else { return false }
    let baseline = stored ?? ThemeSnapshot(
      coordinateSpace: "centered",
      dots: [],
      intensity: 0.5,
      noise: 0,
      activeDotIndex: nil,
      harmony: ColorHarmony.floating.rawValue,
      lightness: 50,
    )
    return owned.theme != baseline
  }

  public func persistSpaceTheme(_ captured: SpaceThemeSnapshot, using persist: (ThemeSnapshot, UUID) -> Void) {
    guard spaceSnapshot == captured else { return }
    persist(captured.theme, captured.spaceID)
  }

  public func reloadSpaceTheme(
    _ spaceID: UUID,
    snapshot incoming: ThemeSnapshot?,
    persist: (ThemeSnapshot, UUID) -> Void,
  ) {
    guard displayedSpaceID == spaceID else {
      selectSpace(spaceID, snapshot: incoming, persist: persist)
      return
    }
    spaceBindingGeneration &+= 1
    restore(incoming)
  }

  public func reconcileSpaceThemeAfterSync(
    _ spaceID: UUID,
    snapshot incoming: ThemeSnapshot?,
    baseline: SpaceThemeSnapshot?,
    hasPendingLocalChanges: Bool = false,
    canPersist: Bool,
    persist: (ThemeSnapshot, UUID) -> Void,
  ) {
    let changedSinceSync = baseline.map {
      $0.spaceID == spaceID && $0.theme != snapshot()
    } ?? false
    if displayedSpaceID == spaceID, changedSinceSync || hasPendingLocalChanges, canPersist {
      persistSpaceTheme(using: persist)
    } else {
      reloadSpaceTheme(spaceID, snapshot: incoming, persist: persist)
    }
  }

  public nonisolated struct ThemeSnapshot: Codable, Equatable, Sendable {
    public struct Dot: Codable, Equatable, Sendable {
      public var baseHex: String
      public var x: Double
      public var y: Double
      public var shade: Double
      public var mode: String?

      public init(baseHex: String, x: Double, y: Double, shade: Double, mode: String? = nil) {
        self.baseHex = baseHex
        self.x = x
        self.y = y
        self.shade = shade
        self.mode = mode
      }
    }

    public var coordinateSpace: String?
    public var dots: [Dot]
    public var intensity: Double
    public var noise: Double
    public var activeDotIndex: Int?
    public var harmony: String?
    public var lightness: Double?
    public var seedTheme: SeedThemeSnapshot?

    public var saturation: Double {
      get { intensity }
      set { intensity = newValue }
    }

    public var activeIndex: Int? {
      get { activeDotIndex }
      set { activeDotIndex = newValue }
    }

    public init(
      coordinateSpace: String?,
      dots: [Dot],
      intensity: Double,
      noise: Double,
      activeDotIndex: Int?,
      harmony: String? = nil,
      lightness: Double? = nil,
      seedTheme: SeedThemeSnapshot? = nil,
    ) {
      self.coordinateSpace = coordinateSpace
      self.dots = dots
      self.intensity = intensity
      self.noise = noise
      self.activeDotIndex = activeDotIndex
      self.harmony = harmony
      self.lightness = lightness
      self.seedTheme = seedTheme
    }

    public init(
      coordinateSpace: String?,
      dots: [Dot],
      saturation: Double,
      noise: Double,
      activeIndex: Int?,
      harmony: String? = nil,
      lightness: Double? = nil,
    ) {
      self.init(
        coordinateSpace: coordinateSpace,
        dots: dots,
        intensity: saturation,
        noise: noise,
        activeDotIndex: activeIndex,
        harmony: harmony,
        lightness: lightness,
      )
    }

    private enum CodingKeys: String, CodingKey {
      case coordinateSpace
      case dots
      case intensity
      case saturation
      case noise
      case activeDotIndex
      case activeIndex
      case harmony
      case lightness
      case seedTheme
    }

    public init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      coordinateSpace = try container.decodeIfPresent(String.self, forKey: .coordinateSpace)
      dots = try container.decode([Dot].self, forKey: .dots)
      intensity = try container.decodeIfPresent(Double.self, forKey: .intensity)
        ?? container.decodeIfPresent(Double.self, forKey: .saturation)
        ?? 0.5
      noise = try container.decodeIfPresent(Double.self, forKey: .noise) ?? 0
      activeDotIndex = try container.decodeIfPresent(Int.self, forKey: .activeDotIndex)
        ?? container.decodeIfPresent(Int.self, forKey: .activeIndex)
      harmony = try container.decodeIfPresent(String.self, forKey: .harmony)
      lightness = try container.decodeIfPresent(Double.self, forKey: .lightness)
      if
        let candidate = try? container.decodeIfPresent(SeedThemeSnapshot.self, forKey: .seedTheme),
        (try? candidate.validate()) != nil {
        seedTheme = candidate
      }
    }

    public func encode(to encoder: any Encoder) throws {
      var container = encoder.container(keyedBy: CodingKeys.self)
      try container.encodeIfPresent(coordinateSpace, forKey: .coordinateSpace)
      try container.encode(dots, forKey: .dots)
      try container.encode(intensity, forKey: .intensity)
      try container.encode(intensity, forKey: .saturation)
      try container.encode(noise, forKey: .noise)
      try container.encodeIfPresent(activeDotIndex, forKey: .activeDotIndex)
      try container.encodeIfPresent(activeDotIndex, forKey: .activeIndex)
      try container.encodeIfPresent(harmony, forKey: .harmony)
      try container.encodeIfPresent(lightness, forKey: .lightness)
      try container.encodeIfPresent(seedTheme, forKey: .seedTheme)
    }
  }

  private static func centeredPoint(fromUnit point: CGPoint) -> CGPoint {
    CGPoint(
      x: min(1 - fieldEdgeInset, max(fieldEdgeInset, point.x)) - 0.5,
      y: min(1 - fieldEdgeInset, max(fieldEdgeInset, point.y)) - 0.5,
    )
  }

  public func snapshot() -> ThemeSnapshot {
    let activeIdx = activeDotID.flatMap { id in dots.firstIndex { $0.id == id } }
    return ThemeSnapshot(
      coordinateSpace: "centered",
      dots: dots.map {
        ThemeSnapshot.Dot(baseHex: $0.baseHex, x: $0.x, y: $0.y, shade: $0.shade, mode: $0.wheelMode.rawValue)
      },
      intensity: intensity,
      noise: noise,
      activeDotIndex: activeIdx,
      harmony: harmony.rawValue,
      lightness: lightness,
      seedTheme: seedTheme,
    )
  }

  private static func restoredDots(from snapshot: ThemeSnapshot) -> [ThemeDot] {
    snapshot.dots.map { dot in
      let centered = snapshot.coordinateSpace == "centered"
        ? CGPoint(x: dot.x, y: dot.y)
        : centeredPoint(fromUnit: CGPoint(x: dot.x, y: dot.y))
      return ThemeDot(
        baseHex: dot.baseHex,
        x: centered.x,
        y: centered.y,
        shade: dot.shade,
        wheelMode: dot.mode.flatMap(ThemeDotColorMode.init(rawValue:)) ?? .standard,
      )
    }
  }

  public static func renderState(from snapshot: ThemeSnapshot?) -> ThemeRenderState {
    if let snapshot, let seedTheme = snapshot.seedTheme, (try? seedTheme.validate()) != nil {
      return ThemeRenderState(
        dots: restoredDots(from: snapshot),
        intensity: seedTheme.intensity,
        noise: seedTheme.noise,
        usesThemedMesh: seedTheme.count > 0,
        seedTheme: seedTheme,
      )
    }
    guard let snapshot, !snapshot.dots.isEmpty else {
      return ThemeRenderState(
        dots: [],
        intensity: 0.5,
        noise: 0,
        usesThemedMesh: false,
        seedTheme: SeedThemeSnapshot(projecting: nil),
      )
    }
    let painted = SeedThemeSnapshot(projecting: snapshot)
    let dots = seedPresented(
      restoredDots(from: snapshot),
      seedIndex: snapshot.activeDotIndex,
      hexes: painted.colorHexes,
    )
    let accentHex: String = {
      if let index = snapshot.activeDotIndex, dots.indices.contains(index) {
        return dots[index].hex
      }
      return dots.first?.hex ?? defaultAccentHex
    }()
    let isDefaultAccent = dots.count == 1
      && accentHex.caseInsensitiveCompare(defaultAccentHex) == .orderedSame
    let clampedIntensity = snapshot.intensity.clamped01
    return ThemeRenderState(
      dots: dots,
      intensity: clampedIntensity,
      noise: snapshot.noise.clamped01,
      usesThemedMesh: usesThemedMesh(isDefaultAccent: isDefaultAccent, intensity: clampedIntensity),
      seedTheme: painted,
    )
  }

  public func applyEditorChange(theme snapshot: ThemeSnapshot?, appearance: AppearancePreference) {
    if let snapshot {
      restore(snapshot)
    }
    if appearance != self.appearance {
      self.appearance = appearance
    }
  }

  public func restore(_ snapshot: ThemeSnapshot?) {
    if let snapshot, let seedTheme = snapshot.seedTheme, (try? seedTheme.validate()) != nil {
      intensity = seedTheme.intensity
      noise = seedTheme.noise
      lightness = snapshot.lightness ?? seedTheme.lightness * 100
      dots = Self.restoredDots(from: snapshot)
      activeDotID = snapshot.activeDotIndex.flatMap { dots.indices.contains($0) ? dots[$0].id : nil }
      harmony = snapshot.harmony.flatMap(ColorHarmony.init(rawValue:)) ?? .default(forDotCount: dots.count)
      self.seedTheme = seedTheme
      return
    }
    seedTheme = nil
    guard let snapshot, !snapshot.dots.isEmpty else {
      resetToDefault()
      intensity = 0.5
      noise = 0
      lightness = 50
      return
    }
    intensity = snapshot.intensity
    noise = snapshot.noise
    lightness = snapshot.lightness ?? 50
    let restored = Self.restoredDots(from: snapshot)
    dots = restored
    if
      let restoredHarmony = snapshot.harmony.flatMap(ColorHarmony.init(rawValue:)),
      restoredHarmony.isValid(forDotCount: restored.count) {
      harmony = restoredHarmony
    } else {
      harmony = .default(forDotCount: restored.count)
    }
    if let index = snapshot.activeDotIndex, restored.indices.contains(index) {
      activeDotID = restored[index].id
    } else {
      activeDotID = nil
    }
  }

  public static let fieldWheel: [SIMD3<Double>] = [
    SIMD3(255, 89, 89),
    SIMD3(255, 178, 77),
    SIMD3(242, 242, 77),
    SIMD3(89, 217, 128),
    SIMD3(77, 166, 255),
    SIMD3(178, 102, 255),
    SIMD3(255, 89, 89),
  ].map { $0 / 255 }

  public static let fieldBase = SIMD3<Double>(244, 244, 246) / 255

  public static func fieldParams(saturation: Double) -> (greyness: Double, wheelOpacity: Double, bloomStrength: Double) {
    let vivid = max(0, (saturation - 0.5) * 2)
    let greyness = max(0, (0.5 - saturation) * 2)
    return (greyness * 0.72, 0.34 + 0.58 * vivid, 0.92 - 0.42 * vivid)
  }

  public static func wheelColor(at position: Double, saturation: Double) -> SIMD3<Double> {
    let seg = position.clamped01 * 6
    let index = min(5, Int(seg))
    let frac = seg - Double(index)
    let wheel = fieldWheel[index] * (1 - frac) + fieldWheel[index + 1] * frac
    let params = fieldParams(saturation: saturation)
    let luminance = wheel.x * 0.2126 + wheel.y * 0.7152 + wheel.z * 0.0722
    return wheel * (1 - params.greyness) + SIMD3<Double>(repeating: luminance) * params.greyness
  }

  public static func color(at point: CGPoint, saturation: Double = 0.5) -> Color {
    let dx = point.x.clamped01 - 0.5
    let dy = point.y.clamped01 - 0.5
    let dist = (dx * dx + dy * dy).squareRoot()
    var angle = atan2(dy, dx) / (2 * .pi)
    angle -= angle.rounded(.down)
    let params = Self.fieldParams(saturation: saturation)
    let wheel = Self.wheelColor(at: angle, saturation: saturation)
    let layer = wheel * params.wheelOpacity + Self.fieldBase * (1 - params.wheelOpacity)
    let bloom = max(0, 1 - (dist / 0.5) * (127.0 / 140.0)) * params.bloomStrength
    let out = SIMD3<Double>(1, 1, 1) * bloom + layer * (1 - bloom)
    return Color(red: out.x, green: out.y, blue: out.z)
  }

  public static func hex(at point: CGPoint, saturation: Double = 0.5) -> String {
    hexString(from: color(at: point, saturation: saturation))
  }

  public static func canvasRGB(of hex: String, intensity: Double) -> SIMD3<Double> {
    let ns = NSColor(Color(appHex: hex) ?? .blue).usingColorSpace(.sRGB) ?? .systemBlue
    var h: CGFloat = 0
    var s: CGFloat = 0
    var b: CGFloat = 0
    var a: CGFloat = 0
    ns.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
    let t = CGFloat(min(1, max(0, intensity)))
    let low = max(0, (0.5 - t) / 0.5)
    let high = max(0, (t - 0.5) / 0.5)
    let saturationScale = 1 - 0.72 * low + 0.24 * high
    let brightness = min(1, b * (1 - 0.02 * low + 0.06 * high) + (1 - b) * 0.90 * low)
    let adjusted = NSColor(
      hue: h,
      saturation: min(1, s * saturationScale),
      brightness: brightness,
      alpha: a,
    ).usingColorSpace(.sRGB) ?? ns
    let whiteMix = Double(0.62 * low)
    var rgb = SIMD3(Double(adjusted.redComponent), Double(adjusted.greenComponent), Double(adjusted.blueComponent))
    rgb += (SIMD3<Double>(repeating: 1) - rgb) * whiteMix
    return rgb
  }

  #if DEBUG
  private func applyDebugPreset(_ hexes: [String]) {
    let normalized = hexes.prefix(Self.maxDots).map { $0.hasPrefix("#") ? $0 : "#\($0)" }
    guard !normalized.isEmpty else { return }

    let components = normalized.map(Self.hsbComponents(of:))
    let averageChroma = components.map { Double($0.s) }.reduce(0, +) / Double(components.count)
    let brightest = components.map { Double($0.b) }.max() ?? 1
    let derivedShade = ((brightest - 0.42) / 0.58).clamped01

    saturation = Self.waveValue(forChroma: averageChroma)
    dots = normalized.enumerated().map { index, hex in
      let point = Self.fieldPosition(for: hex)
      return ThemeDot(
        id: index < dots.count ? dots[index].id : UUID(),
        baseHex: Self.unshaded(hex, shade: derivedShade),
        x: point.x - 0.5,
        y: point.y - 0.5,
        shade: derivedShade,
      )
    }
    activeDotID = dots[0].id
    harmony = .default(forDotCount: dots.count)
  }
  #endif

  public func applyAppearance() {
    switch appearance {
    case .auto: NSApp.appearance = nil
    case .light: NSApp.appearance = NSAppearance(named: .aqua)
    case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
    }
  }

  public static func relativeLuminance(of color: Color) -> Double {
    let ns = NSColor(color).usingColorSpace(.sRGB) ?? .black
    func lin(_ channel: CGFloat) -> Double {
      let c = Double(channel)
      return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }
    return 0.2126 * lin(ns.redComponent) + 0.7152 * lin(ns.greenComponent) + 0.0722 * lin(ns.blueComponent)
  }

  public static let contrastCrossover = 0.179

  public static func accessibleForeground(on background: Color) -> Color {
    relativeLuminance(of: background) > contrastCrossover ? .black : .white
  }

  public static func deepShade(of hex: String) -> Color {
    guard let base = Color(appHex: hex) else { return .black }
    let ns = NSColor(base).usingColorSpace(.sRGB) ?? NSColor(base)
    let luminance = 0.2126 * ns.redComponent + 0.7152 * ns.greenComponent + 0.0722 * ns.blueComponent
    guard luminance > 0.42 else { return Color(nsColor: ns) }

    var h: CGFloat = 0
    var s: CGFloat = 0
    var b: CGFloat = 0
    var a: CGFloat = 0
    ns.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
    let scaled = b * (0.26 / luminance)
    let richened = s < 0.05 ? s : max(min(1, s * 1.05), 0.5)
    return Color(nsColor: NSColor(
      hue: h,
      saturation: richened,
      brightness: min(max(scaled, 0.22), 0.55),
      alpha: 1,
    ))
  }

  public static func adjusted(_ hex: String, brightness db: CGFloat, saturation ds: CGFloat = 0) -> Color {
    guard let base = Color(appHex: hex) else { return .blue }
    let ns = NSColor(base).usingColorSpace(.sRGB) ?? NSColor(base)
    var h: CGFloat = 0
    var s: CGFloat = 0
    var b: CGFloat = 0
    var a: CGFloat = 0
    ns.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
    return Color(nsColor: NSColor(
      hue: h,
      saturation: (s + ds).clamped01,
      brightness: (b + db).clamped01,
      alpha: 1,
    ))
  }

  public static func shaded(_ hex: String, shade: Double) -> String {
    guard shade < 0.999 else { return hex }
    let c = hsbComponents(of: hex)
    let t = shade.clamped01
    return hexString(from: Color(nsColor: NSColor(
      hue: c.h,
      saturation: c.s * (0.5 + 0.5 * t),
      brightness: c.b * (0.42 + 0.58 * t),
      alpha: 1,
    )))
  }

  public static func unshaded(_ hex: String, shade: Double) -> String {
    guard shade < 0.999 else { return hex }
    let c = hsbComponents(of: hex)
    let t = shade.clamped01
    return hexString(from: Color(nsColor: NSColor(
      hue: c.h,
      saturation: min(1, c.s / (0.5 + 0.5 * t)),
      brightness: min(1, c.b / (0.42 + 0.58 * t)),
      alpha: 1,
    )))
  }

  public static func waveValue(forChroma chroma: Double) -> Double {
    chroma < 0.2 ? chroma / 0.2 * 0.5 : min(1, 0.5 + (chroma - 0.2) / 0.6 * 0.5)
  }

  public static func hsbComponents(of hex: String) -> (h: CGFloat, s: CGFloat, b: CGFloat) {
    let ns = NSColor(Color(appHex: hex) ?? .blue).usingColorSpace(.sRGB) ?? .systemBlue
    var h: CGFloat = 0
    var s: CGFloat = 0
    var b: CGFloat = 0
    var a: CGFloat = 0
    ns.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
    return (h, s, b)
  }

  public static func fieldPosition(for hex: String) -> CGPoint {
    let position = wheelPosition(for: hex)
    let angle = position * 2 * Double.pi
    let chroma = Double(hsbComponents(of: hex).s)
    let radius = 0.18 + 0.24 * min(1, chroma / 0.7)
    return CGPoint(
      x: min(0.9, max(0.1, 0.5 + radius * cos(angle))),
      y: min(0.9, max(0.1, 0.5 + radius * sin(angle))),
    )
  }

  private static func wheelPosition(for hex: String) -> Double {
    let ns = NSColor(Color(appHex: hex) ?? .blue).usingColorSpace(.sRGB) ?? .systemBlue
    var h: CGFloat = 0
    var s: CGFloat = 0
    var b: CGFloat = 0
    var a: CGFloat = 0
    ns.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
    let stopHues: [Double] = [0, 0.075, 0.167, 0.385, 0.583, 0.75, 1]
    let hue = Double(h)
    var position = 0.0
    for i in 0 ..< 6 where hue >= stopHues[i] && hue <= stopHues[i + 1] {
      let fraction = (hue - stopHues[i]) / max(0.0001, stopHues[i + 1] - stopHues[i])
      position = (Double(i) + fraction) / 6
      break
    }
    return position
  }

  public static func hexString(from color: Color) -> String {
    let ns = NSColor(color).usingColorSpace(.sRGB) ?? NSColor(color)
    let r = Int((ns.redComponent * 255).rounded())
    let g = Int((ns.greenComponent * 255).rounded())
    let b = Int((ns.blueComponent * 255).rounded())
    return String(format: "#%02X%02X%02X", r, g, b)
  }
}

extension CGFloat {
  fileprivate var clamped01: CGFloat {
    Swift.min(1, Swift.max(0, self))
  }
}

extension Double {
  fileprivate var clamped01: Double {
    Swift.min(1, Swift.max(0, self))
  }
}
