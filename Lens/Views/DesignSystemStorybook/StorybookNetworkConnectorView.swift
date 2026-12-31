import DesignTokens
import SwiftUI

#if DEBUG
struct StorybookNetworkConnectorView: View {
  var body: some View {
    HStack(spacing: AppLayout.Padding.xxs) {
      Capsule()
        .fill(Color.lensBorderDefault)
        .frame(width: 18, height: 2)
      Image(systemName: "chevron.right")
        .font(.system(size: AppLayout.IconSize.sm))
        .foregroundStyle(Color.lensTextSecondary)
    }
  }
}
#endif
