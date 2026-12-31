import DesignTokens
import SwiftUI

#if DEBUG
struct StorybookTokenGridView: View {
  private let columns = [
    GridItem(.adaptive(minimum: 180), spacing: AppLayout.Padding.md)
  ]

  var body: some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.xl) {
      LazyVGrid(columns: columns, alignment: .leading, spacing: AppLayout.Padding.md) {
        ForEach(AppColorTokens.semantic) { token in
          StorybookTokenSwatchView(
            title: token.name,
            value: token.valueDescription,
            color: token.color,
            usage: token.usage,
          )
        }
      }

      VStack(alignment: .leading, spacing: AppLayout.Padding.md) {
        Text("Base Ramps")
          .font(.lensTitleXSmall)
          .foregroundStyle(Color.lensTextStrong)

        ForEach(AppColorTokens.baseRamps) { ramp in
          StorybookColorRampView(name: ramp.name, tokens: ramp.tokens)
        }
      }
    }
  }
}
#endif
