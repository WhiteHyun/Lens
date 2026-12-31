import SwiftUI

public enum LensInk {
  public static func color(_ opacity: Double = 1, scheme: ColorScheme) -> Color {
    (scheme == .dark ? Color.white : Color.black).opacity(opacity)
  }

  public static func panel(_ scheme: ColorScheme) -> Color {
    scheme == .dark ? darkPanel : .white
  }

  public static func primaryFill(hovered: Bool, scheme: ColorScheme) -> Color {
    color(hovered ? 0.92 : 0.85, scheme: scheme)
  }

  public static func quietFill(hovered: Bool, scheme: ColorScheme) -> Color {
    color(hovered ? 0.2 : 0.08, scheme: scheme)
  }

  public static func pressedOverlay(onInkFill: Bool, scheme: ColorScheme) -> Color {
    onInkFill ? panel(scheme).opacity(0.2) : color(0.08, scheme: scheme)
  }

  public static let destructive: Color = .init(red: 0xCE / 255, green: 0x28 / 255, blue: 0x1F / 255)

  static let darkPanel: Color = .init(red: 0x1C / 255, green: 0x1C / 255, blue: 0x1C / 255)
}
