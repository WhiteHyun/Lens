import DesignTokens
import SwiftUI

#if DEBUG
struct StorybookTrafficRowsView: View {
  var body: some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.xs) {
      StorybookTrafficRowView(
        method: "GET",
        status: "200",
        host: "api.lens.local",
        path: "/v1/sessions?limit=50",
        time: "42 ms",
      )
      StorybookTrafficRowView(
        method: "POST",
        status: "201",
        host: "gateway.example.com",
        path: "/checkout/authorize",
        time: "118 ms",
      )
      StorybookTrafficRowView(
        method: "PATCH",
        status: "401",
        host: "auth.example.com",
        path: "/oauth/token",
        time: "76 ms",
      )
    }
    .padding(AppLayout.Padding.sm)
    .background(Color.lensBackgroundLower, in: RoundedRectangle(cornerRadius: AppLayout.SemanticRadius.xxs))
    .overlay {
      RoundedRectangle(cornerRadius: AppLayout.SemanticRadius.xxs)
        .stroke(Color.lensBorderDefault, lineWidth: 1)
    }
  }
}
#endif
