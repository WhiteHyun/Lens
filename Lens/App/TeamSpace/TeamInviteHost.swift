import AlertUI
import AppKit
import ButtonsUI
import SwiftUI

struct TeamInviteHost: ViewModifier {
  private struct Showing: Identifiable {
    let id: UUID = .init()
    let invite: TeamInvite
    let model: TeamSpaceModel
  }

  let isSigningIn: Bool
  let signIn: () -> Void
  let willShow: () -> Void

  @Environment(AppState.self) private var app
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.lensAppColorScheme) private var appColorScheme
  @State private var showing: Showing?
  @State private var shown: TeamInvite?
  @State private var joined: TeamState?

  func body(content: Content) -> some View {
    content
      .sheet(item: $showing, onDismiss: closed) { showing in
        TeamInviteReview(invite: showing.invite, model: showing.model) { team in
          answered(showing, joined: team)
        }
        .environment(\.colorScheme, appColorScheme ?? colorScheme)
        .environment(\.isEnabled, true)
        .buttonsIgnoreActivatingClick()
      }
      .onChange(of: app.pendingTeamInvite, initial: true) { inviteOpened() }
      .onChange(of: app.authSessionStore?.state == .restoring) { showIfPossible() }
      .onChange(of: app.teamUserID) { accountChanged() }
      .onChange(of: isSigningIn) { showIfPossible() }
      .onReceive(NotificationCenter.default.publisher(for: LensDialogPresence.didChangeNotification)) { _ in
        coverChanged()
      }
      .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEndSheetNotification)) { _ in
        coverChanged()
      }
      .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
        coverChanged()
      }
  }

  private func inviteOpened() {
    if isSigningIn, app.pendingTeamInvite != nil, app.teamUserID == nil {
      signIn()
    } else {
      showIfPossible()
    }
  }

  private func accountChanged() {
    showing = nil
    joined = nil
    showIfPossible()
  }

  private func coverChanged() {
    Task { showIfPossible() }
  }

  private func showIfPossible() {
    guard shown == nil, !isSigningIn else { return }
    switch app.inviteStep {
    case let .show(invite):
      guard let user = app.teamUserID, let session = app.authSessionStore else { return }
      willShow()
      shown = invite
      showing = Showing(invite: invite, model: TeamSpaceModel(user: user, host: UUID(), session: session))

    case .signIn:
      signIn()

    case nil:
      break
    }
  }

  private func answered(_ answered: Showing, joined team: TeamState?) {
    guard showing?.id == answered.id else { return }
    joined = team
    showing = nil
  }

  private func closed() {
    if app.pendingTeamInvite == shown {
      app.pendingTeamInvite = nil
    }
    let team = joined
    shown = nil
    joined = nil
    Task { await app.refreshTeamSpaces() }
    if let team {
      app.teamJoined(team)
    }
    coverChanged()
  }
}
