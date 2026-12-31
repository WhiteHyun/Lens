import DesignTokens
import MotionUI
import SwiftUI

public struct SidebarNewRowLabel: View {
  let continues: Bool

  public init(continues: Bool) {
    self.continues = continues
  }

  public var body: some View {
    HStack(spacing: AppLayout.Padding.sm) {
      Image(systemName: "plus")
        .font(.system(size: 12))
        .frame(width: SidebarMetrics.markWidth)
      Text("New")
        .font(.system(size: 13))
    }
    .foregroundStyle(SidebarInk.quiet)
    .padding(.leading, SidebarMetrics.cardInset)
    .sidebarRowContent()
    .sidebarRow(depth: 0, selected: false)
    .padding(.horizontal, SidebarMetrics.edgeInset)
    .frame(height: SidebarMetrics.newRowHeight)
    .overlay(alignment: .top) {
      Rectangle()
        .fill(SidebarFill.hairline)
        .frame(height: 0.5)
        .opacity(continues ? 1 : 0)
        .animation(.lensHover, value: continues)
    }
  }
}
