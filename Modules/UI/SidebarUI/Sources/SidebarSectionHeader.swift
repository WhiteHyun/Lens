import DesignTokens
import SwiftUI

public struct SidebarSectionHeader<Accessory: View>: View {
  let title: LocalizedStringResource
  let identifier: String
  let expanded: Bool
  let action: () -> Void
  let accessory: Accessory

  public init(
    _ title: LocalizedStringResource,
    identifier: String,
    expanded: Bool,
    action: @escaping () -> Void,
    @ViewBuilder accessory: () -> Accessory = { EmptyView() },
  ) {
    self.title = title
    self.identifier = identifier
    self.expanded = expanded
    self.action = action
    self.accessory = accessory()
  }

  public var body: some View {
    HStack(spacing: 0) {
      Button(action: action) {
        HStack(spacing: 0) {
          Text(title)
            .font(.system(size: 13))
            .foregroundStyle(SidebarInk.quiet)
            .lineLimit(1)
          SidebarDisclosure(expanded: expanded)
          Spacer(minLength: 0)
        }
        .frame(height: SidebarMetrics.sectionHeight)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityAddTraits(.isHeader)
      .accessibilityValue(expanded ? Text("Expanded") : Text("Collapsed"))
      .accessibilityIdentifier(identifier)
      accessory
    }
    .padding(.horizontal, SidebarMetrics.edgeInset + AppLayout.Padding.sm + 2)
  }
}
