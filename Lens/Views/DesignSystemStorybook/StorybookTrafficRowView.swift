import DesignTokens
import SwiftUI

#if DEBUG
struct StorybookTrafficRowView: View {
  let method: String
  let status: String
  let host: String
  let path: String
  let time: String

  var body: some View {
    HStack(spacing: AppLayout.Padding.sm) {
      StorybookMethodBadgeView(method: method)

      Text(status)
        .font(.appMonoSmall)
        .foregroundStyle(statusColor)
        .frame(width: 34, alignment: .trailing)

      Text(host)
        .font(.appMonoSmall)
        .foregroundStyle(Color.lensTextPrimary)
        .lineLimit(1)
        .truncationMode(.middle)

      Text(path)
        .font(.appMonoSmall)
        .foregroundStyle(Color.lensTextSecondary)
        .lineLimit(1)
        .truncationMode(.middle)

      Spacer()

      Text(time)
        .font(.appMonoSmall)
        .foregroundStyle(Color.lensTextTertiary)
    }
    .padding(.horizontal, AppLayout.Padding.sm)
    .padding(.vertical, AppLayout.Padding.xs)
    .background(Color.lensBackgroundFloated, in: RoundedRectangle(cornerRadius: AppLayout.CornerRadius.md))
  }

  private var statusColor: Color {
    guard let code = Int(status) else { return .secondary }
    return .forStatusCode(code)
  }
}
#endif
