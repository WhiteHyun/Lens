import DesignTokens
import SwiftUI

#if DEBUG
struct DesignSystemStorybookView: View {
  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: AppLayout.Padding.xl) {
        StorybookHeaderView()

        StorybookSectionView(
          title: "Product Voice",
          caption: "The principles that should guide Lens before individual component choices.",
        ) {
          StorybookPrinciplesView()
        }

        StorybookSectionView(
          title: "Color Tokens",
          caption: "Base ramps and semantic aliases.",
        ) {
          StorybookTokenGridView()
        }

        StorybookSectionView(
          title: "Typography",
          caption: "The type scale in SF Pro.",
        ) {
          StorybookTypographyView()
        }

        StorybookSectionView(
          title: "Layout Tokens",
          caption: "Spacing and radius aliases.",
        ) {
          StorybookLayoutTokensView()
        }

        StorybookSectionView(
          title: "Core Components",
          caption: "Button sizes, tones, states, status pills, and dense traffic inspection pieces.",
        ) {
          StorybookComponentGalleryView()
        }

        StorybookSectionView(
          title: "Permission Callouts",
          caption: "System-level changes must be explicit, inspectable, and reversible.",
        ) {
          StorybookPermissionCalloutsView()
        }
      }
      .frame(maxWidth: 1080, alignment: .leading)
      .padding(AppLayout.Padding.xl)
    }
    .background(Color.lensBackgroundDefault)
    .navigationTitle("Design System")
  }
}

#Preview("Design System Storybook") {
  DesignSystemStorybookView()
    .frame(width: 1080, height: 820)
}
#endif
