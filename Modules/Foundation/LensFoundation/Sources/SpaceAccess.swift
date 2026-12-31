import Foundation

public nonisolated enum SpaceAccess: String, Equatable, Sendable {
  case personal
  case owner
  case editor
  case viewer
  case unavailable
  case setupIncomplete

  public var isShared: Bool {
    self != .personal
  }

  public var canPersistWorkspaceChanges: Bool {
    switch self {
    case .personal, .owner, .editor, .setupIncomplete:
      true
    case .viewer, .unavailable:
      false
    }
  }

  public var canManageSharing: Bool {
    self == .owner
  }

  public var label: String {
    switch self {
    case .personal:
      "Personal"
    case .owner:
      "Owner"
    case .editor:
      "Editor"
    case .viewer:
      "Viewer"
    case .unavailable:
      "Unavailable"
    case .setupIncomplete:
      "Share setup incomplete"
    }
  }
}
