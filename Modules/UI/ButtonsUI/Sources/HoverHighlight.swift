import DesignTokens
import MotionUI
import SwiftUI

private struct HoverHighlight: ViewModifier {
  let cornerRadius: CGFloat
  let isActive: Bool
  @Environment(\.isEnabled) private var isEnabled
  @State private var isHovering = false

  func body(content: Content) -> some View {
    let show = isActive && isEnabled && isHovering
    content
      .background {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
          .fill(Color.lensFillHover)
          .opacity(show ? 1 : 0)
      }
      .onHover { isHovering = $0 }
      .animation(.lensHover, value: show)
  }
}

extension View {
  public func hoverHighlight(
    cornerRadius: CGFloat = AppLayout.CornerRadius.md,
    isActive: Bool = true,
  ) -> some View {
    modifier(HoverHighlight(cornerRadius: cornerRadius, isActive: isActive))
  }
}
