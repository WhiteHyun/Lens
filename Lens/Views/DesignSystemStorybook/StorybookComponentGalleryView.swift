import ButtonsUI
import DesignTokens
import SwiftUI

#if DEBUG
struct StorybookComponentGalleryView: View {
  var body: some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.lg) {
      StorybookButtonMatrixView()

      HStack(spacing: AppLayout.Padding.md) {
        Button("Start Capturing", systemImage: "play.fill", action: {
        })
        .buttonStyle(.lens(size: .large, tone: .ink, variant: .fill))

        Button("Configure Manually", systemImage: "slider.horizontal.3", action: {
        })
        .buttonStyle(.lens(size: .large, tone: .ink, variant: .weak))

        Button("Skip for Now", action: {
        })
        .buttonStyle(.lens(size: .medium, tone: .ink, variant: .weak))
      }

      HStack(spacing: AppLayout.Padding.sm) {
        StorybookStatusPill(title: "Proxy On", systemImage: "checkmark.circle.fill", color: .lensFillSuccess)
        StorybookStatusPill(title: "Certificate Trusted", systemImage: "checkmark.shield.fill", color: .lensFillSuccess)
        StorybookStatusPill(title: "VPN Detected", systemImage: "exclamationmark.triangle.fill", color: .lensFillWarning)
        StorybookStatusPill(title: "Proxy Off", systemImage: "pause.circle.fill", color: .lensTextSecondary)
      }

      StorybookTrafficRowsView()
    }
  }
}
#endif
