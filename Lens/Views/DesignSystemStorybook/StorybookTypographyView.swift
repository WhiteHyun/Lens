import DesignTokens
import SwiftUI

#if DEBUG
struct StorybookTypographyView: View {
  var body: some View {
    Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: AppLayout.Padding.xl, verticalSpacing: AppLayout.Padding.md) {
      ForEach(AppTypographyTokens.semantic) { token in
        StorybookTypographyRowView(
          token: token.name,
          sample: token.sample,
          font: token.font,
          spec: token.spec,
          usage: token.usage,
        )
      }
    }
  }
}
#endif
