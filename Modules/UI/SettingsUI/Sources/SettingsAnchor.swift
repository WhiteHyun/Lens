import DesignTokens
import SwiftUI

extension EnvironmentValues {
  @Entry public var settingsDestination: SettingsDestination?
  @Entry public var arrivingSetting: SettingsDestination?
}

struct SettingsRowStyle: LabeledContentStyle {
  func makeBody(configuration: Configuration) -> some View {
    HStack(spacing: 16) {
      configuration.label
      Spacer(minLength: 12)
      configuration.content
    }
    .frame(maxWidth: .infinity)
  }
}

private struct SettingsAnchor: ViewModifier {
  @Environment(\.settingsDestination) private var revealed
  let destination: SettingsDestination

  func body(content: Content) -> some View {
    content
      .transformAnchorPreference(key: RevealedSettingBounds.self, value: .bounds) { bounds, anchor in
        if revealed == destination {
          bounds = anchor
        }
      }
      .id(destination)
  }
}

private struct SettingRevealed: ViewModifier {
  @Environment(\.arrivingSetting) private var arriving
  let action: (SettingsDestination) -> Void

  func body(content: Content) -> some View {
    content.onChange(of: arriving, initial: true) { _, setting in setting.map(action) }
  }
}

private struct RevealedSettingBounds: PreferenceKey {
  static var defaultValue: Anchor<CGRect>? {
    nil
  }

  static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
    value = value ?? nextValue()
  }
}

private struct RevealedSettingHighlight: View {
  let bounds: Anchor<CGRect>?

  var body: some View {
    GeometryReader { proxy in
      if let bounds {
        let frame = proxy[bounds].insetBy(dx: -Self.bleed, dy: -Self.bleed)
        RoundedRectangle(cornerRadius: AppLayout.CornerRadius.lg, style: .continuous)
          .fill(Color.accentColor.opacity(0.10))
          .strokeBorder(Color.accentColor.opacity(0.5), lineWidth: 1)
          .frame(width: frame.width, height: frame.height)
          .offset(x: frame.minX, y: frame.minY)
      }
    }
  }

  private static let bleed: CGFloat = 6
}

extension View {
  public func settingsAnchor(_ destination: SettingsDestination) -> some View {
    modifier(SettingsAnchor(destination: destination))
  }

  public func onSettingRevealed(perform action: @escaping (SettingsDestination) -> Void) -> some View {
    modifier(SettingRevealed(action: action))
  }

  public func revealedSettingHighlight() -> some View {
    backgroundPreferenceValue(RevealedSettingBounds.self) { bounds in
      RevealedSettingHighlight(bounds: bounds)
    }
  }
}
