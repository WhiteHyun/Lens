import DesignTokens
import MotionUI
import SwiftUI

public struct LensButtonStyle: ButtonStyle {
  public enum Size {
    case compact
    case small
    case medium
    case large
    case extraLarge

    public var height: CGFloat {
      switch self {
      case .compact: 28
      case .small: 32
      case .medium: 38
      case .large: 48
      case .extraLarge: 56
      }
    }

    public var horizontalPadding: CGFloat {
      switch self {
      case .compact: 10
      case .small: 12
      case .medium: 14
      case .large: 16
      case .extraLarge: 20
      }
    }

    public var shape: RoundedRectangle {
      switch self {
      case .compact: RoundedRectangle(cornerRadius: AppLayout.CornerRadius.lg, style: .continuous)
      case .small, .medium, .large, .extraLarge: RoundedRectangle(cornerRadius: 10, style: .continuous)
      }
    }

    public var font: Font {
      switch self {
      case .compact: .appBody.weight(.medium)
      case .small: .lensLabelSmall
      case .medium, .large: .lensLabelMedium
      case .extraLarge: .lensLabelLarge
      }
    }
  }

  public enum Tone {
    case ink
    case danger
    case warning
  }

  public enum Variant {
    case fill
    case weak
  }

  public struct Colors: Equatable {
    public var background: Color
    public var foreground: Color
  }

  public let size: Size
  public let tone: Tone
  public let variant: Variant

  public func makeBody(configuration: Configuration) -> some View {
    LensButtonBody(style: self, configuration: configuration)
  }

  public static func colors(tone: Tone, variant: Variant, scheme: ColorScheme, isHovered: Bool) -> Colors {
    switch (tone, variant) {
    case (.ink, .fill):
      Colors(
        background: LensInk.primaryFill(hovered: isHovered, scheme: scheme),
        foreground: LensInk.panel(scheme),
      )

    case (.ink, .weak):
      Colors(
        background: LensInk.quietFill(hovered: isHovered, scheme: scheme),
        foreground: LensInk.color(scheme: scheme),
      )

    case (.danger, .fill):
      Colors(background: .lensFillDanger, foreground: .lensTextOnFill)

    case (.danger, .weak):
      Colors(background: .lensFillDangerWeak, foreground: .lensTextDanger)

    case (.warning, .fill):
      Colors(background: .lensFillWarning, foreground: .lensTextOnWarningFill)

    case (.warning, .weak):
      Colors(background: .lensFillWarningWeak, foreground: .lensTextWarning)
    }
  }
}

extension LensButtonStyle {
  public static func tone(_ tone: Tone, variant: Variant, role: ButtonRole?) -> Tone {
    role == .destructive && variant == .weak ? .danger : tone
  }
}

extension EnvironmentValues {
  @Entry fileprivate var ignoresActivatingClick = false
}

extension View {
  public func buttonsIgnoreActivatingClick() -> some View {
    environment(\.ignoresActivatingClick, true)
  }

  public func ignoresActivatingClickInSheet() -> some View {
    modifier(ActivatingClickRule())
  }
}

private struct ActivatingClickRule: ViewModifier {
  @Environment(\.ignoresActivatingClick) private var ignoresActivatingClick

  var alwaysWaits = false

  func body(content: Content) -> some View {
    content.allowsWindowActivationEvents(ignoresActivatingClick || alwaysWaits ? false : nil)
  }
}

private struct LensButtonBody: View {
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.isEnabled) private var isEnabled
  @State private var isHovered = false

  let style: LensButtonStyle
  let configuration: ButtonStyleConfiguration

  var body: some View {
    let size = style.size
    let tone = LensButtonStyle.tone(style.tone, variant: style.variant, role: configuration.role)
    let colors = LensButtonStyle.colors(
      tone: tone,
      variant: style.variant,
      scheme: colorScheme,
      isHovered: isHovered && isEnabled,
    )
    configuration.label
      .font(size.font)
      .foregroundStyle(colors.foreground)
      .lineLimit(1)
      .padding(.horizontal, size.horizontalPadding)
      .frame(minHeight: size.height)
      .background(colors.background, in: size.shape)
      .overlay {
        if configuration.isPressed {
          size.shape.fill(LensInk.pressedOverlay(
            onInkFill: tone == .ink && style.variant == .fill,
            scheme: colorScheme,
          ))
        }
      }
      .hoverHighlight(
        cornerRadius: size.shape.cornerSize.width,
        isActive: tone == .danger && style.variant == .weak && isEnabled,
      )
      .opacity(isEnabled ? 1 : 0.42)
      .contentShape(size.shape)
      .modifier(ActivatingClickRule(alwaysWaits: tone == .danger))
      .onHover { isHovered = $0 }
      .animation(.lensHover, value: isHovered)
  }
}

extension ButtonStyle where Self == LensButtonStyle {
  public static var lensQuiet: LensButtonStyle {
    LensButtonStyle(size: .compact, tone: .ink, variant: .weak)
  }

  public static var lensPrimary: LensButtonStyle {
    LensButtonStyle(size: .compact, tone: .ink, variant: .fill)
  }

  public static var lensDanger: LensButtonStyle {
    LensButtonStyle(size: .compact, tone: .danger, variant: .weak)
  }

  public static func lens(
    size: LensButtonStyle.Size = .medium,
    tone: LensButtonStyle.Tone = .ink,
    variant: LensButtonStyle.Variant = .fill,
  ) -> LensButtonStyle {
    LensButtonStyle(size: size, tone: tone, variant: variant)
  }
}
