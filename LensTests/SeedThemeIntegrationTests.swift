import AppKit
import Foundation
import SwiftUI
import Testing
import ThemeUI
@testable import Lens

@MainActor
struct SeedThemeIntegrationTests {
  @Test(arguments: [true, false])
  func `a live palette reaches the window without rebuilding its parent`(appliesTint: Bool) async throws {
    let theme = ThemeManager()
    let probe = WindowProbe()
    let host = NSHostingView(rootView: WindowParent(theme: theme, appliesTint: appliesTint, probe: probe))
    let window = NSWindow(
      contentRect: NSRect(x: -20000, y: -20000, width: 80, height: 80),
      styleMask: .borderless,
      backing: .buffered,
      defer: false,
    )
    window.contentView = host
    window.orderFrontRegardless()
    defer { window.orderOut(nil) }

    func waitForPalette() async throws {
      for _ in 0 ..< 100 {
        if probe.accent == theme.accentColor {
          return
        }
        try await Task.sleep(for: .milliseconds(10))
      }
      try #require(probe.accent == theme.accentColor)
    }

    try await waitForPalette()
    let initial = probe.accent
    let builds = probe.parentBuilds
    theme.setAccent(hex: "#E64980")
    try await waitForPalette()
    #expect(probe.accent != initial)
    #expect(probe.parentBuilds == builds)
  }

  private final class WindowProbe {
    var parentBuilds = 0
    var accent: Color?
  }

  private struct WindowParent: View {
    let theme: ThemeManager
    let appliesTint: Bool
    let probe: WindowProbe

    var body: some View {
      let _ = probe.parentBuilds += 1
      PaletteReader(probe: probe)
        .modifier(WindowTheme(themeManager: theme, appliesTint: appliesTint))
    }
  }

  private struct PaletteReader: View {
    @Environment(\.lensThemePalette) private var palette
    let probe: WindowProbe

    var body: some View {
      Color.clear.onChange(of: palette.fillAccent, initial: true) { _, accent in probe.accent = accent }
    }
  }

  @Test
  func `opening and closing a legacy theme does not migrate it`() {
    let session = SeedThemeEditorSession(hapticFeedback: {
    })
    let source = legacyTheme
    var writes = 0
    session.open(spaceID: UUID(), snapshot: source, appearance: .light, systemIsDark: false) { _, _, _ in
      writes += 1
    }
    session.close()
    #expect(writes == 0)
    #expect(source.seedTheme == nil)
  }

  @Test
  func `the editor opens a legacy theme on the colors the canvas paints`() {
    let source = legacyTheme
    let painted = ThemeManager.renderState(from: source).seedTheme

    let opened = SeedThemeAdapter.editorSnapshot(from: source, appearance: .dark)

    #expect(SeedThemeAdapter.sameTheme(opened, painted))
    #expect(opened.appearance == "dark")
    #expect(painted.count == 3)
    #expect(painted.wheel == 1)
  }

  @Test
  func `appearance button alone preserves legacy colors and storage`() {
    let session = SeedThemeEditorSession(hapticFeedback: {
    })
    var published = [ThemeManager.ThemeSnapshot]()
    var appearance = ThemeManager.AppearancePreference.light
    session.open(spaceID: UUID(), snapshot: legacyTheme, appearance: .light, systemIsDark: false) { _, theme, next in
      if let theme {
        published.append(theme)
      }
      appearance = next
    }
    let before = session.state.colors
    session.state.change { $0.appearance = .dark }
    #expect(session.state.colors == before)
    #expect(appearance == .dark)
    #expect(published.isEmpty)
  }

  @Test
  func `undoing the first edit restores arbitrary legacy companion colors exactly`() {
    let session = SeedThemeEditorSession(hapticFeedback: {
    })
    let source = legacyTheme
    var current = source
    session.open(spaceID: UUID(), snapshot: source, appearance: .light, systemIsDark: false) { _, next, _ in
      if let next {
        current = next
      }
    }
    session.state.setPreset(3, page: 1)
    #expect(current.seedTheme != nil)
    session.state.undo()
    #expect(current == source)
    #expect(current.seedTheme == nil)
    session.state.redo()
    #expect(current.seedTheme?.count == 3)
  }

  @Test
  func `exact legacy undo survives closing reopening and switching Spaces`() {
    let session = SeedThemeEditorSession(hapticFeedback: {
    })
    let source = legacyTheme
    let first = UUID()
    var current = source
    func openFirst() {
      session.open(spaceID: first, snapshot: current, appearance: .light, systemIsDark: false) { _, next, _ in
        if let next {
          current = next
        }
      }
    }
    openFirst()
    session.state.setPreset(3, page: 1)
    let edited = current
    session.close()
    openFirst()
    session.state.undo()
    #expect(current == source)
    session.state.redo()
    #expect(current == edited)
    session.open(spaceID: UUID(), snapshot: source, appearance: .light, systemIsDark: false) { _, _, _ in }
    openFirst()
    session.state.undo()
    #expect(current == source)
  }

  @Test
  func `texture intensity grayscale and empty state survive Codable and manager restoration`() throws {
    for count in [0, 1, 3] {
      let seed = SeedThemeSnapshot(
        hue: 0.24,
        lightness: 0.64,
        saturation: 0.01,
        primaryColorSaturation: 0,
        count: count,
        wheel: 1,
        intensity: 0.37,
        noise: 0.65,
        texture: 3,
        appearance: "dark",
        lower: 0.39,
        upper: 0.89,
        lightnessRangeIsForced: true,
      )
      let snapshot = SeedThemeAdapter.lensSnapshot(from: seed)
      let encoded = try JSONEncoder().encode(snapshot)
      let decoded = try JSONDecoder().decode(ThemeManager.ThemeSnapshot.self, from: encoded)
      let manager = ThemeManager()
      manager.restore(decoded)

      #expect(manager.snapshot() == decoded)
      #expect(manager.seedTheme?.texture == 3)
      #expect(manager.seedTheme?.primaryColorSaturation == 0)
      #expect(manager.intensity == 0.37)
      #expect(manager.noise == 0.65)
      #expect(manager.dots.count == count)
      #expect(ThemeManager.renderState(from: decoded).seedTheme == decoded.seedTheme)
    }
  }

  @Test
  func `old readers still receive complete dot and modifier fallback fields`() throws {
    let seed = SeedThemeSnapshot(hue: 0.6, lightness: 0.7, count: 3, intensity: 0.3, noise: 0.7, texture: 2)
    let snapshot = SeedThemeAdapter.lensSnapshot(from: seed)
    let data = try JSONEncoder().encode(snapshot)
    let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect((json["dots"] as? [[String: Any]])?.count == 3)
    #expect(json["intensity"] as? Double == 0.3)
    #expect(json["saturation"] as? Double == 0.3)
    #expect(json["noise"] as? Double == 0.7)
    #expect(json["coordinateSpace"] as? String == "centered")
    #expect((json["seedTheme"] as? [String: Any])?["schemaVersion"] as? Int == 1)
  }

  @Test
  func `unsupported seed theme keeps the legacy fallback readable`() throws {
    let expected = legacyTheme
    let data = try JSONEncoder().encode(expected)
    var json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    json["seedTheme"] = ["schemaVersion": 999, "count": -8]
    let decoded = try JSONDecoder().decode(
      ThemeManager.ThemeSnapshot.self,
      from: JSONSerialization.data(withJSONObject: json),
    )
    #expect(decoded == expected)
  }

  @Test
  func `Space rebinding isolates history and rejects events after dismissal`() {
    let session = SeedThemeEditorSession(hapticFeedback: {
    })
    let first = UUID()
    let second = UUID()
    var writes = [UUID]()
    session.open(spaceID: first, snapshot: legacyTheme, appearance: .light, systemIsDark: false) { id, _, _ in
      writes.append(id)
    }
    session.state.beginGesture()
    session.state.choose(CGPoint(x: 240, y: 160))
    session.open(spaceID: second, snapshot: legacyTheme, appearance: .light, systemIsDark: false) { id, _, _ in
      writes.append(id)
    }
    #expect(!session.state.canUndo)
    #expect(!session.state.isGestureActive)
    session.state.setPreset(2)
    #expect(writes.last == second)
    let count = writes.count
    session.close()
    session.state.choose(CGPoint(x: 30, y: 40))
    session.state.endGesture()
    #expect(writes.count == count)
    #expect(writes.first == first)
  }

  @Test
  func `loading a new theme clears the old seed theme and preserves legacy snapshot`() {
    let manager = ThemeManager()
    manager.restore(SeedThemeAdapter.lensSnapshot(from: SeedThemeSnapshot(count: 1, noise: 0.8, texture: 2)))
    manager.restore(legacyTheme)
    #expect(manager.seedTheme == nil)
    #expect(manager.snapshot() == legacyTheme)
    #expect(manager.renderState.seedTheme == SeedThemeSnapshot(projecting: legacyTheme))
  }

  @Test
  func `global appearance wins when opening a saved seed theme`() {
    let saved = SeedThemeAdapter.lensSnapshot(from: SeedThemeSnapshot(count: 1, appearance: "dark"))
    let reopened = SeedThemeAdapter.editorSnapshot(from: saved, appearance: .light)
    #expect(reopened.appearance == "light")
    #expect(saved.seedTheme?.appearance == "automatic")
  }

  @Test
  func `noise click stays silent while drag and intensity crossing issue haptics`() {
    var feedback = 0
    let session = SeedThemeEditorSession(hapticFeedback: { feedback += 1 })
    session.open(spaceID: UUID(), snapshot: legacyTheme, appearance: .light, systemIsDark: false) { _, _, _ in }
    session.state.updateNoise(0.3, gesture: .dialClick)
    #expect(feedback == 0)
    session.state.updateNoise(0.5, gesture: .drag)
    #expect(feedback == 1)
    session.state.endGesture()
    session.state.updateIntensity(0.8)
    #expect(feedback == 2)
  }

  @Test
  func `pad input yields full appearance and color buttons including label padding`() {
    let parent = NSView(frame: CGRect(x: 0, y: 0, width: 500, height: 500))
    let pad = SeedThemePointerView(onBegin: {
    }, onChange: { _ in }, onEnd: {
    })
    pad.frame = CGRect(x: 31, y: 47, width: 340, height: 340)
    pad.acceptsInputAt = { !SeedThemePointerFeedback.padControlContains($0) }
    parent.addSubview(pad)

    let centers = [
      CGPoint(x: 130, y: 40),
      CGPoint(x: 170, y: 40),
      CGPoint(x: 210, y: 40),
      CGPoint(x: 150, y: 308),
      CGPoint(x: 190, y: 308),
    ]
    for center in centers {
      for dx in [-15.0, 0, 15.0] {
        for dy in [-15.0, 0, 15.0] {
          let point = pad.convert(CGPoint(x: center.x + dx, y: center.y + dy), to: parent)
          #expect(pad.hitTest(point) == nil)
        }
      }
    }
    #expect(pad.hitTest(pad.convert(CGPoint(x: 80, y: 280), to: parent)) === pad)
  }

  @Test
  func `knob hover includes its white rim but never steals the overlaid controls`() {
    let selected = SeedThemeCore.Knob(id: 0, x: 0, y: 0, isSelected: true)
    let companion = SeedThemeCore.Knob(id: 1, x: 0.5, y: 0, isSelected: false)
    let knobs = [selected, companion]
    #expect(SeedThemePointerFeedback.padKnob(at: CGPoint(x: 192, y: 170), in: knobs)?.id == 0)
    #expect(SeedThemePointerFeedback.padKnob(at: CGPoint(x: 268, y: 170), in: knobs)?.id == 1)
    #expect(SeedThemePointerFeedback.padKnob(at: CGPoint(x: 194, y: 170), in: knobs) == nil)
    let underRemove = SeedThemeCore.Knob(id: 0, x: -20.0 / 170, y: 138.0 / 170, isSelected: true)
    #expect(SeedThemePointerFeedback.padKnob(at: CGPoint(x: 150, y: 308), in: [underRemove]) == nil)
  }

  @Test
  func `remove keeps the primary until the final color and undo restores modifiers`() {
    let state = SeedThemeState()
    state.setPreset(3, page: 1)
    state.change { $0.noise = 0.7; $0.texture = 2; $0.intensity = 0.3 }
    let original = state.snapshot
    let primary = state.colors[0]
    for count in [2, 1] {
      state.removeColor()
      #expect(state.values.count == count)
      #expect(state.colors[0] == primary)
      #expect(state.values.noise == 0.7)
      #expect(state.values.intensity == 0.3)
    }
    state.removeColor()
    #expect(state.colors.isEmpty)
    #expect(!state.projection.canAddColor && !state.projection.canRemoveColor)
    #expect(state.values.noise == 0 && state.values.texture == 0 && state.values.intensity == 0.8)
    state.undo(); state.undo(); state.undo()
    #expect(state.snapshot == original)
  }

  @Test
  func `sun pauses at its current phase and resumes without a jump`() {
    var clock = SeedThemeAppearanceMotion.Playback()
    #expect(clock.update(selected: true, allowsAnimation: true, appearance: .light, at: 100) == 0)
    #expect(clock.frame(at: 100.5, frameCount: 60) == 30)
    #expect(clock.update(selected: false, allowsAnimation: true, appearance: .light, at: 100.5) == 0)
    #expect(!clock.isRunning)
    #expect(clock.frame(at: 110, frameCount: 60) == 30)
    _ = clock.update(selected: true, allowsAnimation: true, appearance: .light, at: 110)
    #expect(clock.frame(at: 110.25, frameCount: 60) == 45)
    #expect(SeedThemeAppearanceMotion.sunRotation(frame: 29.5) == 22.5)
    #expect(SeedThemeAppearanceMotion.sunRotation(frame: 59.9) == 45)
  }

  @Test
  func `deselected stars finish one cycle while reselecting cancels that boundary`() {
    var clock = SeedThemeAppearanceMotion.Playback()
    _ = clock.update(selected: true, allowsAnimation: true, appearance: .dark, at: 100)
    let remaining = clock.update(selected: false, allowsAnimation: true, appearance: .dark, at: 100.5)
    #expect(remaining == 1)
    #expect(clock.frame(at: 101, frameCount: 90) == 60)
    #expect(clock.frame(at: 102, frameCount: 90) == 0)
    clock.pause(at: 101.5)
    #expect(!clock.isRunning)
    #expect(clock.frame(at: 110, frameCount: 90) == 0)
    _ = clock.update(selected: true, allowsAnimation: true, appearance: .automatic, at: 110)
    _ = clock.update(selected: false, allowsAnimation: true, appearance: .automatic, at: 110.5)
    _ = clock.update(selected: true, allowsAnimation: true, appearance: .automatic, at: 111)
    #expect(clock.frame(at: 112, frameCount: 90) == 30)
  }

  @Test
  func `hidden or reduced motion icons freeze instead of scheduling a final cycle`() {
    var clock = SeedThemeAppearanceMotion.Playback()
    _ = clock.update(selected: true, allowsAnimation: true, appearance: .automatic, at: 100)
    #expect(clock.update(selected: true, allowsAnimation: false, appearance: .automatic, at: 100.5) == 0)
    #expect(!clock.isRunning)
    #expect(clock.frame(at: 200, frameCount: 90) == 30)
    #expect(clock.update(selected: false, allowsAnimation: true, appearance: .automatic, at: 200) == 0)
    #expect(!clock.isRunning)
  }

  @Test
  func `star tracks preserve staggered keys and the original bounce overshoot`() {
    #expect(abs(SeedThemeAppearanceMotion.starScale(appearance: .dark, index: 0, frame: 27) - 0.3) < 0.00001)
    #expect(abs(SeedThemeAppearanceMotion.starScale(appearance: .dark, index: 0, frame: 50) - 1.05866) < 0.00001)
    #expect(SeedThemeAppearanceMotion.starScale(appearance: .dark, index: 1, frame: 14) == 1)
    #expect(abs(SeedThemeAppearanceMotion.starScale(appearance: .automatic, index: 2, frame: 0) - 1.22501) < 0.00001)
    #expect(SeedThemeAppearanceMotion.starScale(appearance: .dark, index: 0, frame: 22) < 0.3)
    #expect(SeedThemeAppearanceMotion.starScale(appearance: .dark, index: 0, frame: 89) == 1)
  }

  @Test
  func `noise indicator continues clockwise across maximum and minimum`() {
    var rotation = SeedThemeNoiseDialRotation(noise: 0.9)
    let samples = [(0.95, 342.0), (1.0, 360.0), (0.0, 360.0), (0.05, 378.0), (0.1, 396.0)]
    for (noise, expectedDegrees) in samples {
      let previous = rotation.degrees
      rotation.update(noise: noise)
      #expect(rotation.degrees >= previous)
      #expect(abs(rotation.degrees - expectedDegrees) < 0.00001)
    }
  }

  @Test
  func `noise indicator continues counterclockwise across minimum and maximum`() {
    var rotation = SeedThemeNoiseDialRotation(noise: 0.1)
    let samples = [(0.05, 18.0), (0.0, 0.0), (1.0, 0.0), (0.95, -18.0), (0.9, -36.0)]
    for (noise, expectedDegrees) in samples {
      let previous = rotation.degrees
      rotation.update(noise: noise)
      #expect(rotation.degrees <= previous)
      #expect(abs(rotation.degrees - expectedDegrees) < 0.00001)
    }
  }

  @Test
  func `noise indicator retains complete turns and reverses without unwinding`() {
    var rotation = SeedThemeNoiseDialRotation(noise: 0)
    for _ in 0 ..< 3 {
      for tick in 1 ... 20 {
        rotation.update(noise: Double(tick) / 20)
      }
      rotation.update(noise: 0)
    }
    #expect(abs(rotation.degrees - 1080) < 0.00001)
    rotation.update(noise: 1)
    rotation.update(noise: 0.95)
    #expect(abs(rotation.degrees - 1062) < 0.00001)
    rotation.update(noise: 1)
    #expect(abs(rotation.degrees - 1080) < 0.00001)
    let reopened = SeedThemeNoiseDialRotation(noise: 1)
    #expect(reopened.degrees == 360)
    #expect(abs(rotation.degrees.truncatingRemainder(dividingBy: 360)) < 0.00001)
  }

  @Test
  func `noise seam drag keeps normalized persistence haptics and one undo boundary`() throws {
    var haptics = 0
    let session = SeedThemeEditorSession(hapticFeedback: { haptics += 1 })
    var saved = legacyTheme
    session.open(spaceID: UUID(), snapshot: saved, appearance: .light, systemIsDark: false) { _, theme, _ in
      if let theme {
        saved = theme
      }
    }
    session.state.updateNoise(0.9, gesture: .dialClick)
    let before = saved
    var rotation = SeedThemeNoiseDialRotation(noise: session.state.values.noise)
    for fraction in [0.95, 0.99, 0.01, 0.05] {
      let radians = fraction * 2 * Double.pi - Double.pi / 2
      let point = SeedThemeCore.Point(x: 40 + cos(radians) * 32, y: 40 + sin(radians) * 32)
      session.state.updateNoise(SeedThemeCore.noiseFactor(at: point, dimension: 80), gesture: .drag)
      rotation.update(noise: session.state.values.noise)
    }
    session.state.endGesture()
    #expect(abs(rotation.degrees - 378) < 0.00001)
    #expect(session.state.values.noise == 0.05)
    #expect(saved.seedTheme?.noise == 0.05)
    #expect(haptics > 0)
    let decoded = try JSONDecoder().decode(ThemeManager.ThemeSnapshot.self, from: JSONEncoder().encode(saved))
    #expect(decoded == saved)
    session.state.undo()
    #expect(saved == before)
    session.state.redo()
    #expect(saved == decoded)
  }

  private var legacyTheme: ThemeManager.ThemeSnapshot {
    .init(
      coordinateSpace: "centered",
      dots: [
        .init(baseHex: "#794920", x: 0.15, y: 0.08, shade: 1, mode: "explicit-lightness"),
        .init(baseHex: "#A2C830", x: -0.2, y: 0.3, shade: 0.7, mode: "standard"),
        .init(baseHex: "#6A3B82", x: 0.3, y: -0.2, shade: 1, mode: "standard"),
      ],
      intensity: 0.5,
      noise: 0.1,
      activeDotIndex: 0,
      harmony: "analogous",
      lightness: 30,
    )
  }
}
