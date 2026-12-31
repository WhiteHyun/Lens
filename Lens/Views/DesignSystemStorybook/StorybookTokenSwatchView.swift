import DesignTokens
import SwiftUI

#if DEBUG
struct StorybookTokenSwatchView: View {
  let title: String
  let value: String
  let color: Color
  let usage: String

  var body: some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.sm) {
      RoundedRectangle(cornerRadius: AppLayout.CornerRadius.md)
        .fill(color)
        .frame(height: 54)
        .overlay {
          RoundedRectangle(cornerRadius: AppLayout.CornerRadius.md)
            .stroke(Color.lensBorderDefault, lineWidth: 1)
        }

      VStack(alignment: .leading, spacing: AppLayout.Padding.xxs) {
        Text(title)
          .font(.lensLabelMedium)
          .foregroundStyle(Color.lensTextPrimary)
        Text(value)
          .font(.appMonoSmall)
          .foregroundStyle(Color.lensTextSecondary)
        Text(usage)
          .font(.lensSubtextSmall)
          .foregroundStyle(Color.lensTextSecondary)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .padding(AppLayout.Padding.md)
    .background(Color.lensBackgroundFloated, in: RoundedRectangle(cornerRadius: AppLayout.CornerRadius.lg))
    .overlay {
      RoundedRectangle(cornerRadius: AppLayout.CornerRadius.lg)
        .stroke(Color.lensBorderDefault, lineWidth: 1)
    }
  }
}
#endif
