import ButtonsUI
import DesignTokens
import SwiftUI
import TooltipUI

struct FilterChip: View {
  let title: String
  let icon: String
  let identifier: String
  let removeIdentifier: String
  let onEdit: () -> Void
  let onRemove: () -> Void

  var body: some View {
    HStack(spacing: AppLayout.Padding.xs) {
      Button(action: onEdit) {
        Label(title, systemImage: icon)
          .font(.appCaption)
          .foregroundStyle(.primary)
          .lineLimit(1)
          .frame(maxWidth: 320)
      }
      .buttonStyle(.plain)
      .lensTooltip("Edit filter: \(title)")
      .accessibilityIdentifier(identifier)

      Button(action: onRemove) {
        Image(systemName: "xmark")
          .font(.system(size: 9, weight: .semibold))
          .foregroundStyle(.secondary)
          .frame(width: 20, height: 20)
          .contentShape(Rectangle())
          .hoverHighlight(cornerRadius: AppLayout.CornerRadius.sm)
      }
      .buttonStyle(.plain)
      .lensTooltip("Remove filter: \(title)")
      .accessibilityLabel("Remove \(title) filter")
      .accessibilityIdentifier(removeIdentifier)
    }
    .padding(.leading, AppLayout.Padding.sm)
    .padding(.trailing, AppLayout.Padding.xxs)
    .padding(.vertical, AppLayout.Padding.xxs)
    .background(Color("AppSurfaceSecondary", bundle: .main), in: RoundedRectangle(cornerRadius: AppLayout.CornerRadius.md))
  }
}

#Preview {
  FilterChip(
    title: "Method is GET",
    icon: "arrow.left.arrow.right",
    identifier: "previewFilter",
    removeIdentifier: "removePreviewFilter",
    onEdit: {
    },
    onRemove: {
    },
  )
  .padding()
}
