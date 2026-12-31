import DesignTokens
import SwiftUI

#if DEBUG
struct StorybookPrincipleTileView: View {
  let symbol: String
  let title: String
  let bodyText: String

  var body: some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.sm) {
      Image(systemName: symbol)
        .font(.system(size: AppLayout.IconSize.lg))
        .foregroundStyle(Color.lensTextBrand)
        .symbolRenderingMode(.hierarchical)

      Text(title)
        .font(.lensTitleXSmall)
        .foregroundStyle(Color.lensTextStrong)

      Text(bodyText)
        .font(.lensSubtextLarge)
        .foregroundStyle(Color.lensTextSecondary)
        .fixedSize(horizontal: false, vertical: true)
    }
    .padding(AppLayout.Padding.lg)
    .frame(maxWidth: .infinity, minHeight: 148, alignment: .topLeading)
    .background(Color.lensBackgroundFloated, in: RoundedRectangle(cornerRadius: AppLayout.CornerRadius.lg))
    .overlay {
      RoundedRectangle(cornerRadius: AppLayout.CornerRadius.lg)
        .stroke(Color.lensBorderDefault, lineWidth: 1)
    }
  }
}
#endif
