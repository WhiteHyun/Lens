import DesignTokens
import SwiftUI

#if DEBUG
struct StorybookMethodBadgeView: View {
  let method: String

  var body: some View {
    Text(method)
      .font(.appBadge)
      .foregroundStyle(color)
      .frame(width: 44)
      .padding(.vertical, AppLayout.Padding.xxs)
      .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: AppLayout.CornerRadius.sm))
      .overlay {
        RoundedRectangle(cornerRadius: AppLayout.CornerRadius.sm)
          .stroke(color.opacity(0.24), lineWidth: 1)
      }
  }

  private var color: Color {
    .forHTTPMethod(method)
  }
}
#endif
