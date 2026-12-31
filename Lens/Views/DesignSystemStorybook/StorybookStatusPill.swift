import DesignTokens
import SwiftUI

#if DEBUG
struct StorybookStatusPill: View {
  let title: String
  let systemImage: String
  let color: Color

  @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor

  var body: some View {
    HStack(spacing: AppLayout.Padding.xs) {
      Image(systemName: differentiateWithoutColor ? systemImage : "circle.fill")
        .font(.system(size: differentiateWithoutColor ? AppLayout.IconSize.sm : 8))
        .foregroundStyle(color)
        .frame(width: AppLayout.IconSize.sm, height: AppLayout.IconSize.sm)

      Text(title)
        .font(.lensSubtextMedium)
        .foregroundStyle(Color.lensTextSecondary)
    }
    .padding(.horizontal, AppLayout.Padding.sm)
    .padding(.vertical, AppLayout.Padding.xs)
    .background(Color.lensFillNeutralWeak, in: Capsule())
    .overlay {
      Capsule()
        .stroke(Color.lensBorderDefault, lineWidth: 1)
    }
  }
}
#endif
