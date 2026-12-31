import DesignTokens
import SwiftUI

#if DEBUG
struct StorybookNetworkNodeView: View {
  let symbol: String
  let title: String

  var body: some View {
    VStack(spacing: AppLayout.Padding.xs) {
      Image(systemName: symbol)
        .font(.system(size: AppLayout.IconSize.xl))
        .foregroundStyle(Color.lensTextBrand)
        .symbolRenderingMode(.hierarchical)
        .frame(width: 72, height: 72)
        .background(Color.lensBackgroundFloated, in: RoundedRectangle(cornerRadius: AppLayout.SemanticRadius.xs))
        .overlay {
          RoundedRectangle(cornerRadius: AppLayout.SemanticRadius.xs)
            .stroke(Color.lensBorderDefault, lineWidth: 1)
        }

      Text(title)
        .font(.lensSubtextMedium)
        .foregroundStyle(Color.lensTextSecondary)
    }
  }
}
#endif
