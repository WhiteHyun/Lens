import Foundation
import LensAccountClient
import LensSync
import SyncClient

extension AppState {
  var account: LensAccount {
    guard let session = authSessionStore else { return LensAccount(status: .signedOut) }
    return LensAccount(status: LensAccount.Status(session.state), userID: session.identity?.userID, profile: profile)
  }

  var spacesSync: SpacesSync {
    guard let manager = personalSyncManager else { return SpacesSync(isConfigured: false) }
    return SpacesSync(manager, hasSharedSpaces: spaceSharingManager?.hasSharedSpaces ?? false)
  }
}

extension LensAccountClient {
  static func live(_ owner: WeakAppState) -> Self {
    LensAccountClient(
      accounts: {
        await observedValues { owner.appState?.account ?? LensAccount(status: .signedOut) }
      },
      signOut: { everywhere in
        guard let session = owner.appState?.authSessionStore else {
          return SignOutOutcome(localCredentialRemoval: .notRemoved, serverRevocation: .notAttemptedLocalFailure)
        }
        let outcome = everywhere ? await session.signOutEverywhere() : await session.signOut()
        return SignOutOutcome(outcome)
      },
      deleteAccount: {
        guard let appState = owner.appState, let session = appState.authSessionStore else {
          return .failed(AccountAPIError.authenticationUnavailable.localizedDescription)
        }
        do {
          try await appState.accountStore.deleteAccount()
          return await .deleted(SignOutOutcome(session.signOutAfterAccountDeletion()))
        } catch AccountAPIError.reauthenticationRequired {
          return .reauthenticationRequired
        } catch {
          return .failed(error.localizedDescription)
        }
      },
      saveProfile: { profile in
        do {
          guard let appState = owner.appState else { throw TeamSpaceClient.Failure.unavailable }
          try await appState.saveProfile(profile)
          return nil
        } catch {
          return error.localizedDescription
        }
      },
    )
  }
}

extension LensAccount.Status {
  fileprivate init(_ state: AuthSessionState) {
    self =
      switch state {
      case .authenticated: .signedIn
      case .offline: .offline
      case .restoring: .restoring
      case .requestingEmailOTP, .awaitingEmailOTP, .verifyingEmailOTP: .confirmingIdentity
      case .signedOut: .signedOut
      case .failed: .signInRequired
      }
  }
}

extension SignOutOutcome {
  fileprivate init(_ outcome: AuthSignOutOutcome) {
    let local: LocalCredentialRemoval =
      switch outcome.localCredentialRemoval {
      case .removed: .removed
      case .pendingCleanup: .pendingCleanup
      case .notRemoved: .notRemoved
      }
    let server: ServerRevocation =
      switch outcome.serverRevocation {
      case .revoked: .revoked
      case .failed: .failed
      case .notAttemptedWithoutAccessToken: .notAttemptedWithoutAccessToken
      case .notAttemptedLocalFailure: .notAttemptedLocalFailure
      }
    self.init(localCredentialRemoval: local, serverRevocation: server)
  }
}

extension SyncClient {
  static func live(_ owner: WeakAppState) -> Self {
    SyncClient(
      states: {
        await observedValues { owner.appState?.spacesSync ?? SpacesSync(isConfigured: false) }
      },
      setEnabled: { enabled in
        guard let manager = owner.appState?.personalSyncManager else { return false }
        await manager.setEnabled(enabled)
        return manager.isEnabled
      },
      syncNow: { await owner.appState?.personalSyncManager?.syncNow() ?? false },
      fetchRemoteChanges: { await owner.appState?.personalSyncManager?.fetchRemoteChanges() ?? false },
      refreshAccountStatus: { _ = await owner.appState?.personalSyncManager?.refreshAccountStatus() },
      refreshSharing: {
        guard let sharing = owner.appState?.spaceSharingManager else { return false }
        await sharing.refreshAllAccess()
        return sharing.hasSharedSpaces
      },
      dismissAccountChange: { owner.appState?.personalSyncManager?.dismissAccountChangeNotice() },
      dismissError: { owner.appState?.personalSyncManager?.dismissError() },
    )
  }
}
