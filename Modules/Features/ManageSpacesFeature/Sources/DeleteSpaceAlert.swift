import AlertUI
import ComposableArchitecture
import Foundation
import LensFoundation
import SpaceManagementClient
import SwiftUI

extension View {
  public func deleteSpaceAlert(_ store: StoreOf<SpaceEditing>) -> some View {
    modifier(DeleteSpaceAlert(store: store))
  }
}

private struct DeleteSpaceAlert: ViewModifier {
  @Bindable var store: StoreOf<SpaceEditing>

  func body(content: Content) -> some View {
    content.lensAlert(
      isPresented: $store.deletingSpace.isPresented,
      verbatimTitle: { String(localized: "Delete \"\(name)\" Space?") },
      message: { DeleteSpaceMessage.text(name: name, contents: store.deletingContents) },
      primaryTitle: String(localized: "Delete"),
      primaryRole: .destructive,
      cancelTitle: String(localized: "Cancel"),
      onPrimary: { store.send(.deleteConfirmationButtonTapped) },
      onCancel: { store.send(.deleteCancelButtonTapped) },
    )
  }

  private var name: String {
    store.deletingSpace?.name ?? String(localized: "Space")
  }
}

enum DeleteSpaceMessage {
  static func text(name: String, contents: SpaceContents?) -> String {
    let kinds = contents.map(kinds) ?? []
    guard !kinds.isEmpty else {
      return String(localized: "\"\(name)\" and everything in it will be permanently removed. This can't be undone.")
    }
    let list = kinds.formatted(.list(type: .and))
    return String(
      localized: "\"\(name)\" and everything in it will be permanently removed: \(list). This can't be undone."
    )
  }

  private static func kinds(_ contents: SpaceContents) -> [String] {
    [savedSessions(contents), savedRequests(contents), rules(contents), mutedHosts(contents)].compactMap(\.self)
  }

  private static func savedSessions(_ contents: SpaceContents) -> String? {
    switch contents.savedSessions {
    case 0: nil
    case 1: String(localized: "1 saved session")
    case let count: String(localized: "\(count) saved sessions")
    }
  }

  private static func savedRequests(_ contents: SpaceContents) -> String? {
    switch contents.savedRequests {
    case 0: nil
    case 1: String(localized: "1 saved request")
    case let count: String(localized: "\(count) saved requests")
    }
  }

  private static func rules(_ contents: SpaceContents) -> String? {
    switch contents.rules {
    case 0: nil
    case 1: String(localized: "1 rule")
    case let count: String(localized: "\(count) rules")
    }
  }

  private static func mutedHosts(_ contents: SpaceContents) -> String? {
    switch contents.mutedHosts {
    case 0: nil
    case 1: String(localized: "1 muted host")
    case let count: String(localized: "\(count) muted hosts")
    }
  }
}
