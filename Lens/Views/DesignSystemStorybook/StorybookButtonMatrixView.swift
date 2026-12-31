import ButtonsUI
import DesignTokens
import SwiftUI

#if DEBUG
private struct StorybookButtonSize: Identifiable {
  let label: String
  let size: LensButtonStyle.Size

  var id: String {
    label
  }
}

struct StorybookButtonMatrixView: View {
  private let sizes: [StorybookButtonSize] = [
    .init(label: "S", size: .small),
    .init(label: "M", size: .medium),
    .init(label: "L", size: .large),
    .init(label: "XL", size: .extraLarge),
  ]

  var body: some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.md) {
      Text("Lens Button")
        .font(.lensTitleXSmall)
        .foregroundStyle(Color.lensTextStrong)

      VStack(alignment: .leading, spacing: AppLayout.Padding.md) {
        buttonRow(title: "Ink Fill", tone: .ink, variant: .fill)
        buttonRow(title: "Ink Weak", tone: .ink, variant: .weak)
        buttonRow(title: "Danger Weak", tone: .danger, variant: .weak)
        buttonRow(title: "Danger Fill", tone: .danger, variant: .fill)
        buttonRow(title: "Warning Fill", tone: .warning, variant: .fill)
      }
    }
    .padding(AppLayout.Padding.lg)
    .background(Color.lensBackgroundFloated, in: RoundedRectangle(cornerRadius: AppLayout.CornerRadius.lg))
    .overlay {
      RoundedRectangle(cornerRadius: AppLayout.CornerRadius.lg)
        .stroke(Color.lensBorderDefault, lineWidth: 1)
    }
  }

  private func buttonRow(
    title: String,
    tone: LensButtonStyle.Tone,
    variant: LensButtonStyle.Variant,
  ) -> some View {
    HStack(spacing: AppLayout.Padding.md) {
      Text(title)
        .font(.appMonoSmall)
        .foregroundStyle(Color.lensTextSecondary)
        .frame(width: 92, alignment: .leading)

      ForEach(sizes) { size in
        Button(size.label) {
        }
        .buttonStyle(.lens(size: size.size, tone: tone, variant: variant))
      }

      Spacer(minLength: 0)
    }
  }
}
#endif
