import DesignTokens
import SwiftUI

#if DEBUG
struct StorybookSectionView<Content: View>: View {
  private let title: String
  private let caption: String
  private let content: Content

  init(
    title: String,
    caption: String,
    @ViewBuilder content: () -> Content,
  ) {
    self.title = title
    self.caption = caption
    self.content = content()
  }

  var body: some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.lg) {
      VStack(alignment: .leading, spacing: AppLayout.Padding.xs) {
        Text(title)
          .font(.lensTitleMedium)
          .foregroundStyle(Color.lensTextStrong)
        Text(caption)
          .font(.lensSubtextLarge)
          .foregroundStyle(Color.lensTextSecondary)
      }

      content

      Divider()
    }
  }
}
#endif
