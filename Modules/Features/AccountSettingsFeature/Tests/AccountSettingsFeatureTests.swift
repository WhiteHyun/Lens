import AccountSettingsFeature
import ComposableArchitecture
import Foundation
import LensAccountClient
import SettingsUI
import SyncClient
import Testing

@MainActor
struct AccountSettingsFeatureTests {
  private nonisolated static let userID = UUID(uuidString: "6F1C2B4A-0D3E-4C59-8A71-2E9B5D7C1F04") ?? UUID()

  @Test
  func `the tab follows the account and sync`() async {
    let store = TestStore(initialState: AccountSettingsFeature.State()) { AccountSettingsFeature() } withDependencies: {
      $0.lensAccount.accounts = {
        AsyncStream { $0.yield(LensAccount(status: .signedIn, userID: Self.userID)); $0.finish() }
      }
      $0.sync.states = {
        AsyncStream { $0.yield(SpacesSync(accountStatus: .available, isEnabled: true)); $0.finish() }
      }
      $0.sync.refreshAccountStatus = {
      }
      $0.sync.refreshSharing = { false }
    }
    store.exhaustivity = .off

    await store.send(.task)
    await store.skipReceivedActions()
    #expect(store.state.account == LensAccount(status: .signedIn, userID: Self.userID))
    #expect(store.state.sync.accountStatus == .available)
    #expect(store.state.isSyncEnabled)
  }

  @Test
  func `a name half typed stays while the account changes, and Save keeps it cleaned`() async {
    let saved = LockIsolated<[LensProfile]>([])
    let store = TestStore(initialState: AccountSettingsFeature.State()) { AccountSettingsFeature() } withDependencies: {
      $0.lensAccount.saveProfile = { profile in
        saved.withValue { $0.append(profile) }
        return saved.value.count == 1 ? "No connection." : nil
      }
    }
    let known = LensProfile(name: "Mina", emoji: "🦊")
    let account = LensAccount(status: .signedIn, userID: Self.userID, profile: known)

    await store.send(.accountChanged(account)) {
      $0.account = account
      $0.profile = known
    }
    await store.send(.saveProfileButtonTapped)
    await store.send(.binding(.set(\.profile.typedName, "Mina Kim "))) { $0.profile.name = "Mina Kim " }
    await store.send(.accountChanged(LensAccount(status: .offline, userID: Self.userID, profile: known))) {
      $0.account.status = .offline
    }

    await store.send(.saveProfileButtonTapped)
    await store.receive(\.profileSaved) { $0.accountError = "No connection." }
    await store.send(.binding(.set(\.accountError, nil))) { $0.accountError = nil }

    await store.send(.saveProfileButtonTapped)
    await store.receive(\.profileSaved) {
      $0.didSaveProfile = true
      $0.profile.name = "Mina Kim"
      $0.account.profile?.name = "Mina Kim"
    }
    #expect(saved.value == [LensProfile(name: "Mina Kim", emoji: "🦊"), LensProfile(name: "Mina Kim", emoji: "🦊")])
    #expect(!store.state.canSaveProfile)
  }

  @Test
  func `a name typed on while the last one is saved isn't taken for saved`() async {
    let known = LensProfile(name: "Mina")
    var initial = AccountSettingsFeature.State()
    initial.account = LensAccount(status: .signedIn, userID: Self.userID, profile: known)
    initial.profile = LensProfile(name: "Mina Kim Lee")
    let store = TestStore(initialState: initial) { AccountSettingsFeature() }

    await store.send(.profileSaved(LensProfile(name: "Mina Kim"), error: nil)) {
      $0.didSaveProfile = true
      $0.account.profile?.name = "Mina Kim"
    }
    #expect(store.state.canSaveProfile)
  }

  @Test
  func `someone without an account signs in from here`() async {
    let store = TestStore(initialState: AccountSettingsFeature.State()) { AccountSettingsFeature() }
    #expect(!store.state.account.needsSignIn)

    await store.send(.accountChanged(LensAccount(status: .signedOut))) { $0.account.status = .signedOut }
    #expect(store.state.account.needsSignIn)
    await store.send(.signInButtonTapped) { $0.isSigningIn = true }
    await store.send(.binding(.set(\.isSigningIn, false))) { $0.isSigningIn = false }
  }

  @Test
  func `another account brings its own name`() async {
    var initial = AccountSettingsFeature.State()
    initial.account = LensAccount(status: .signedIn, userID: Self.userID, profile: LensProfile(name: "Mina"))
    initial.profile = LensProfile(name: "Half typed")
    let store = TestStore(initialState: initial) { AccountSettingsFeature() }

    await store.send(.accountChanged(LensAccount(status: .signedOut))) {
      $0.account = LensAccount(status: .signedOut)
      $0.profile = LensProfile()
    }
  }

  @Test
  func `while iCloud is asked again the last status stays`() async {
    let store = TestStore(initialState: AccountSettingsFeature.State()) { AccountSettingsFeature() }

    await store.send(.syncChanged(SpacesSync(isRunning: true))) { $0.sync.isRunning = true }
    await store.send(.syncChanged(SpacesSync(accountStatus: .available, isRunning: true))) {
      $0.sync.accountStatus = .available
    }
    await store.send(.syncChanged(SpacesSync(accountStatus: .checking, isSynchronizing: true))) {
      $0.sync.isRunning = false
      $0.sync.isSynchronizing = true
    }
    await store.send(.syncChanged(SpacesSync(accountStatus: .noAccount))) {
      $0.sync.accountStatus = .noAccount
      $0.sync.isSynchronizing = false
    }
  }

  @Test
  func `Sync Now says whether it went through`() async {
    let results = LockIsolated([true, false])
    let store = TestStore(initialState: AccountSettingsFeature.State()) { AccountSettingsFeature() } withDependencies: {
      $0.sync.syncNow = { results.withValue { $0.removeFirst() } }
    }

    await store.send(.syncNowButtonTapped)
    await store.receive(\.syncNowFinished) { $0.didSyncNow = true }
    await store.send(.syncNowButtonTapped) { $0.didSyncNow = false }
    await store.receive(\.syncNowFinished)
  }

  @Test
  func `Refresh Account Status is done when iCloud has answered`() async {
    let (states, core) = AsyncStream.makeStream(of: SpacesSync.self)
    let store = TestStore(initialState: AccountSettingsFeature.State()) { AccountSettingsFeature() } withDependencies: {
      $0.sync.refreshAccountStatus = {
      }
      $0.sync.states = { states }
    }

    core.yield(SpacesSync(accountStatus: .checking))
    core.yield(SpacesSync(accountStatus: .failed("The network is offline.")))
    await store.send(.refreshAccountButtonTapped)
    await store.receive(\.syncChanged) { $0.sync.accountStatus = .failed("The network is offline.") }
    await store.finish()
  }

  @Test
  func `without iCloud in the build Refresh Account Status doesn't wait for an answer`() async {
    let store = TestStore(initialState: AccountSettingsFeature.State()) { AccountSettingsFeature() } withDependencies: {
      $0.sync.refreshAccountStatus = {
      }
      $0.sync.states = { AsyncStream { $0.yield(SpacesSync(isConfigured: false)) } }
    }

    await store.send(.refreshAccountButtonTapped)
    await store.receive(\.syncChanged) { $0.sync.isConfigured = false }
    await store.finish()
  }

  @Test
  func `sync stays on while a Space is shared`() async {
    var initial = AccountSettingsFeature.State()
    initial.sync = SpacesSync(isEnabled: true, hasSharedSpaces: true)
    initial.isSyncEnabled = true
    let changes = LockIsolated<[Bool]>([])
    let store = TestStore(initialState: initial) { AccountSettingsFeature() } withDependencies: {
      $0.sync.refreshSharing = { true }
      $0.sync.setEnabled = { enabled in
        changes.withValue { $0.append(enabled) }
        return enabled
      }
    }

    await store.send(.binding(.set(\.isSyncEnabled, false))) { $0.isSyncEnabled = false }
    await store.receive(\.syncPreferenceSettled) { $0.isSyncEnabled = true }
    #expect(changes.value.isEmpty)
  }

  @Test
  func `turning sync on settles on what sync did`() async {
    let store = TestStore(initialState: AccountSettingsFeature.State()) { AccountSettingsFeature() } withDependencies: {
      $0.sync.setEnabled = { _ in false }
    }

    await store.send(.binding(.set(\.isSyncEnabled, true))) { $0.isSyncEnabled = true }
    await store.receive(\.syncPreferenceSettled) { $0.isSyncEnabled = false }
  }

  @Test
  func `signing out explains a session the server didn't revoke`() async {
    let store = TestStore(initialState: AccountSettingsFeature.State()) { AccountSettingsFeature() } withDependencies: {
      $0.lensAccount.signOut = { _ in SignOutOutcome(localCredentialRemoval: .removed, serverRevocation: .failed) }
    }

    await store.send(.signOutButtonTapped(everywhere: true)) { $0.accountAction = .signingOut }
    await store.receive(\.signOutFinished) {
      $0.accountAction = nil
      $0.accountError = """
        You are signed out on this Mac, but Lens could not confirm server session revocation. \
        When you are online, sign in again and choose Sign Out Everywhere.
        """
    }
  }

  @Test
  func `deleting asks for a fresh sign-in, then deletes`() async {
    let deletions = LockIsolated(0)
    var initial = AccountSettingsFeature.State()
    initial.account = LensAccount(status: .signedIn, userID: Self.userID)
    let store = TestStore(initialState: initial) { AccountSettingsFeature() } withDependencies: {
      $0.lensAccount.deleteAccount = {
        deletions.withValue { $0 += 1 }
        return deletions.value == 1
          ? .reauthenticationRequired
          : .deleted(SignOutOutcome(localCredentialRemoval: .removed, serverRevocation: .revoked))
      }
    }

    await store.send(.binding(.set(\.confirmsDelete, true))) { $0.confirmsDelete = true }
    await store.send(.deleteConfirmed) {
      $0.confirmsDelete = false
      $0.accountAction = .deleting
    }
    await store.receive(\.deleteFinished) {
      $0.accountAction = nil
      $0.reauthentication = AccountSettingsFeature.Reauthentication(userID: Self.userID, deletesAccount: true)
    }
    await store.send(.reauthenticated) {
      $0.reauthentication = nil
      $0.accountAction = .deleting
    }
    await store.receive(\.deleteFinished) { $0.accountAction = nil }
    #expect(deletions.value == 2)
  }

  @Test
  func `confirming identity needs a signed-in account`() async {
    let store = TestStore(initialState: AccountSettingsFeature.State()) { AccountSettingsFeature() }

    await store.send(.confirmIdentityButtonTapped) { $0.accountError = "Sign in to access your Lens account." }
  }

  @Test
  func `a settings search result opens its section`() async {
    let store = TestStore(initialState: AccountSettingsFeature.State()) { AccountSettingsFeature() }

    await store.send(.destinationChanged(.diagnostics)) { $0.showsDiagnostics = true }
    await store.send(.destinationChanged(.sync))
  }
}
