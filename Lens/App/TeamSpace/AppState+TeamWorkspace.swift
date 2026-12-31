import AppFeature
import CollectionsFeature
import ComposableArchitecture
import Foundation
import LensCoreKit
import LensDatabase
import LensFoundation
import LensPersistence
import RulesClient
import RulesFeature
import SpaceAccessClient
import SpacesFeature
import SQLiteData
import ToastUI
import WorkspaceStoreClient

extension SpaceAccessClient {
  func includingTeams(_ owner: WeakAppState) -> Self {
    var combined = self
    combined.access = { id in owner.appState?.teamAccess(id) ?? access(id) }
    combined.requestRefresh = { id in
      if let app = owner.appState, app.isTeamSpace(id) {
        Task { await app.refreshTeamSpaces() }
      } else {
        requestRefresh(id)
      }
    }
    combined.workspaceMutationCommitted = { id in
      guard let access = owner.appState?.teamAccess(id) else { return await workspaceMutationCommitted(id) }
      return .synchronized(access)
    }
    return combined
  }
}

extension AppState {
  func isTeamSpace(_ id: UUID) -> Bool {
    teamWorkspace?.id == id || teamSpaces.contains { $0.id == id }
  }

  func teamAccess(_ id: UUID) -> SpaceAccess? {
    if let workspace = teamWorkspace, workspace.id == id {
      return workspace.access
    }
    return teamSpaces.first { $0.id == id }?.access
  }

  func refreshTeamSpaces(with client: TeamSpaceClient? = nil) async {
    guard
      let user = teamUserID,
      let client = client ?? authSessionStore.map({ TeamSpaceClient(user: user, session: $0) })
    else { return }
    do {
      let teams: [TeamState] = try await client.call("list")
      guard user == teamUserID, !Task.isCancelled else { return }
      let personal = Set(spaceStore.spaces.map(\.id)).subtracting([teamWorkspace?.id].compactMap(\.self))
      teamSpaces = teams.filter { !personal.contains($0.id) }
      openedTeams = []
      if let workspace = teamWorkspace, !teamSpaces.contains(where: { $0.id == workspace.id }) {
        await workspace.refresh()
      }
    } catch {
    }
  }

  func openTeamSpace(_ team: TeamState) {
    guard !spaceStore.spaces.contains(where: { $0.id == team.id }) else { return }
    if !isTeamSpace(team.id) {
      teamSpaces.append(team)
    }
    requestSpaceSwitch(to: team.id)
  }

  nonisolated enum InviteStep: Equatable {
    case show(TeamInvite)
    case signIn
  }

  var inviteStep: InviteStep? {
    guard
      let invite = pendingTeamInvite, let session = authSessionStore,
      !isMainWindowCovered, !isAskingBeforeSpaceSwitch
    else { return nil }
    if teamUserID != nil {
      return .show(invite)
    }
    return session.state == .restoring || session.state.canUseSessionFeatures ? nil : .signIn
  }

  var isAskingBeforeSpaceSwitch: Bool {
    pendingSpaceSwitch != nil || requestExitQuestion != nil || appStore.rules.exitQuestion != nil
  }

  func teamJoined(_ team: TeamState) {
    guard teamPin != nil else {
      showJoinedTeam(team)
      return
    }
    let user = teamUserID
    let message = String(localized: "Joined “\(team.name)”")
    ToastCenter.shared.show(message, action: String(localized: "Open")) { [weak self] in
      guard let self, teamUserID == user else { return }
      showJoinedTeam(team)
    }
  }

  private func showJoinedTeam(_ team: TeamState) {
    if isManagingSpaces {
      isManagingSpaces = false
    }
    openTeamSpace(team)
  }

  func selectTeam(_ id: UUID) {
    guard let user = teamUserID, let authSessionStore else { return }
    let source = activeSpaceId
    openingTeam = Task { [weak self] in
      do {
        let model = TeamSpaceModel(user: user, host: id, session: authSessionStore)
        try await model.select(id)
        try Task.checkCancellation()
        guard
          let self, source == activeSpaceId, user == teamUserID, isTeamSpace(id),
          await finishTeamEdits(), !Task.isCancelled, source == activeSpaceId, user == teamUserID,
          !reviewOpenRule(before: .switchSpace(id)), !reviewRequestTabs(before: .switchSpace(id))
        else { return }
        guard !captureRecorder.isRecording else { pendingSpaceSwitch = id; return }
        let workspace = try TeamWorkspace(model: model)
        activateTeam(workspace)
      } catch {
        guard let self, !Task.isCancelled, user == teamUserID else { return }
        teamOpenFailed(error)
        await refreshTeamSpaces()
      }
    }
  }

  func finishTeamEdits() async -> Bool {
    guard let teamWorkspace else { return true }
    if appStore.collections.hasUnsavedHeaders {
      await appStore.send(.collections(.headersEditSettled)).finish()
    }
    if appStore.collections.hasUnsavedAuth {
      await appStore.send(.collections(.authEditSettled)).finish()
    }
    await teamWorkspace.finishSending()
    return !appStore.collections.hasUnsavedHeaders && !appStore.collections.hasUnsavedAuth
  }

  func routeTeamDependencies(_ values: inout DependencyValues) {
    guard let workspace = teamWorkspace else { return }
    values.defaultDatabase = workspace.persistence.database
    values[WorkspaceStoreClient.self] = workspace.writer
  }
}
