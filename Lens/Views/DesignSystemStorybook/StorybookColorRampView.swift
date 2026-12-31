import DesignTokens
import SwiftUI

#if DEBUG
struct StorybookColorRampView: View {
  let name: String
  let tokens: [AppColorToken]

  var body: some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.sm) {
      Text(name)
        .font(.appHeadline)
        .foregroundStyle(Color.lensTextPrimary)

      HStack(spacing: 0) {
        ForEach(tokens) { token in
          VStack(alignment: .leading, spacing: AppLayout.Padding.xs) {
            Rectangle()
              .fill(token.color)
              .frame(height: 44)
              .overlay(alignment: .bottomLeading) {
                Text(token.name.components(separatedBy: " ").last ?? token.name)
                  .font(.appBadge)
                  .foregroundStyle(Color.lensTextOnFill)
                  .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                  .padding(AppLayout.Padding.xs)
              }

            Text(token.lightHex)
              .font(.appMonoSmall)
              .foregroundStyle(Color.lensTextSecondary)
              .lineLimit(1)
              .minimumScaleFactor(0.7)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
      }
      .clipShape(RoundedRectangle(cornerRadius: AppLayout.CornerRadius.md))
      .overlay {
        RoundedRectangle(cornerRadius: AppLayout.CornerRadius.md)
          .stroke(Color.lensBorderDefault, lineWidth: 1)
      }
    }
  }
}
#endif
