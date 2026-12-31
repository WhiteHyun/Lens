import ButtonsUI
import DesignTokens
import SwiftUI
import TooltipUI

struct WorkspaceSidebarControl {
  var isCollapsed: Bool
  var isRevealed = false
  var toggle: () -> Void
}

extension EnvironmentValues {
  @Entry var workspaceSidebarControl: WorkspaceSidebarControl?
}

extension FocusedValues {
  @Entry var isWorkspaceSidebarCollapsed: Bool?
}

extension Notification.Name {
  static let toggleWorkspaceSidebar = Notification.Name("com.whitehyun.Lens.toggleWorkspaceSidebar")
}

struct WorkspaceSidebarToggle: View {
  @Environment(\.workspaceSidebarControl) private var control

  var body: some View {
    if let control {
      Button(action: control.toggle) {
        Image(systemName: "sidebar.left")
          .font(.system(size: 14))
          .foregroundStyle(.lensChrome)
          .frame(width: 28, height: 28)
          .contentShape(Rectangle())
          .hoverHighlight()
      }
      .buttonStyle(.plain)
      .lensTooltip(control.isCollapsed ? "Show Sidebar" : "Hide Sidebar", shortcut: "⌃⌘S")
      .accessibilityLabel(control.isCollapsed ? "Show Sidebar" : "Hide Sidebar")
      .accessibilityIdentifier("sidebar-toggle")
    }
  }
}
