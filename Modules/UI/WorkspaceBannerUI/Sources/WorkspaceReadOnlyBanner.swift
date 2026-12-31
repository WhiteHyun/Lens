import DesignTokens
import LensFoundation
import SwiftUI

public struct WorkspaceReadOnlyBanner: View {
  let access: SpaceAccess

  public init(access: SpaceAccess) {
    self.access = access
  }

  public var body: some View {
    if !access.canPersistWorkspaceChanges {
      HStack(alignment: .top, spacing: AppLayout.Padding.sm) {
        Image(systemName: "lock.fill")
          .foregroundStyle(.secondary)

        VStack(alignment: .leading, spacing: AppLayout.Padding.xxs) {
          Text(title)
            .font(.appBody.weight(.semibold))
          Text(message)
            .font(.appCaption)
            .foregroundStyle(.secondary)
        }

        Spacer(minLength: 0)
      }
      .padding(.horizontal, AppLayout.Padding.md)
      .padding(.vertical, AppLayout.Padding.sm)
      .background(Color("AppSurfaceSecondary", bundle: .main).opacity(0.55))
      .accessibilityElement(children: .combine)
    }
  }

  private var title: String {
    access == .viewer ? String(localized: "Viewer · Read only") : String(localized: "Shared Space unavailable")
  }

  private var message: String {
    if access == .viewer {
      String(localized: "You can inspect and use local actions, but shared changes are unavailable.")
    } else {
      String(localized: "Reconnect this Space before changing shared content.")
    }
  }
}
