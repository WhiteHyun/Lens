import ComposableArchitecture
import Foundation
import LensAccountClient
import SettingsUI
import SyncClient

@Reducer
public struct AccountSettingsFeature {
  public enum AccountAction: Equatable, Sendable {
    case deleting
    case signingOut
  }

  public struct Reauthentication: Equatable, Sendable {
    public var userID: UUID
    public var deletesAccount: Bool

    public init(userID: UUID, deletesAccount: Bool) {
      self.userID = userID
      self.deletesAccount = deletesAccount
    }
  }

  @ObservableState
  public struct State: Equatable {
    public var account: LensAccount = .init()
    public var sync: SpacesSync = .init()
    public var isSyncEnabled = false
    public var showsSecurity = false
    public var showsDiagnostics = false
    public var accountAction: AccountAction?
    public var didSyncNow = false
    public var confirmsDelete = false
    public var reauthentication: Reauthentication?
    public var accountError: String?
    public var isSigningIn = false
    public var profile: LensProfile = .init()
    public var didSaveProfile = false

    public var canSaveProfile: Bool {
      account.profile.map { $0 != profile.cleaned } ?? false
    }

    public var mustKeepSync: Bool {
      sync.isEnabled && sync.hasSharedSpaces
    }

    public init() {
    }
  }

  public enum Action: BindableAction, Equatable {
    case accountChanged(LensAccount)
    case binding(BindingAction<State>)
    case confirmIdentityButtonTapped
    case deleteConfirmed
    case deleteFinished(AccountDeletion)
    case destinationChanged(SettingsDestination?)
    case dismissAccountChangeButtonTapped
    case dismissSyncErrorButtonTapped
    case profileSaved(LensProfile, error: String?)
    case reauthenticated
    case refreshAccountButtonTapped
    case saveProfileButtonTapped
    case signInButtonTapped
    case signOutButtonTapped(everywhere: Bool)
    case signOutFinished(SignOutOutcome)
    case syncChanged(SpacesSync)
    case syncNowButtonTapped
    case syncNowFinished(succeeded: Bool)
    case syncPreferenceSettled(Bool)
    case task
  }

  @Dependency(\.lensAccount) var account
  @Dependency(\.sync) var sync

  public init() {
  }

  public var body: some Reducer<State, Action> {
    BindingReducer()
      .onChange(of: \.isSyncEnabled) { _, enabled in
        Reduce { state, _ in
          guard enabled != state.sync.isEnabled else { return .none }
          return .run { [sync] send in
            if !enabled, await sync.refreshSharing() {
              await send(.syncPreferenceSettled(true))
              return
            }
            await send(.syncPreferenceSettled(sync.setEnabled(enabled)))
          }
        }
      }
    Reduce { state, action in
      switch action {
      case let .accountChanged(account):
        if state.account.profile == nil || !state.canSaveProfile || state.account.userID != account.userID {
          state.profile = account.profile ?? LensProfile()
        }
        state.account = account
        return .none

      case .binding:
        return .none

      case .confirmIdentityButtonTapped:
        presentReauthentication(deletesAccount: false, &state)
        return .none

      case .deleteConfirmed:
        state.confirmsDelete = false
        return deleteAccount(&state)

      case let .deleteFinished(deletion):
        state.accountAction = nil
        switch deletion {
        case let .deleted(outcome):
          state.accountError = Self.message(for: outcome)
        case .reauthenticationRequired:
          presentReauthentication(deletesAccount: true, &state)
        case let .failed(message):
          state.accountError = message
        }
        return .none

      case let .destinationChanged(destination):
        if destination == .security {
          state.showsSecurity = true
        }
        if destination == .diagnostics {
          state.showsDiagnostics = true
        }
        return .none

      case .dismissAccountChangeButtonTapped:
        return .run { [sync] _ in await sync.dismissAccountChange() }

      case .dismissSyncErrorButtonTapped:
        return .run { [sync] _ in await sync.dismissError() }

      case let .profileSaved(profile, error):
        state.didSaveProfile = error == nil
        guard error == nil else {
          state.accountError = error
          return .none
        }
        state.account.profile = profile
        if state.profile.cleaned == profile {
          state.profile = profile
        }
        return .none

      case .reauthenticated:
        let deletesAccount = state.reauthentication?.deletesAccount == true
        state.reauthentication = nil
        return deletesAccount ? deleteAccount(&state) : .none

      case .refreshAccountButtonTapped:
        return .run { [sync] send in
          await sync.refreshAccountStatus()
          for await value in await sync.states() where value.accountStatus != .checking || !value.isConfigured {
            return await send(.syncChanged(value))
          }
        }

      case .saveProfileButtonTapped:
        state.didSaveProfile = false
        guard state.canSaveProfile else { return .none }
        return .run { [account, profile = state.profile.cleaned] send in
          await send(.profileSaved(profile, error: account.saveProfile(profile)))
        }

      case .signInButtonTapped:
        state.isSigningIn = true
        return .none

      case let .signOutButtonTapped(everywhere):
        state.accountAction = .signingOut
        return .run { [account] send in
          await send(.signOutFinished(account.signOut(everywhere)))
        }

      case let .signOutFinished(outcome):
        state.accountAction = nil
        state.accountError = Self.message(for: outcome)
        return .none

      case let .syncChanged(sync):
        let last = state.sync
        state.sync = sync
        if sync.accountStatus == .checking {
          state.sync.accountStatus = last.accountStatus
        }
        if sync.isEnabled != last.isEnabled {
          state.isSyncEnabled = sync.isEnabled
        }
        return .none

      case .syncNowButtonTapped:
        state.didSyncNow = false
        return .run { [sync] send in
          await send(.syncNowFinished(succeeded: sync.syncNow()))
        }

      case let .syncNowFinished(succeeded):
        state.didSyncNow = succeeded
        return .none

      case let .syncPreferenceSettled(enabled):
        state.isSyncEnabled = enabled
        return .none

      case .task:
        return .merge(
          .run { [account] send in
            for await value in await account.accounts() {
              await send(.accountChanged(value))
            }
          },
          .run { [sync] send in
            for await value in await sync.states() {
              await send(.syncChanged(value))
            }
          },
          .run { [sync] _ in
            await sync.refreshAccountStatus()
            _ = await sync.refreshSharing()
          },
        )
      }
    }
  }

  private func deleteAccount(_ state: inout State) -> Effect<Action> {
    state.accountAction = .deleting
    return .run { [account] send in
      await send(.deleteFinished(account.deleteAccount()))
    }
  }

  private func presentReauthentication(deletesAccount: Bool, _ state: inout State) {
    guard let userID = state.account.userID else {
      state.accountError = String(localized: "Sign in to access your Lens account.")
      return
    }
    state.reauthentication = Reauthentication(userID: userID, deletesAccount: deletesAccount)
  }

  static func message(for outcome: SignOutOutcome) -> String? {
    switch (outcome.localCredentialRemoval, outcome.serverRevocation) {
    case (.notRemoved, _):
      String(localized: """
        Lens could not start signing out because neither the recovery journal nor Keychain cleanup \
        was available. Your current session is still active; unlock Keychain and try again.
        """)

    case (.pendingCleanup, .failed), (.pendingCleanup, .notAttemptedWithoutAccessToken):
      String(localized: """
        Lens blocked the previous session, but local cleanup and server session revocation did not \
        both finish. Choose Sign In… to finish the cleanup. When online, sign in again and \
        choose Sign Out Everywhere.
        """)

    case (.pendingCleanup, .revoked):
      String(localized: """
        Lens blocked the previous session, but local cleanup did not finish. \
        Choose Sign In… to finish it before signing in again.
        """)

    case (.removed, .failed):
      String(localized: """
        You are signed out on this Mac, but Lens could not confirm server session revocation. \
        When you are online, sign in again and choose Sign Out Everywhere.
        """)

    case (.removed, .notAttemptedWithoutAccessToken):
      String(localized: """
        You are signed out on this Mac. No active access token was available, so Lens could not \
        revoke server sessions. When online, sign in again and choose Sign Out Everywhere if needed.
        """)

    case (.pendingCleanup, .notAttemptedLocalFailure),
         (.removed, .notAttemptedLocalFailure):
      String(localized: "Lens could not safely start signing out. Unlock Keychain and try again.")

    case (.removed, .revoked):
      nil
    }
  }
}
