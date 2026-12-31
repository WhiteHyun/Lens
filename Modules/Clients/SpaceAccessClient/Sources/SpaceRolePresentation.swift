import Foundation
import LensFoundation

public nonisolated struct SpaceSharingStatus: Equatable, Sendable {
  public var access: SpaceAccess
  public var participantCount: Int

  public init(access: SpaceAccess, participantCount: Int) {
    self.access = access
    self.participantCount = participantCount
  }
}

public nonisolated struct SpaceRolePresentation: Equatable, Sendable {
  public enum SharingAction: Equatable, Sendable {
    case share
    case manage
    case details
    case retry
  }

  public let access: SpaceAccess

  public init(access: SpaceAccess) {
    self.access = access
  }

  public var showsSharedGlyph: Bool {
    access != .personal
  }

  public var rolePillLabel: String? {
    switch access {
    case .personal:
      nil
    case .owner:
      String(localized: "Owner")
    case .editor:
      String(localized: "Editor")
    case .viewer:
      String(localized: "Viewer")
    case .unavailable:
      String(localized: "Unavailable")
    case .setupIncomplete:
      String(localized: "Setup incomplete")
    }
  }

  public var sharingAction: SharingAction? {
    switch access {
    case .personal:
      .share
    case .owner:
      .manage
    case .editor, .viewer:
      .details
    case .unavailable:
      nil
    case .setupIncomplete:
      .retry
    }
  }

  public var sharingActionLabel: String? {
    switch sharingAction {
    case .share:
      String(localized: "Share with iCloud…")
    case .manage:
      String(localized: "Manage Sharing…")
    case .details:
      String(localized: "Shared Space Details…")
    case .retry:
      String(localized: "Retry Share Setup…")
    case nil:
      nil
    }
  }

  public var sharingActionSymbol: String? {
    switch sharingAction {
    case .share:
      "icloud"
    case .manage, .details:
      "person.2"
    case .retry:
      "arrow.clockwise"
    case nil:
      nil
    }
  }

  public var canEditIdentity: Bool {
    switch access {
    case .personal, .owner, .editor, .setupIncomplete:
      true
    case .viewer, .unavailable:
      false
    }
  }

  public var canDelete: Bool {
    access == .personal
  }

  public var canReorder: Bool {
    true
  }

  public var statusLabel: String {
    switch access {
    case .personal:
      String(localized: "Private · synced")
    case .owner:
      String(localized: "Shared · Owner")
    case .editor:
      String(localized: "Shared · Editor")
    case .viewer:
      String(localized: "Shared · Viewer · Read only")
    case .unavailable:
      String(localized: "Shared · Access unavailable")
    case .setupIncomplete:
      String(localized: "Shared · Setup incomplete")
    }
  }

  public var accessibilityDescription: String {
    switch access {
    case .personal:
      String(localized: "Personal Space")
    case .owner:
      String(localized: "Shared Space, Owner")
    case .editor:
      String(localized: "Shared Space, Editor")
    case .viewer:
      String(localized: "Shared Space, Viewer, read only")
    case .unavailable:
      String(localized: "Shared Space, access unavailable")
    case .setupIncomplete:
      String(localized: "Shared Space, share setup incomplete")
    }
  }
}
