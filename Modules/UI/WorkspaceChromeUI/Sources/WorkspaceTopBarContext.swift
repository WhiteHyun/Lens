import SwiftUI

public struct WorkspaceTopBarContext: Equatable, Sendable {
  public var title: String
  public var subtitle: String?

  public init(title: String, subtitle: String? = nil) {
    self.title = title
    self.subtitle = subtitle
  }
}

public struct WorkspaceTopBarContextKey: PreferenceKey {
  public static let defaultValue: WorkspaceTopBarContext? = nil

  public static func reduce(value: inout WorkspaceTopBarContext?, nextValue: () -> WorkspaceTopBarContext?) {
    if value == nil {
      value = nextValue()
    }
  }
}

extension View {
  public func workspaceTopBar(title: String, subtitle: String? = nil) -> some View {
    preference(key: WorkspaceTopBarContextKey.self, value: WorkspaceTopBarContext(title: title, subtitle: subtitle))
  }
}
