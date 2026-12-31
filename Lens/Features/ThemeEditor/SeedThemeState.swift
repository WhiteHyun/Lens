import AppKit
import SwiftUI
import ThemeUI

enum SeedThemeHapticBoundary {
  enum Modifier {
    case intensity
    case noise
  }

  static func crossed(from old: Double, to new: Double, modifier: Modifier) -> Bool {
    guard old.isFinite, new.isFinite, old != new else { return false }
    let step = modifier == .intensity ? 0.2 : 0.1
    let count = modifier == .intensity ? 5 : 10
    let interval = min(old, new) ... max(old, new)
    return interval.contains(1) || (0 ..< count).contains { interval.contains(Double($0) * step) }
  }
}

@MainActor @Observable
final class SeedThemeState {
  struct Values: Equatable {
    var hue = 0.0
    var lightness = 0.75
    var saturation = 1.0
    var primaryColorSaturation: Double?
    var count = 0
    var wheel: UInt8 = 0
    var intensity = 0.8
    var noise = 0.0
    var texture = 0
    var appearance = SeedThemeCore.ResolvedAppearance.automatic
    var lower = 0.01
    var upper = 0.97
    var lightnessRangeIsForced = false

    init() {
    }

    init(snapshot: SeedThemeSnapshot) {
      hue = snapshot.hue
      lightness = snapshot.lightness
      saturation = snapshot.saturation
      primaryColorSaturation = snapshot.primaryColorSaturation
      count = snapshot.count
      wheel = snapshot.wheel
      intensity = snapshot.intensity
      noise = snapshot.noise
      texture = snapshot.texture
      appearance = SeedThemeCore.ResolvedAppearance(rawValue: snapshot.appearance) ?? .automatic
      lower = snapshot.lower
      upper = snapshot.upper
      lightnessRangeIsForced = snapshot.lightnessRangeIsForced
    }

    var snapshot: SeedThemeSnapshot {
      var result = SeedThemeSnapshot()
      result.hue = hue
      result.lightness = lightness
      result.saturation = saturation
      result.primaryColorSaturation = primaryColorSaturation
      result.count = count
      result.wheel = wheel
      result.intensity = intensity
      result.noise = noise
      result.texture = texture
      result.appearance = appearance.rawValue
      result.lower = lower
      result.upper = upper
      result.lightnessRangeIsForced = lightnessRangeIsForced
      return result
    }
  }

  var values: Values = .init() {
    didSet {
      if oldValue.lower != values.lower || oldValue.upper != values.upper {
        presentationLightnessRange = values.lower ... values.upper
      }
      guard oldValue != values, !isApplyingSnapshot, let spaceID = boundSpaceID else { return }
      themeChangeSink?(spaceID, values.snapshot)
    }
  }

  var presetPage = 0
  var isEditorOpen = false
  var systemIsDark = false
  private(set) var boundSpaceID: String?
  private var history: [Values] = []
  private var future: [Values] = []
  private var gestureStart: Values?
  private var presentationLightnessRange: ClosedRange<Double>?
  private let hapticFeedback: @MainActor () -> Void
  @ObservationIgnored private var isApplyingSnapshot = false
  @ObservationIgnored private var themeChangeSink: (@MainActor (String, SeedThemeSnapshot) -> Void)?
  @ObservationIgnored private var editingHistoryBySpace: [String: EditingHistory] = [:]

  private struct EditingHistory {
    var current: Values
    var history: [Values]
    var future: [Values]
  }

  init(hapticFeedback: @escaping @MainActor () -> Void = {
  }) {
    self.hapticFeedback = hapticFeedback
  }

  var snapshot: SeedThemeSnapshot {
    values.snapshot
  }

  func bind(
    to spaceID: String,
    snapshot: SeedThemeSnapshot,
    onChange: @escaping @MainActor (String, SeedThemeSnapshot) -> Void,
  ) {
    let next = Values(snapshot: snapshot)
    guard boundSpaceID != spaceID || values != next else {
      themeChangeSink = onChange
      return
    }

    endGesture()
    if let previousSpaceID = boundSpaceID {
      editingHistoryBySpace[previousSpaceID] = EditingHistory(
        current: values,
        history: history,
        future: future,
      )
    }

    isApplyingSnapshot = true
    boundSpaceID = spaceID
    themeChangeSink = onChange
    values = next
    presentationLightnessRange = nil
    isApplyingSnapshot = false

    if let saved = editingHistoryBySpace[spaceID], saved.current == next {
      history = saved.history
      future = saved.future
    } else {
      history.removeAll()
      future.removeAll()
      editingHistoryBySpace.removeValue(forKey: spaceID)
    }
    presetPage = 0
  }

  var isDark: Bool {
    values.appearance == .dark || (values.appearance == .automatic && systemIsDark)
  }

  var colorSaturation: Double {
    values.primaryColorSaturation ?? values.saturation
  }

  var canEditModifiers: Bool {
    values.count > 0
  }

  var lightnessRange: ClosedRange<Double> {
    presentationLightnessRange ?? values.lower ... values.upper
  }

  var colors: [SeedThemeCore.Color] {
    Self.colors(for: values)
  }

  static func renderParameters(
    for snapshot: SeedThemeSnapshot,
    systemIsDark: Bool,
  ) -> SeedThemeRenderParameters {
    let values = Values(snapshot: snapshot)
    return SeedThemeRenderParameters(
      colors: colors(for: values),
      saturation: values.primaryColorSaturation ?? values.saturation,
      intensity: values.intensity,
      noise: values.noise,
      isDark: values.appearance == .dark || (values.appearance == .automatic && systemIsDark),
      texture: values.texture,
    )
  }

  private static func colors(for values: Values) -> [SeedThemeCore.Color] {
    SeedThemeSnapshot.hueOffsets(count: values.count, wheel: values.wheel)
      .map { .init(hue: wrap(values.hue + $0 / 360), lightness: values.lightness) }
  }

  var projection: SeedThemeCore.ColorPadProjection {
    SeedThemeCore.projectColorPad(.init(
      hasPrimaryColor: values.count > 0,
      colors: colors,
      lightness: lightnessRange,
      saturation: values.saturation,
      wheelTag: values.wheel,
      appearance: values.appearance,
    ))
  }

  var canUndo: Bool {
    !history.isEmpty
  }

  var canRedo: Bool {
    !future.isEmpty
  }

  var isColorRemoved: Bool {
    values.count == 0 && history.contains { $0.count > 0 }
  }

  var isGestureActive: Bool {
    gestureStart != nil
  }

  func change(_ update: (inout Values) -> Void) {
    let before = values
    var next = before
    update(&next)
    guard before != next else { return }
    history.append(before)
    future.removeAll()
    values = next
  }

  func beginGesture() {
    if gestureStart == nil {
      gestureStart = values
    }
  }

  func endGesture() {
    if let before = gestureStart, before != values {
      history.append(before); future.removeAll()
    }
    gestureStart = nil
  }

  func undo() {
    endGesture()
    guard let previous = history.popLast() else { return }
    future.append(values); values = previous
  }

  func redo() {
    guard let next = future.popLast() else { return }
    history.append(values); values = next
  }

  func reset() {
    change { $0 = Values() }; presetPage = 0
  }

  func openEditor() {
    let lower = values.count == 0 ? 0.75 : max(values.lightness - 0.25, 0.01)
    let upper = values.count == 0 ? 0.97 : min(values.lightness + 0.25, 0.97)
    presentationLightnessRange = lower ... upper
    isEditorOpen = true
  }

  func closeEditor() {
    endGesture()
    isEditorOpen = false
  }

  func choose(_ point: CGPoint, dimension: Double = 340) {
    let radius = dimension / 2
    let hsl = SeedThemeCore.color(
      at: .init(x: (point.x - radius) / radius, y: (point.y - radius) / radius),
      lightness: lightnessRange,
      saturation: values.saturation,
    )
    var next = values
    next.lower = lightnessRange.lowerBound
    next.upper = lightnessRange.upperBound
    next.hue = hsl.hue
    next.lightness = hsl.lightness
    next.primaryColorSaturation = nil
    if next.count == 0 {
      next.count = 1
    }
    values = next
  }

  func removeColor() {
    guard values.count > 0 else { return }
    change {
      $0.count -= 1
      if $0.count == 0 {
        Self.clearColorAndModifiers(&$0)
      }
      if $0.count < 2 {
        $0.wheel = 0
      }
    }
  }

  func addColor() {
    guard values.count > 0 else { return }; change { $0.count = min(3, $0.count + 1) }
  }

  func deleteAllColors() {
    change { Self.clearColorAndModifiers(&$0) }
  }

  private static func clearColorAndModifiers(_ values: inout Values) {
    values.count = 0
    values.noise = 0
    values.texture = 0
    values.intensity = 0.8
    values.saturation = 1
    values.primaryColorSaturation = nil
    values.lower = 0.01
    values.upper = 0.97
  }

  func setPreset(_ index: Int, page: Int? = nil) {
    let selectedPage = page ?? presetPage
    let presets = Self.presets(page: selectedPage)
    guard presets.indices.contains(index) else { return }
    let preset = presets[index]
    let hsl = preset.hsl
    selectColorSet(
      hue: hsl.hue,
      saturation: hsl.saturation,
      lightness: hsl.lightness,
      numberOfComplimentaryColors: selectedPage == 1 ? 2 : 0,
      wheel: selectedPage == 1 ? 1 : 0,
    )
  }

  func selectColorSet(
    hue: Double,
    saturation: Double,
    lightness: Double,
    numberOfComplimentaryColors: Int,
    wheel: UInt8,
  ) {
    change {
      $0.hue = hue; $0.saturation = max(saturation, 0.01); $0.lightness = lightness
      $0.primaryColorSaturation = saturation
      $0.count = min(numberOfComplimentaryColors + 1, 3)
      $0.wheel = wheel
      if !$0.lightnessRangeIsForced {
        $0.lower = max(lightness - 0.25, 0.01)
        $0.upper = min(lightness + 0.25, 0.97)
      }
    }
  }

  func forceColorAppearance(_ appearance: SeedThemeCore.ResolvedAppearance) {
    guard appearance != .automatic else { return }
    let lower = appearance == .dark ? 0.01 : 0.575
    let upper = appearance == .dark ? 0.425 : 0.97
    var next = values
    if values.count > 0 {
      let fraction = min(max((values.lightness - values.lower) / (values.upper - values.lower), 0), 1)
      next.lightness = lower + (appearance == .dark ? 0.415 : 0.395) * fraction
    }
    next.lower = lower
    next.upper = upper
    next.lightnessRangeIsForced = true
    values = next
  }

  enum NoiseGesture: UInt8 {
    case slider
    case rotation
    case dialClick
    case scrollWheel
    case drag
  }

  static func normalizedNoise(_ value: Double, gesture: NoiseGesture) -> Double {
    let clamped = value.isNaN ? 1 : min(max(value, 0), 1)
    return gesture == .rotation ? clamped : (clamped * 20).rounded(.toNearestOrAwayFromZero) / 20
  }

  func updateNoise(_ value: Double, gesture: NoiseGesture) {
    let previous = values.noise
    let next = Self.normalizedNoise(value, gesture: gesture)
    switch gesture {
    case .rotation, .drag:
      beginGesture()
      values.noise = next

    case .dialClick, .scrollWheel:
      change { $0.noise = next }

    case .slider:
      values.noise = next
    }
    if
      gesture == .rotation || gesture == .drag,
      SeedThemeHapticBoundary.crossed(from: previous, to: next, modifier: .noise) {
      hapticFeedback()
    }
  }

  func updateIntensity(_ value: Double) {
    let previous = values.intensity
    beginGesture()
    values.intensity = value.isNaN ? 1 : min(max(value, 0), 1)
    if SeedThemeHapticBoundary.crossed(from: previous, to: values.intensity, modifier: .intensity) {
      hapticFeedback()
    }
  }

  func cycleNoiseTexture() {
    change {
      if $0.noise == 0 {
        $0.noise = 0.8
      } else if $0.texture == 3 {
        $0.texture = 0
        $0.noise = 0
      } else {
        $0.texture += 1
      }
    }
  }

  static func wrap(_ value: Double) -> Double {
    SeedThemeSnapshot.wrapped(value)
  }

  static func presets(page: Int) -> [SeedThemePreset] {
    SeedThemePresets.colors(page: page)
  }
}

enum SeedThemeColor {
  static func rgb(hue: Double, saturation: Double, lightness: Double) -> (Double, Double, Double) {
    let chroma = (1 - abs(2 * lightness - 1)) * saturation
    let h = ((hue.truncatingRemainder(dividingBy: 1) + 1).truncatingRemainder(dividingBy: 1)) * 6
    let x = chroma * (1 - abs(h.truncatingRemainder(dividingBy: 2) - 1))
    let m = lightness - chroma / 2
    let components: (Double, Double, Double) =
      switch Int(h) {
      case 0: (chroma, x, 0)
      case 1: (x, chroma, 0)
      case 2: (0, chroma, x)
      case 3: (0, x, chroma)
      case 4: (x, 0, chroma)
      default: (chroma, 0, x)
      }
    return (components.0 + m, components.1 + m, components.2 + m)
  }

  static func p3(_ color: SeedThemeCore.Color, saturation: Double) -> Color {
    let rgb = rgb(hue: color.hue, saturation: saturation, lightness: color.lightness)
    return Color(.displayP3, red: rgb.0, green: rgb.1, blue: rgb.2)
  }
}
