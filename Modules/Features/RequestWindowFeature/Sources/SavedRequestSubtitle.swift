import DesignTokens
import LensFoundation
import SwiftUI
import TooltipUI

struct SavedRequestSubtitle: View {
  let path: CollectionPath
  let hasUnsavedChanges: Bool
  let showCollection: (UUID) -> Void

  var body: some View {
    HStack(spacing: AppLayout.Padding.xs) {
      CollectionPathLink(path: path) { showCollection(path.collectionID) }
      if hasUnsavedChanges {
        HStack(spacing: AppLayout.Padding.xs) {
          Text(verbatim: "·")
            .accessibilityHidden(true)
          Text("Unsaved changes")
            .accessibilityIdentifier("requestUnsavedChanges")
        }
        .layoutPriority(1)
      }
    }
    .lineLimit(1)
    .font(.caption)
    .foregroundStyle(.secondary)
  }
}

private struct CollectionPathLink: View {
  let path: CollectionPath
  let action: () -> Void
  @State private var isHovered = false

  var body: some View {
    Button(action: action) {
      Text(verbatim: path.title)
        .underline(isHovered)
        .truncationMode(.middle)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .onHover { isHovered = $0 }
    .lensTooltip(verbatim: path.title)
    .accessibilityIdentifier("requestCollectionPath")
  }
}
