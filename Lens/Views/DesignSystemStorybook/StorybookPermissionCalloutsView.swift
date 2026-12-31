import DesignTokens
import SwiftUI

#if DEBUG
struct StorybookPermissionCalloutsView: View {
  var body: some View {
    VStack(spacing: AppLayout.Padding.md) {
      StorybookPermissionCalloutView(
        systemImage: "lock.shield",
        title: "Trust Lens Root Certificate",
        detail: "Required to decrypt HTTPS traffic. The certificate is generated locally on this Mac.",
        buttonTitle: "Trust Certificate",
        tint: .lensFillBrand,
      )
      StorybookPermissionCalloutView(
        systemImage: "globe",
        title: "Enable macOS System Proxy",
        detail: "Routes browser and simulator traffic through 127.0.0.1:8888 until you stop capture.",
        buttonTitle: "Enable Proxy",
        tint: .lensFillSuccess,
      )
      StorybookPermissionCalloutView(
        systemImage: "exclamationmark.triangle",
        title: "VPN Conflict Detected",
        detail: "Some VPN clients override proxy settings. Lens can still capture manually configured clients.",
        buttonTitle: "Review Status",
        tint: .lensFillWarning,
      )
    }
  }
}
#endif
