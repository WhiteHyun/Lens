import DesignTokens
import SwiftUI

#if DEBUG
private struct StorybookLayoutToken: Identifiable {
  let name: String
  let value: CGFloat

  var id: String {
    name
  }
}

struct StorybookLayoutTokensView: View {
  private let columns = [
    GridItem(.adaptive(minimum: 180), spacing: AppLayout.Padding.md)
  ]

  var body: some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.lg) {
      tokenGroup(
        title: "Spacing",
        tokens: [
          .init(name: "Gap/S", value: AppLayout.SemanticSpacing.gapS),
          .init(name: "Gap/M", value: AppLayout.SemanticSpacing.gapM),
          .init(name: "Page/Margin XS", value: AppLayout.SemanticSpacing.pageMarginXS),
          .init(name: "Page/Margin S", value: AppLayout.SemanticSpacing.pageMarginS),
          .init(name: "Page/Margin M", value: AppLayout.SemanticSpacing.pageMarginM),
          .init(name: "Page/Padding XS", value: AppLayout.SemanticSpacing.pagePaddingXS),
          .init(name: "Page/Padding M", value: AppLayout.SemanticSpacing.pagePaddingM),
          .init(name: "Page/Padding L", value: AppLayout.SemanticSpacing.pagePaddingL),
        ],
      )

      tokenGroup(
        title: "Radius",
        tokens: [
          .init(name: "XXS", value: AppLayout.SemanticRadius.xxs),
          .init(name: "XS", value: AppLayout.SemanticRadius.xs),
          .init(name: "S", value: AppLayout.SemanticRadius.sm),
          .init(name: "M", value: AppLayout.SemanticRadius.md),
          .init(name: "L", value: AppLayout.SemanticRadius.lg),
          .init(name: "Full", value: AppLayout.SemanticRadius.full),
        ],
      )
    }
  }

  private func tokenGroup(title: String, tokens: [StorybookLayoutToken]) -> some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.md) {
      Text(title)
        .font(.lensTitleXSmall)
        .foregroundStyle(Color.lensTextStrong)

      LazyVGrid(columns: columns, alignment: .leading, spacing: AppLayout.Padding.md) {
        ForEach(tokens) { token in
          HStack(spacing: AppLayout.Padding.md) {
            RoundedRectangle(cornerRadius: previewRadius(for: token.value))
              .fill(Color.lensFillNeutralWeak)
              .frame(width: previewSize(for: token.value), height: 34)
              .overlay {
                RoundedRectangle(cornerRadius: previewRadius(for: token.value))
                  .stroke(Color.lensBorderDefault, lineWidth: 1)
              }

            VStack(alignment: .leading, spacing: AppLayout.Padding.xxs) {
              Text(token.name)
                .font(.lensLabelXSmall)
                .foregroundStyle(Color.lensTextPrimary)
              Text("\(Int(token.value))pt")
                .font(.appMonoSmall)
                .foregroundStyle(Color.lensTextSecondary)
            }
          }
          .padding(AppLayout.Padding.md)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(Color.lensBackgroundFloated, in: RoundedRectangle(cornerRadius: AppLayout.CornerRadius.lg))
          .overlay {
            RoundedRectangle(cornerRadius: AppLayout.CornerRadius.lg)
              .stroke(Color.lensBorderDefault, lineWidth: 1)
          }
        }
      }
    }
  }

  private func previewSize(for value: CGFloat) -> CGFloat {
    min(max(value * 2, 28), 76)
  }

  private func previewRadius(for value: CGFloat) -> CGFloat {
    value >= AppLayout.SemanticRadius.full ? 17 : min(value, 17)
  }
}
#endif
