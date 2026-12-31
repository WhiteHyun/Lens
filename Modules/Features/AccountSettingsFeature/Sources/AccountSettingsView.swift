import AlertUI
import ButtonsUI
import ComposableArchitecture
import DesignTokens
import LensAccountClient
import LensFoundation
import ProfileUI
import SettingsUI
import SwiftUI
import SyncClient

public struct AccountSettingsView<Reauthentication: View, SignIn: View>: View {
  @Bindable var store: StoreOf<AccountSettingsFeature>
  let reauthentication: (_ userID: UUID, _ onAuthenticated: @escaping () -> Void) -> Reauthentication
  let signIn: () -> SignIn

  @State private var identityFeedback: WorkFeedback = .init()

  public init(
    store: StoreOf<AccountSettingsFeature>,
    @ViewBuilder reauthentication: @escaping (_ userID: UUID, _ onAuthenticated: @escaping () -> Void) -> Reauthentication,
    @ViewBuilder signIn: @escaping () -> SignIn,
  ) {
    self.store = store
    self.reauthentication = reauthentication
    self.signIn = signIn
  }

  public var body: some View {
    VStack(alignment: .leading, spacing: 24) {
      lensAccountGroup
      iCloudGroup
      synchronizationGroup
      if let change = store.sync.accountChange {
        SettingsSection("Local Data Preserved") {
          LabeledContent {
            Button("Dismiss") { store.send(.dismissAccountChangeButtonTapped) }
          } label: {
            SettingsRowLabel {
              Label(change.message, systemImage: "externaldrive.badge.icloud")
                .foregroundStyle(.orange)
            } detail: {
              Text(
                "Sync was turned off. Turn it on again to merge these local Spaces into the current iCloud account."
              )
            }
          }
        }
      }
      if let error = store.sync.lastError {
        SettingsSection("Sync Issue") {
          LabeledContent {
            Button("Dismiss") { store.send(.dismissSyncErrorButtonTapped) }
          } label: {
            Label(error, systemImage: "exclamationmark.triangle")
              .foregroundStyle(.red)
              .fixedSize(horizontal: false, vertical: true)
          }
        }
      }
      SettingsSection("Support") {
        SettingsDisclosure("Account details", isExpanded: $store.showsDiagnostics) {
          accountDetails
        }
        .settingsAnchor(.diagnostics)
      }
    }
    .toggleStyle(.lensSwitch)
    .controlSize(.small)
    .onSettingRevealed { store.send(.destinationChanged($0)) }
    .task { await store.send(.task).finish() }
    .lensAlert(
      isPresented: $store.confirmsDelete,
      title: "Delete Lens Account?",
      message: {
        "This deletes your Lens account. Local captures and iCloud Spaces remain on this Mac."
      },
      primaryTitle: "Delete Account",
      primaryRole: .destructive,
      cancelTitle: "Cancel",
      onPrimary: { store.send(.deleteConfirmed) },
    )
    .sheet(isPresented: $store.reauthentication.isPresented) {
      if let userID = store.reauthentication?.userID {
        reauthentication(userID) { identityConfirmed() }
          .buttonsIgnoreActivatingClick()
      }
    }
    .sheet(isPresented: $store.isSigningIn) {
      signIn().buttonsIgnoreActivatingClick()
    }
    .lensAlert(
      isPresented: $store.accountError.isPresented,
      title: "Lens Account",
      verbatimMessage: { store.accountError ?? String(localized: "An unknown error occurred.") },
      onPrimary: { store.accountError = nil },
    )
  }

  private func deleteButtonTapped() {
    guard store.accountAction == nil else { return }
    store.confirmsDelete = true
  }

  private func identityConfirmed() {
    if store.reauthentication?.deletesAccount == false {
      identityFeedback.finished()
    }
    store.send(.reauthenticated)
  }

  private func refreshAccountStatus() async -> Bool {
    await store.send(.refreshAccountButtonTapped).finish()
    return switch store.sync.accountStatus {
    case .checking, .couldNotDetermine, .failed: false
    case .available, .noAccount, .restricted, .temporarilyUnavailable: true
    }
  }

  private func syncNow() async -> Bool {
    await store.send(.syncNowButtonTapped).finish()
    return store.didSyncNow
  }

  private func saveProfile() async -> Bool {
    await store.send(.saveProfileButtonTapped).finish()
    return store.didSaveProfile
  }

  private var lensAccountGroup: some View {
    SettingsSection("Lens Account") {
      LabeledContent {
        HStack(spacing: AppLayout.Padding.sm) {
          HStack(spacing: AppLayout.Padding.xs) {
            Image(systemName: store.account.status.systemImage)
              .foregroundStyle(store.account.status.tint)
            Text(store.account.status.label)
          }
          if store.account.needsSignIn {
            Button("Sign In…") { store.send(.signInButtonTapped) }
              .buttonsIgnoreActivatingClick()
              .accessibilityIdentifier("settingsSignIn")
          }
        }
      } label: {
        SettingsRowLabel {
          Text("Status")
        } detail: {
          if store.account.needsSignIn {
            Text("Only Team Spaces need an account.")
          }
        }
      }

      if store.account.profile != nil {
        LabeledContent {
          HStack(alignment: .top, spacing: AppLayout.Padding.sm) {
            ProfileFields(name: $store.profile.typedName, emoji: $store.profile.emoji) {
              store.send(.saveProfileButtonTapped)
            }
            .frame(width: 220)
            WorkButton("Save", isEnabled: store.canSaveProfile, work: saveProfile)
              .padding(.top, 3)
          }
        } label: {
          SettingsRowLabel {
            Text("Name")
          } detail: {
            Text("Shown to everyone in your Team Spaces.")
          }
        }
      }

      SettingsDisclosure("Account security", isExpanded: $store.showsSecurity) {
        accountSecurity
      }
      .settingsAnchor(.security)
    }
    .settingsAnchor(.accountIdentity)
  }

  private var accountSecurity: some View {
    VStack(alignment: .leading, spacing: 8) {
      switch store.account.status {
      case .signedIn:
        HStack {
          Button { store.send(.confirmIdentityButtonTapped) } label: {
            WorkLabel("Confirm Identity…", phase: identityFeedback.phase)
          }
          .disabled(store.accountAction != nil)
          signOutButton("Sign Out", everywhere: false)
          signOutButton("Sign Out Everywhere…", everywhere: true)
        }
        Button(role: .destructive) { deleteButtonTapped() } label: {
          WorkLabel("Delete Lens Account…", phase: store.accountAction == .deleting ? .working : .idle)
        }
        .disabled(store.accountAction == .signingOut)

      case .offline:
        signOutButton("Sign Out", everywhere: false)
        Text("Reconnect to sign out everywhere or change account credentials.")
          .settingsCaption()

      case .restoring, .signedOut, .confirmingIdentity, .signInRequired:
        Text("Sign in to manage your account and its security.")
          .settingsCaption()
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.top, 8)
    .buttonsIgnoreActivatingClick()
  }

  private func signOutButton(_ title: LocalizedStringResource, everywhere: Bool) -> some View {
    WorkButton(title, isEnabled: store.accountAction == nil) {
      await store.send(.signOutButtonTapped(everywhere: everywhere)).finish()
      return false
    }
  }

  @ViewBuilder
  private var accountDetails: some View {
    if let userID = store.account.userID {
      LabeledContent("Account ID") {
        HStack {
          Text(userID.uuidString.lowercased())
            .font(.system(.caption, design: .monospaced))
            .textSelection(.enabled)
          CopyButton("Copy") { userID.uuidString.lowercased() }
        }
      }
    } else {
      Text("Sign in to access your Lens account.")
        .settingsCaption()
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 8)
    }
  }

  private var iCloudGroup: some View {
    SettingsSection("iCloud Account") {
      LabeledContent("Status") {
        HStack(spacing: AppLayout.Padding.xs) {
          if store.sync.accountStatus == .checking {
            ProgressView()
              .controlSize(.small)
          } else {
            Image(systemName: store.sync.accountStatus.systemImage)
              .foregroundStyle(store.sync.accountStatus.tint)
          }
          Text(store.sync.accountStatus.label)
        }
      }

      LabeledContent("Sync Spaces with iCloud") {
        Toggle("Sync Spaces with iCloud", isOn: $store.isSyncEnabled)
          .labelsHidden()
          .disabled(!store.sync.isConfigured || store.mustKeepSync)
      }
    } footer: {
      VStack(alignment: .leading, spacing: 4) {
        Text("Rules, themes, Collections, Saved Requests, and Space metadata sync through your macOS iCloud account.")
        Text("Captured sessions and Map Local file paths always stay on this Mac.")
        if store.mustKeepSync {
          Label(
            "Sync must stay on while a shared Space remains. Leave it or stop sharing before turning sync off.",
            systemImage: "person.2.badge.gearshape",
          )
        }
      }
      .settingsFootnote()
    }
    .settingsAnchor(.sync)
  }

  private var synchronizationGroup: some View {
    SettingsSection("Synchronization") {
      LabeledContent("State") {
        HStack(spacing: AppLayout.Padding.xs) {
          if store.sync.isSynchronizing {
            ProgressView()
              .controlSize(.small)
          }
          Text(store.sync.stateLabel)
        }
      }

      LabeledContent("Last sync activity") {
        Text(
          store.sync.lastSyncActivityDate?.formatted(date: .abbreviated, time: .shortened)
            ?? String(localized: "Never")
        )
        .foregroundStyle(store.sync.lastSyncActivityDate == nil ? .secondary : .primary)
      }
    } footer: {
      HStack {
        Spacer()
        WorkButton("Refresh Account Status") { await refreshAccountStatus() }
        WorkButton("Sync Now", isEnabled: store.sync.canSyncNow) { await syncNow() }
      }
    }
    .settingsAnchor(.syncActivity)
  }
}

extension LensAccount.Status {
  fileprivate var label: String {
    switch self {
    case .signedIn: String(localized: "Signed in")
    case .offline: String(localized: "Offline")
    case .restoring: String(localized: "Restoring…")
    case .confirmingIdentity: String(localized: "Confirming identity…")
    case .signedOut: String(localized: "Signed out")
    case .signInRequired: String(localized: "Sign-in required")
    }
  }

  fileprivate var systemImage: String {
    switch self {
    case .signedIn: "checkmark.circle.fill"
    case .offline: "wifi.slash"
    case .restoring: "clock.arrow.circlepath"
    case .confirmingIdentity: "lock.rotation"
    case .signedOut: "person.crop.circle"
    case .signInRequired: "exclamationmark.circle"
    }
  }

  fileprivate var tint: Color {
    switch self {
    case .signedIn: .green
    case .offline: .orange
    case .restoring, .confirmingIdentity, .signedOut: .secondary
    case .signInRequired: .red
    }
  }
}

extension SpacesSync {
  fileprivate var stateLabel: String {
    if !isConfigured {
      return String(localized: "Unavailable in this build")
    }
    if !isEnabled {
      return String(localized: "Off")
    }
    if isSynchronizing {
      return String(localized: "Synchronizing…")
    }
    if accountStatus != .available {
      return String(localized: "Waiting for iCloud")
    }
    if lastError != nil {
      return String(localized: "Needs attention")
    }
    return isRunning ? String(localized: "Listening for changes") : String(localized: "Ready")
  }
}

extension SpacesSync.AccountStatus {
  fileprivate var label: String {
    switch self {
    case .checking: String(localized: "Checking…")
    case .available: String(localized: "Available")
    case .noAccount: String(localized: "Not signed in")
    case .restricted: String(localized: "Restricted")
    case .temporarilyUnavailable: String(localized: "Temporarily unavailable")
    case .couldNotDetermine: String(localized: "Could not determine")
    case .failed: String(localized: "Unavailable")
    }
  }

  fileprivate var systemImage: String {
    switch self {
    case .available: "checkmark.icloud.fill"
    case .temporarilyUnavailable, .couldNotDetermine, .checking: "icloud"
    case .noAccount: "person.crop.circle.badge.exclamationmark"
    case .restricted, .failed: "exclamationmark.icloud.fill"
    }
  }

  fileprivate var tint: Color {
    switch self {
    case .available: .green
    case .temporarilyUnavailable, .couldNotDetermine, .checking: .secondary
    case .noAccount: .orange
    case .restricted, .failed: .red
    }
  }
}

extension SpacesSync.AccountChange {
  fileprivate var message: String {
    switch self {
    case .signedOut: String(localized: "The iCloud account signed out. Your local Spaces were kept.")
    case .switchedAccounts: String(localized: "The iCloud account changed. Your local Spaces were kept.")
    }
  }
}
