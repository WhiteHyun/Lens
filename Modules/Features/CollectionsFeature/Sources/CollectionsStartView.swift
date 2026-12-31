import ButtonsUI
import DesignTokens
import LensFoundation
import SpaceAccessClient
import SwiftUI

struct CollectionsStartView: View {
  let title: LocalizedStringKey
  let access: SpaceAccess
  let newRequest: () -> Void
  let pasteCurl: () -> Void
  let newCollection: () -> Void
  var importFile: () -> Void = {
  }

  var body: some View {
    VStack(spacing: AppLayout.Padding.xl) {
      Text(title)
        .font(.title3.weight(.semibold))
      if access != .unavailable {
        ViewThatFits(in: .horizontal) {
          HStack(alignment: .top, spacing: AppLayout.Padding.lg) {
            actions(Column.init)
          }
          VStack(alignment: .leading, spacing: AppLayout.Padding.lg) {
            actions(Row.init)
          }
        }
        if access.canPersistWorkspaceChanges {
          Button("Import Collection or Environment…", systemImage: "square.and.arrow.down", action: importFile)
            .buttonStyle(.lensQuiet)
          Text("In Traffic, right-click a request and choose Save to Collection to keep it here.")
            .font(.callout)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
    }
    .padding(AppLayout.Padding.xl)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  @ViewBuilder
  private func actions(_ layout: @escaping (StartAction) -> some View) -> some View {
    layout(StartAction(
      id: "collectionsStartNewRequest",
      title: "New Request",
      glyph: "plus.square",
      detail: "A blank request to fill in and send.",
      isPrimary: true,
      perform: newRequest,
    ))
    layout(StartAction(
      id: "collectionsStartPasteCurl",
      title: "Paste cURL",
      glyph: "doc.on.clipboard",
      detail: "A request from the curl command on the clipboard.",
      isPrimary: false,
      perform: pasteCurl,
    ))
    if access.canPersistWorkspaceChanges {
      layout(StartAction(
        id: "collectionsStartNewCollection",
        title: "New Collection",
        glyph: "folder.badge.plus",
        detail: "A folder for requests that go together.",
        isPrimary: false,
        perform: newCollection,
      ))
    }
  }
}

@MainActor
private struct StartAction {
  let id: String
  let title: LocalizedStringKey
  let glyph: String
  let detail: LocalizedStringKey
  let isPrimary: Bool
  let perform: () -> Void

  var button: some View {
    Button(title, action: perform)
      .buttonStyle(isPrimary ? LensButtonStyle.lensPrimary : LensButtonStyle.lensQuiet)
      .accessibilityIdentifier(id)
  }

  var icon: some View {
    Image(systemName: glyph)
      .font(.system(size: AppLayout.IconSize.lg))
      .foregroundStyle(.secondary)
      .accessibilityHidden(true)
  }

  var caption: some View {
    Text(detail)
      .font(.caption)
      .foregroundStyle(.secondary)
      .fixedSize(horizontal: false, vertical: true)
  }
}

private struct Column: View {
  let action: StartAction

  init(_ action: StartAction) {
    self.action = action
  }

  var body: some View {
    VStack(spacing: AppLayout.Padding.sm) {
      action.icon
        .frame(height: 28)
      action.button
      action.caption
        .multilineTextAlignment(.center)
    }
    .frame(width: 168)
  }
}

private struct Row: View {
  let action: StartAction

  init(_ action: StartAction) {
    self.action = action
  }

  var body: some View {
    HStack(alignment: .top, spacing: AppLayout.Padding.md) {
      action.icon
        .frame(width: 28, height: 28)
      VStack(alignment: .leading, spacing: AppLayout.Padding.xs) {
        action.button
        action.caption
      }
    }
  }
}
