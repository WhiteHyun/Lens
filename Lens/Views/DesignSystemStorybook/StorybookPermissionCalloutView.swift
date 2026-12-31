import ButtonsUI
import DesignTokens
import SwiftUI

#if DEBUG
struct StorybookPermissionCalloutView: View {
  let systemImage: String
  let title: String
  let detail: String
  let buttonTitle: String
  let tint: Color

  var body: some View {
    HStack(alignment: .center, spacing: AppLayout.Padding.md) {
      Image(systemName: systemImage)
        .font(.system(size: AppLayout.IconSize.lg))
        .foregroundStyle(tint)
        .symbolRenderingMode(.hierarchical)
        .frame(width: 36, height: 36)
        .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: AppLayout.CornerRadius.md))

      VStack(alignment: .leading, spacing: AppLayout.Padding.xs) {
        Text(title)
          .font(.lensTitleXSmall)
          .foregroundStyle(Color.lensTextStrong)
        Text(detail)
          .font(.lensSubtextLarge)
          .foregroundStyle(Color.lensTextSecondary)
          .fixedSize(horizontal: false, vertical: true)
      }

      Spacer(minLength: AppLayout.Padding.md)

      Button(buttonTitle, action: {
      })
      .buttonStyle(.lens(size: .medium, tone: .ink, variant: .weak))
    }
    .padding(AppLayout.Padding.lg)
    .background(Color.lensBackgroundFloated, in: RoundedRectangle(cornerRadius: AppLayout.CornerRadius.lg))
    .overlay {
      RoundedRectangle(cornerRadius: AppLayout.CornerRadius.lg)
        .stroke(Color.lensBorderDefault, lineWidth: 1)
    }
  }
}
#endif
