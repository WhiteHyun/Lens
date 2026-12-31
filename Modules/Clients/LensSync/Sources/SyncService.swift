import Foundation
import LensFoundation
import Observation
import SpaceAccessClient
import SyncClient
import Synchronization

extension SpacesSync {
  @MainActor
  public init(_ manager: PersonalSyncManager, hasSharedSpaces: Bool = false) {
    self.init(
      accountStatus: AccountStatus(manager.accountStatus),
      isConfigured: manager.isConfigured,
      isEnabled: manager.isEnabled,
      isRunning: manager.isRunning,
      isSynchronizing: manager.isSynchronizing,
      canSyncNow: manager.canSyncNow,
      lastSyncActivityDate: manager.lastSyncActivityDate,
      accountChange: manager.accountChangeNotice.map(AccountChange.init),
      lastError: manager.lastError,
      lastErrorCode: manager.configurationError?.rawValue,
      hasSharedSpaces: hasSharedSpaces,
      canUseSynchronizedSpaces: manager.canUseSynchronizedSpaces,
      workspaceMutationsAreBlocked: manager.workspaceMutationsAreBlocked,
    )
  }
}

extension SpacesSync.AccountStatus {
  public nonisolated init(_ status: PersonalSyncAccountStatus) {
    self =
      switch status {
      case .checking: .checking
      case .available: .available
      case .noAccount: .noAccount
      case .restricted: .restricted
      case .temporarilyUnavailable: .temporarilyUnavailable
      case .couldNotDetermine: .couldNotDetermine
      case let .failed(reason): .failed(reason)
      }
  }
}

extension PersonalSyncAccountStatus {
  public nonisolated init(_ status: SpacesSync.AccountStatus) {
    self =
      switch status {
      case .checking: .checking
      case .available: .available
      case .noAccount: .noAccount
      case .restricted: .restricted
      case .temporarilyUnavailable: .temporarilyUnavailable
      case .couldNotDetermine: .couldNotDetermine
      case let .failed(reason): .failed(reason)
      }
  }
}

extension SpacesSync.AccountChange {
  public nonisolated init(_ notice: PersonalSyncAccountChangeNotice) {
    self =
      switch notice {
      case .signedOut: .signedOut
      case .switchedAccounts: .switchedAccounts
      }
  }
}

extension PersonalSyncAccountChangeNotice {
  public nonisolated init(_ change: SpacesSync.AccountChange) {
    self =
      switch change {
      case .signedOut: .signedOut
      case .switchedAccounts: .switchedAccounts
      }
  }
}

extension PersonalSyncManager {
  public func gated(_ access: SpaceAccess) -> SpaceAccess {
    guard !workspaceMutationsAreBlocked else { return .unavailable }
    guard !access.isShared || canUseSynchronizedSpaces else { return .unavailable }
    return access
  }

  public func settleSharedWrite(access: @MainActor () async -> SpaceAccess) async -> WorkspaceMutationSettlement {
    let didSynchronize = await syncNow()
    let access = await access()
    if !didSynchronize {
      if canUseSynchronizedSpaces, !access.canPersistWorkspaceChanges {
        return .synchronized(access)
      }
      let fallback: LocalizedStringResource = "Try Sync Now again when iCloud is available."
      let reason = lastError ?? catalogText(fallback)
      let english = configurationError.map { englishDescription(of: $0) } ?? (lastError ?? fallback.key)
      return .pending(reason, english: reason == english ? nil : english)
    }
    guard canUseSynchronizedSpaces else {
      return .synchronized(.unavailable)
    }
    return .synchronized(access)
  }
}

extension SyncClient {
  @MainActor
  public static func serving(_ manager: PersonalSyncManager) -> SyncClient {
    SyncClient(
      states: { await SyncStates.stream { SpacesSync(manager) } },
      setEnabled: { enabled in
        await manager.setEnabled(enabled)
        return manager.isEnabled
      },
      syncNow: { await manager.syncNow() },
      fetchRemoteChanges: { await manager.fetchRemoteChanges() },
      refreshAccountStatus: { _ = await manager.refreshAccountStatus() },
      refreshSharing: { false },
      dismissAccountChange: { manager.dismissAccountChangeNotice() },
      dismissError: { manager.dismissError() },
    )
  }
}

@MainActor
private enum SyncStates {
  private final nonisolated class Stop: Sendable {
    let flag: Atomic<Bool> = .init(false)
  }

  @MainActor
  private final class Last {
    var value: SpacesSync?
  }

  static func stream(_ read: @escaping @MainActor () -> SpacesSync) -> AsyncStream<SpacesSync> {
    AsyncStream { continuation in
      let stop = Stop()
      follow(read, into: continuation, until: stop, last: Last())
      continuation.onTermination = { _ in stop.flag.store(true, ordering: .relaxed) }
    }
  }

  private static func follow(
    _ read: @escaping @MainActor () -> SpacesSync,
    into continuation: AsyncStream<SpacesSync>.Continuation,
    until stop: Stop,
    last: Last,
  ) {
    guard !stop.flag.load(ordering: .relaxed) else { return }
    let value = withObservationTracking(read) {
      Task { @MainActor in
        follow(read, into: continuation, until: stop, last: last)
      }
    }
    if value != last.value || value.isSynchronizing {
      last.value = value
      continuation.yield(value)
    }
  }
}
