import DesignTokens
import SwiftUI

#if DEBUG
struct StorybookPrinciplesView: View {
  private let columns = [
    GridItem(.adaptive(minimum: 220), spacing: AppLayout.Padding.md)
  ]

  var body: some View {
    LazyVGrid(columns: columns, alignment: .leading, spacing: AppLayout.Padding.md) {
      StorybookPrincipleTileView(
        symbol: "checkmark.shield",
        title: "Reliability First",
        bodyText: "Lens should prove that it will not leave the user's proxy environment broken.",
      )
      StorybookPrincipleTileView(
        symbol: "rectangle.3.group",
        title: "Dense, Not Crowded",
        bodyText: "Use compact macOS patterns for repeated inspection, with clear grouping and scan paths.",
      )
      StorybookPrincipleTileView(
        symbol: "lock.open.display",
        title: "Transparent Security",
        bodyText: "Certificate and system proxy actions must explain what changes before they happen.",
      )
      StorybookPrincipleTileView(
        symbol: "sparkle.magnifyingglass",
        title: "Polish With Restraint",
        bodyText: "Intro moments can feel premium, while the daily tool surface stays quiet.",
      )
    }
  }
}
#endif
