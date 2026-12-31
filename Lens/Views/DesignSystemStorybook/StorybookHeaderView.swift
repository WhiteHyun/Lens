import DesignTokens
import SwiftUI

#if DEBUG
struct StorybookHeaderView: View {
  var body: some View {
    HStack(alignment: .bottom, spacing: AppLayout.Padding.xl) {
      VStack(alignment: .leading, spacing: AppLayout.Padding.sm) {
        Text("Lens Design System v2")
          .font(.lensDisplayLarge)
          .foregroundStyle(Color.lensTextStrong)
        Text("Industrial Native + Soft Glass for a macOS network debugging tool.")
          .font(.lensBodyMedium)
          .foregroundStyle(Color.lensTextSecondary)
      }

      Spacer()

      StorybookStatusPill(
        title: "Prototype",
        systemImage: "hammer.fill",
        color: .lensFillBrand,
      )
    }
    .padding(.bottom, AppLayout.Padding.sm)
  }
}
#endif
