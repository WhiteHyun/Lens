import ButtonsUI
import SwiftUI

extension View {
  func glyphTarget(in spacing: CGFloat) -> some View {
    modifier(GlyphTarget(spacing: spacing))
  }
}

private struct GlyphTarget: ViewModifier {
  let spacing: CGFloat
  @Environment(\.isEnabled) private var isEnabled

  func body(content: Content) -> some View {
    content
      .frame(width: 22, height: 22)
      .hoverHighlight(isActive: isEnabled)
      .contentShape(Rectangle())
      .padding(.horizontal, -spacing / 2)
      .padding(.vertical, -4)
  }
}
