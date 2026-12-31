import ButtonsUI
import DesignTokens
import LensDatabase
import MethodBadgeUI
import SwiftUI
import VariableFieldUI

struct SavedRequestNote: View {
  let request: SavedRequestSummary
  let onShowWindow: (() -> Void)?

  @Environment(\.templateVariables) private var variables

  var body: some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.lg) {
      VStack(alignment: .leading, spacing: AppLayout.Padding.sm) {
        HStack(spacing: AppLayout.Padding.sm) {
          MethodBadge(method: request.method)
          Text(request.name)
            .font(.title2.weight(.semibold))
            .lineLimit(2)
        }
        Text(VariableHighlight.text(request.urlString, variables: variables))
          .font(.appMono)
          .foregroundStyle(.secondary)
          .lineLimit(4)
          .textSelection(.enabled)
          .accessibilityIdentifier("savedRequestURL")
      }
      if let onShowWindow {
        Text("Open in the Request window")
          .font(.callout)
          .foregroundStyle(.secondary)
        Button("Show Window") { onShowWindow() }
          .buttonStyle(.lensQuiet)
          .accessibilityIdentifier("savedRequestShowWindow")
      }
    }
    .padding(AppLayout.Padding.xl)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier(onShowWindow == nil ? "savedRequestNote" : "savedRequestInWindow")
  }
}
