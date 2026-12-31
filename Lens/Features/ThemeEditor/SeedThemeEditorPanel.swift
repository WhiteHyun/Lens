import AppKit
import SwiftUI
import TooltipUI

struct SeedThemeEditorPanel: View {
  let state: SeedThemeState
  var usesNativeChrome = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var padDrag: SeedThemePadDragInput?
  @State private var isKnobHovered = false

  private var ink: Color {
    state.isDark ? .white : .black
  }

  var body: some View {
    ZStack(alignment: .topLeading) {
      Color.clear
      if !usesNativeChrome {
        panelFill
      }
      colorPad.frame(width: 340, height: 340).offset(x: 8, y: 8)
      SeedThemePresetRow(state: state, ink: ink)
        .frame(width: 324, height: 32).offset(x: 16, y: 364)
      SeedThemeWaveSlider(state: state)
        .frame(width: 224, height: 44).offset(x: 18, y: 430)
      SeedThemeNoiseDial(state: state)
        .frame(width: 80, height: 80).offset(x: 258, y: 412)
    }
    .frame(width: 356, height: 508)
    .modifier(SeedThemePanelChrome(
      usesNativeChrome: usesNativeChrome,
      ink: ink,
      borderOpacity: state.isDark ? 0.12 : 0.22,
    ))
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Theme Editor")
    .accessibilityIdentifier("theme-editor")
    .animation(reduceMotion ? nil : SeedThemeTransition.colorPresence, value: state.values.count > 0)
  }

  private var panelFill: some View {
    let neutral = state.values.count == 0
    let hue = state.values.hue
    let tint = min(1, state.colorSaturation / 0.8161980047509831)
    let lightTop = SeedThemeColor.rgb(hue: hue + 3.25 / 360, saturation: tint, lightness: 0.906)
    let lightBottom = SeedThemeColor.rgb(hue: hue - 7.55 / 360, saturation: tint, lightness: 0.916)
    let darkTop = SeedThemeColor.rgb(hue: hue, saturation: tint * 0.65, lightness: 0.25)
    let darkBottom = SeedThemeColor.rgb(hue: hue - 8 / 360, saturation: tint * 0.65, lightness: 0.32)
    let a = state.isDark ? darkTop : lightTop
    let b = state.isDark ? darkBottom : lightBottom
    return LinearGradient(
      colors: neutral
        ? [Color(white: state.isDark ? 0.15 : 0.96)]
        : [
          Color(.sRGB, red: a.0, green: a.1, blue: a.2),
          Color(.sRGB, red: b.0, green: b.1, blue: b.2),
        ],
      startPoint: .top,
      endPoint: .bottom,
    )
  }

  private var colorPad: some View {
    let feedback = SeedThemeTransition.controlEmphasis(isEmphasized: isKnobHovered)
    let projection = state.projection
    let colors = state.colors
    return ZStack {
      RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.primary.opacity(0.05))
      SeedThemePadGrid(ink: ink)

      ForEach(projection.knobs, id: \.id) { knob in
        Circle().fill(.white)
          .frame(width: knob.isSelected ? 45 : 27, height: knob.isSelected ? 45 : 27)
          .overlay(Circle().fill(SeedThemeColor.p3(colors[knob.id], saturation: state.colorSaturation))
            .padding(knob.isSelected ? 5 : 3))
          .shadow(color: ink.opacity(0.05), radius: feedback.shadowRadius, y: feedback.shadowY)
          .scaleEffect(feedback.scale)
          .animation(reduceMotion ? nil : SeedThemeTransition.controlEmphasis, value: isKnobHovered)
          .position(x: 170 + knob.x * 170, y: 170 + knob.y * 170)
          .animation(
            reduceMotion ? nil : SeedThemeTransition.knobPosition(isDragging: state.isGestureActive),
            value: state.values,
          )
          .allowsHitTesting(false)
      }
      SeedThemePointerSurface(onBegin: state.beginGesture, onChange: { point in
        state.choose(padDrag?.colorPoint(for: point) ?? point)
      }, onEnd: {
        state.endGesture()
        padDrag = nil
      }, onBeginAt: { point in
        let hit = SeedThemePointerFeedback.padKnob(at: point, in: state.projection.knobs)
        padDrag = SeedThemePadDragInput(pointerAtBegin: point, knobCenterAtBegin: hit.map {
          CGPoint(x: 170 + $0.x * 170, y: 170 + $0.y * 170)
        })
      }, acceptsInputAt: { !SeedThemePointerFeedback.padControlContains($0) }, onHover: { point in
        let next = point.map { SeedThemePointerFeedback.padKnob(at: $0, in: state.projection.knobs) != nil } ?? false
        if isKnobHovered != next {
          isKnobHovered = next
        }
      }, hoverCursor: { point in
        SeedThemePointerFeedback.padKnob(at: point, in: state.projection.knobs) == nil ? .arrow : .openHand
      })
      .accessibilityLabel("Color pad")
      .accessibilityValue(
        "\(state.values.count) colors, hue \(Int((state.values.hue * 360).rounded()))°, lightness \(Int((state.values.lightness * 100).rounded()))%"
      )

      HStack(spacing: 8) {
        appearanceButton(.automatic, label: String(localized: "Automatic appearance"))
        appearanceButton(.light, label: String(localized: "Light appearance"))
        appearanceButton(.dark, label: String(localized: "Dark appearance"))
      }.position(x: 170, y: 40)

      HStack(spacing: 8) {
        controlButton(
          String(localized: "Remove"),
          symbol: "minus",
          enabled: projection.canRemoveColor,
          action: state.removeColor,
        )
        controlButton(
          String(localized: "Add"),
          symbol: "plus",
          enabled: projection.canAddColor,
          action: state.addColor,
        )
      }.position(x: 170, y: 308)
      if state.values.count == 0 {
        Text("Tap to pick a color for this space")
          .font(.system(size: 13, weight: .semibold)).foregroundStyle(ink.opacity(0.7))
          .allowsHitTesting(false)
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Color pad")
    .accessibilityValue(
      "\(state.values.count) colors, hue \(Int((state.values.hue * 360).rounded()))°, lightness \(Int((state.values.lightness * 100).rounded()))%"
    )
  }

  private func appearanceButton(_ appearance: SeedThemeCore.ResolvedAppearance, label: String) -> some View {
    Button { state.change { $0.appearance = appearance } } label: {
      SeedThemeAppearanceIcon(
        appearance: appearance,
        isSelected: state.values.appearance == appearance,
        isPresented: state.isEditorOpen,
        color: ink,
      )
      .opacity(0.5).frame(width: 32, height: 32)
      .background(
        state.values.appearance == appearance ? Color.secondary.opacity(0.2) : .clear,
        in: RoundedRectangle(cornerRadius: 8, style: .continuous),
      )
      .contentShape(Rectangle())
    }.buttonStyle(SeedThemeControlButtonStyle(hoverStyleEnabled: !isKnobHovered && !state.isGestureActive))
      .lensTooltip(verbatim: label).accessibilityLabel(label)
      .accessibilityValue(state.values.appearance == appearance ? "Selected" : "")
  }

  private func controlButton(_ label: String, symbol: String, enabled: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: symbol).font(.system(size: 16, weight: .semibold))
        .foregroundStyle(ink.opacity(enabled ? 0.48 : 0.18)).frame(width: 32, height: 32)
        .contentShape(Rectangle())
    }
    .buttonStyle(SeedThemeControlButtonStyle(
      hoverStyleEnabled: !isKnobHovered && !state.isGestureActive
    ))
    .disabled(!enabled).accessibilityLabel(label).lensTooltip(verbatim: label)
  }
}

private struct SeedThemePadGrid: View {
  let ink: Color

  private static let dots = Path { path in
    for row in 0 ... 80 {
      for column in 0 ... 80 {
        let x = Double(column) * 4.2553 + 1.7984
        let y = Double(row) * 4.2447 + 1.2737
        path.addEllipse(in: CGRect(x: x - 0.415, y: y - 0.415, width: 0.83, height: 0.83))
      }
    }
  }

  var body: some View {
    Canvas { context, _ in
      context.fill(Self.dots, with: .color(ink.opacity(0.4)))
    }
    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    .allowsHitTesting(false)
  }
}

private struct SeedThemePresetRow: View {
  let state: SeedThemeState
  let ink: Color
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    HStack(spacing: 0) {
      pageButton(previous: true).frame(width: 16)
      Spacer(minLength: 12)
      HStack(spacing: 5.5) {
        ForEach(0 ..< 5) { page in
          HStack(spacing: 5.5) {
            ForEach(0 ..< 9) { index in
              Button { state.setPreset(index, page: page) } label: {
                presetFill(index, page: page)
                  .overlay(Circle().strokeBorder(.black.opacity(0.12), lineWidth: 2))
                  .frame(width: 24, height: 24)
              }.buttonStyle(SeedThemePillButtonStyle())
                .accessibilityLabel("Preset \(page + 1), color \(index + 1)")
            }
          }
          .accessibilityHidden(page != state.presetPage)
          .allowsHitTesting(page == state.presetPage)
        }
      }
      .fixedSize()
      .offset(x: -Double(state.presetPage) * 265.5)
      .frame(width: 260, height: 44, alignment: .leading)
      .padding(.horizontal, 4)
      .contentShape(Rectangle())
      .clipped()
      .padding(.horizontal, -4)
      .animation(reduceMotion ? nil : SeedThemeTransition.presetPage, value: state.presetPage)
      Spacer(minLength: 12)
      pageButton(previous: false).frame(width: 16)
    }
  }

  @ViewBuilder
  private func presetFill(_ index: Int, page: Int) -> some View {
    let preset = SeedThemeState.presets(page: page)[index]
    if page == 1 {
      let hsl = preset.hsl
      LinearGradient(
        colors: [
          preset.color,
          SeedThemeColor.p3(
            .init(hue: SeedThemeState.wrap(hsl.hue + 40 / 360), lightness: hsl.lightness),
            saturation: hsl.saturation,
          ),
          SeedThemeColor.p3(
            .init(hue: SeedThemeState.wrap(hsl.hue - 40 / 360), lightness: hsl.lightness),
            saturation: hsl.saturation,
          ),
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing,
      )
      .opacity(0.85).clipShape(Circle())
    } else {
      Circle().fill(preset.color)
    }
  }

  private func pageButton(previous: Bool) -> some View {
    let disabled = previous ? state.presetPage == 0 : state.presetPage == 4
    return Button { state.presetPage += previous ? -1 : 1 } label: {
      Image(systemName: previous ? "chevron.left" : "chevron.right")
        .font(.system(size: 16, weight: .medium)).foregroundStyle(ink.opacity(disabled ? 0.17 : 0.48))
        .frame(width: 16, height: 32)
    }.buttonStyle(SeedThemeControlButtonStyle()).disabled(disabled)
      .accessibilityLabel(previous ? "Move to previous preset page." : "Move to next preset page.")
  }
}

private struct SeedThemePanelChrome: ViewModifier {
  let usesNativeChrome: Bool
  let ink: Color
  let borderOpacity: Double

  func body(content: Content) -> some View {
    if usesNativeChrome {
      content
    } else {
      content.clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
          .strokeBorder(ink.opacity(borderOpacity), lineWidth: 0.5))
    }
  }
}

private struct SeedThemeWaveSlider: View {
  let state: SeedThemeState
  let isDark: Bool
  let value: Double
  let enabled: Bool
  @State private var isThumbHovered = false
  @State private var isDragging = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  init(state: SeedThemeState) {
    self.state = state
    isDark = state.isDark
    value = state.values.intensity
    enabled = state.canEditModifiers
  }

  private var ink: Color {
    isDark ? .white : .black
  }

  private var emphasized: Bool {
    enabled && (isThumbHovered || isDragging)
  }

  var body: some View {
    let thumb = SeedThemeSinePresentation.thumbSize(value: value)
    let center = SeedThemeSinePresentation.thumbCenter(value: value)
    let feedback = SeedThemeTransition.controlEmphasis(isEmphasized: emphasized)
    ZStack(alignment: .leading) {
      Capsule().fill(ink.opacity(0.15)).frame(height: 16).opacity(0.5)
      wave(opacity: 0.15)
      wave(opacity: isDark ? 0.45 : 0.30)
        .mask(alignment: .leading) {
          Rectangle().frame(width: max(0, SeedThemeSinePresentation.foregroundClipWidth(value: value)), height: 44)
        }
        .opacity(enabled ? 1 : 0)
      Capsule().fill(.white).frame(width: thumb.width, height: thumb.height)
        .shadow(color: ink.opacity(0.05), radius: feedback.shadowRadius, y: feedback.shadowY)
        .scaleEffect(feedback.scale)
        .animation(reduceMotion ? nil : SeedThemeTransition.controlEmphasis, value: emphasized)
        .position(center)
        .opacity(enabled ? 1 : 0)
    }
    .overlay(SeedThemePointerSurface(
      onBegin: { state.beginGesture(); isDragging = true },
      onChange: { point in
        guard state.canEditModifiers else { return }
        let next = min(max((point.x - 8) / 208, 0), 1)
        if abs(next - state.values.intensity) >= 0.001 {
          state.updateIntensity(next)
        }
      },
      onEnd: { state.endGesture(); isDragging = false },
      updatesOnMouseUp: false,
      isEnabled: enabled,
      coordinateOffset: SeedThemePointerFeedback.sineCoordinateOffset,
      acceptsInputAt: { SeedThemePointerFeedback.sineThumbContains($0, value: value) },
      onHover: { point in
        let next = point.map { SeedThemePointerFeedback.sineThumbContains($0, value: value) } ?? false
        if isThumbHovered != next {
          isThumbHovered = next
        }
      },
      hoverCursor: { SeedThemePointerFeedback.sineThumbContains($0, value: value) ? .openHand : .arrow },
      onEndAt: { point in
        isThumbHovered = SeedThemePointerFeedback.sineEndContains(pointerX: point.x, value: state.values.intensity)
      },
      cursorAfterEnd: { point in
        SeedThemePointerFeedback.sineEndContains(pointerX: point.x, value: state.values.intensity) ? .openHand : .arrow
      },
    )
    .frame(height: SeedThemePointerFeedback.sineTrackingHeight))
    .accessibilityElement(children: .ignore).accessibilityLabel("Intensity")
    .accessibilityValue("\(Int((value * 100).rounded()))%")
    .accessibilityAdjustableAction { direction in
      guard state.canEditModifiers else { return }
      state.updateIntensity(state.values.intensity + (direction == .increment ? 0.1 : -0.1))
      state.endGesture()
    }
  }

  private func wave(opacity: Double) -> some View {
    Canvas { context, _ in
      let points = (try? SeedThemeCore.sineWave(
        from: 8,
        through: 216,
        by: 0.5,
        divisor: 38 / (2 * .pi),
        amplitude: -SeedThemeSinePresentation.waveAmplitude(value: value),
        phase: -8 * (2 * .pi) / 38,
        baseline: 22,
      )) ?? []
      var path = Path()
      for (index, point) in points.enumerated() {
        if index == 0 {
          path.move(to: CGPoint(x: point.x, y: point.y))
        } else {
          path.addLine(to: CGPoint(x: point.x, y: point.y))
        }
      }
      context.stroke(
        path,
        with: .color(ink.opacity(opacity)),
        style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round),
      )
    }
  }
}

private struct SeedThemeControlButtonStyle: ButtonStyle {
  var hoverStyleEnabled = false
  @Environment(\.isEnabled) private var isEnabled
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var isHovered = false

  func makeBody(configuration: Configuration) -> some View {
    let hover = SeedThemeTransition.buttonHoverIsActive(
      isHovered: isHovered,
      hoverStyleEnabled: hoverStyleEnabled,
      isEnabled: isEnabled,
    )
    return configuration.label
      .scaleEffect(SeedThemeTransition.buttonPressScale(isPressed: configuration.isPressed))
      .animation(reduceMotion ? nil : SeedThemeTransition.buttonPress, value: configuration.isPressed)
      .background(hover ? Color.secondary.opacity(0.2) : .clear, in: RoundedRectangle(cornerRadius: 8))
      .scaleEffect(SeedThemeTransition.buttonHoverScale(isActive: hover))
      .animation(reduceMotion ? nil : SeedThemeTransition.buttonHover, value: hover)
      .onHover { isHovered = $0 }
  }
}

private struct SeedThemePillButtonStyle: ButtonStyle {
  @State private var isHovered = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .scaleEffect(SeedThemeTransition.colorPillScale(isPressed: configuration.isPressed, isHovered: isHovered))
      .animation(reduceMotion ? nil : SeedThemeTransition.colorPillHover, value: isHovered)
      .animation(reduceMotion ? nil : SeedThemeTransition.colorPillHover, value: configuration.isPressed)
      .onHover { isHovered = $0 }
  }
}

private struct SeedThemeNoiseDial: View {
  let state: SeedThemeState
  let ink: Color
  let noise: Double
  let texture: Int
  let enabled: Bool
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var isIndicatorHovered = false
  @State private var indicatorRotation: SeedThemeNoiseDialRotation

  init(state: SeedThemeState) {
    self.state = state
    ink = state.isDark ? .white : .black
    noise = state.values.noise
    texture = state.values.texture
    enabled = state.canEditModifiers
    _indicatorRotation = State(initialValue: SeedThemeNoiseDialRotation(noise: noise))
  }

  var body: some View {
    let feedback = SeedThemeTransition.controlEmphasis(isEmphasized: isIndicatorHovered && enabled)
    ZStack {
      Canvas { context, _ in
        for index in 0 ..< 20 {
          let angle = Double(index) / 20 * 2 * .pi - .pi / 2
          let point = CGPoint(x: 40 + cos(angle) * 32, y: 40 + sin(angle) * 32)
          context.fill(
            Path(ellipseIn: CGRect(x: point.x - 2.5, y: point.y - 2.5, width: 5, height: 5)),
            with: .color(ink.opacity(noise > 0 && Double(index) / 20 < noise ? 0.48 : 0.15)),
          )
        }
      }
      Image(decorative: SeedThemeTextures.knobImage(for: texture), scale: 2)
        .resizable()
        .opacity(SeedThemeTextures.knobOpacity)
        .scaleEffect(SeedThemeTextures.knobScale)
        .frame(width: 41, height: 41)
        .clipShape(Circle())
        .opacity(noise > 0 ? 1 : 0)
        .allowsHitTesting(false)
      Circle().strokeBorder(ink.opacity(0.15), lineWidth: 1).frame(width: 41, height: 41)
      Capsule().fill(.white).frame(width: 8, height: 16)
        .shadow(color: ink.opacity(0.05), radius: feedback.shadowRadius, y: feedback.shadowY)
        .scaleEffect(feedback.scale)
        .animation(reduceMotion ? nil : SeedThemeTransition.controlEmphasis, value: isIndicatorHovered)
        .offset(y: -32).rotationEffect(.degrees(indicatorRotation.degrees))
        .animation(reduceMotion ? nil : SeedThemeTransition.noiseDialIndicator, value: indicatorRotation.degrees)
        .opacity(enabled ? 1 : 0)
      SeedThemePointerSurface(
        onBegin: state.beginGesture,
        onChange: { point in
          guard state.canEditModifiers else { return }
          state.updateNoise(SeedThemeCore.noiseFactor(at: .init(x: point.x, y: point.y), dimension: 80), gesture: .drag)
        },
        onEnd: state.endGesture,
        updatesOnMouseUp: false,
        isEnabled: enabled,
        acceptsInputAt: { !SeedThemePointerFeedback.noiseCenterContains($0) },
        onHover: { point in
          let next = point.map { SeedThemePointerFeedback.noiseIndicatorContains($0, noise: state.values.noise) } ?? false
          if isIndicatorHovered != next {
            isIndicatorHovered = next
          }
        },
        hoverCursor: { SeedThemePointerFeedback.noiseCursor(at: $0, noise: state.values.noise) },
        minimumDragDistance: 10,
        onTap: { point in
          state.updateNoise(
            SeedThemeCore.noiseFactor(at: .init(x: point.x, y: point.y), dimension: 80),
            gesture: .dialClick,
          )
        },
      )
      Button(action: state.cycleNoiseTexture) {
        Circle().fill(.clear).frame(width: 40, height: 40).contentShape(Circle())
      }
      .buttonStyle(.plain).accessibilityLabel("Cycle noise texture").lensTooltip("Cycle noise texture")
      .disabled(!enabled)
    }
    .onChange(of: noise) { _, noise in
      indicatorRotation.update(noise: noise)
    }
    .accessibilityElement(children: .contain).accessibilityLabel("Noise")
    .accessibilityValue("\(Int((noise * 100).rounded()))%")
    .accessibilityAdjustableAction { direction in
      guard state.canEditModifiers else { return }
      state.updateNoise(state.values.noise + (direction == .increment ? 0.1 : -0.1), gesture: .scrollWheel)
    }
  }
}

extension EnvironmentValues {
  @Entry var seedThemeIsStaticRender: Bool = false
}
