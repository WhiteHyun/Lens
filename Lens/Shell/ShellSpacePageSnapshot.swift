import Foundation

struct ShellSpacePageSnapshot {
  var sessionCount: Int
  var mutedHosts: Set<String>
  var accentHex: String
  var hostOrder: SidebarHostOrder = .init()
}
